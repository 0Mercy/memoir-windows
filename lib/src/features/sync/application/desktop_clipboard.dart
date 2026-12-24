import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../clipboard/application/clipboard_history.dart';
import '../../clipboard/domain/clip.dart';
import '../../memos/domain/memo_repository.dart';
import '../infrastructure/http_sync_remote.dart';
import '../infrastructure/clipboard_cipher.dart';

/// One OS listener, two independent opt-ins. A local history stays useful with
/// no account or network. Only a live, authenticated connection can relay.
class DesktopClipboard extends ValueNotifier<String> {
  DesktopClipboard({
    MethodChannel channel = const MethodChannel('memoir/clipboard'),
    this.history,
  }) : _native = channel,
       super('') {
    history?.addListener(_configure);
  }
  final MethodChannel _native;
  final ClipboardHistory? history;
  static bool get supported => Platform.isWindows || Platform.isMacOS;
  HttpSyncRemote? _remote;
  WebSocket? _socket;
  ClipboardCipher? _cipher;
  Timer? _retry;
  int _generation = 0;
  int _delay = 3;
  bool get enabled => value.isNotEmpty;
  bool _disposed = false;
  VoidCallback? onPause;
  bool _online = false;
  int _mode = 0;
  bool _watching = false;
  int _serial = 0;
  int? _captureSerial;
  bool _recordCapture = false;
  final _clock = Stopwatch()..start();
  int _nextFrame = 0;

  Future<void> _onNative(MethodCall call) async {
    if (_disposed) return;
    if (call.method == 'pause' && enabled) {
      onPause?.call();
    } else if (call.method == 'pauseHistory') {
      await history?.setEnabled(false);
    } else if (_watching && call.method == 'copy') {
      final serial = _captureSerial;
      _captureSerial = null;
      // Ignore a late native result with no corresponding change in this
      // listening session, e.g. one buffered across a pause and resume.
      if (serial == null) return;
      final clip = Clip.parse(call.arguments);
      if (clip == null) return;
      if (_recordCapture) {
        unawaited(history?.record(clip, remote: false));
      }
      // A local image can finish encoding after a disconnect or after an
      // offline peer joins. Only relay in the original sharing session.
      if (serial == _serial) unawaited(_send(clip));
    } else if (_watching && call.method == 'changed') {
      // The OS may still be encoding an image, or the new item is excluded.
      _captureSerial = ++_serial;
      _recordCapture = history?.enabled == true;
      _cipher?.localChange();
    }
  }

  /// Explicit user action, also available when recording has been paused.
  /// Native writes are marked to suppress echo, so send once here.
  Future<void> restore(ClipEntry entry) async {
    final archive = history;
    if (archive == null || _disposed) return;
    final ticket = ++_serial;
    final clip = await archive.read(entry);
    if (_disposed ||
        ticket != _serial ||
        !archive.entries.any((e) => e.id == entry.id)) {
      throw StateError('记录已移除');
    }
    final ok = await _native.invokeMethod<bool>('restore', clip.data);
    if (ok != true) throw StateError('无法写入剪贴板');
    if (!_disposed && ticket == _serial) unawaited(_send(clip));
  }

  void _configure() {
    final recording = !_disposed && history?.enabled == true;
    if (!recording) _recordCapture = false;
    final mode = (enabled && !_disposed ? 1 : 0) | (recording ? 2 : 0);
    final watch = !_disposed && (recording || _online);
    if (!watch) _captureSerial = null;
    if (mode == _mode && watch == _watching) return;
    final updateMenu = mode != _mode;
    final updateWatch = watch != _watching;
    _mode = mode;
    _watching = watch;
    _native.setMethodCallHandler(mode == 0 ? null : _onNative);
    // MethodChannel preserves order. Never reset the baseline when only the
    // number of peers changes, or an in-flight local copy could be lost.
    unawaited(_apply(mode, watch, updateMenu, updateWatch));
  }

  Future<void> _apply(int mode, bool watch, bool menu, bool listener) async {
    try {
      await Future.wait([
        if (menu) _native.invokeMethod<void>('enabled', mode),
        if (listener) _native.invokeMethod<void>('watch', watch),
      ]);
    } catch (_) {
      if (_disposed || mode != _mode || watch != _watching || mode == 0) return;
      if (watch) {
        _watching = false;
        if (history?.enabled == true) history!.unavailable();
      }
      if (enabled) {
        value = '无法监听系统剪贴板，请重新开启';
        _remote?.close();
      }
    }
  }

  void _offline() {
    _online = false;
    _serial++;
    _socket = null;
    _cipher?.discardPartial();
    _cipher = null;
    _configure();
  }

  void stop() {
    _generation++;
    _retry?.cancel();
    _remote?.close();
    _remote = null;
    value = '';
    _offline();
  }

  @override
  void dispose() {
    _disposed = true;
    history?.removeListener(_configure);
    stop();
    history?.dispose();
    super.dispose();
  }

  void start(SyncLink link) {
    if (_disposed || !link.shareClipboard) return;
    stop();
    _delay = 3;
    value = '正在连接…';
    _configure();
    unawaited(_run(link, ++_generation));
  }

  Future<void> _send(Clip clip) async {
    final ticket = ++_serial;
    final cipher = _cipher;
    final socket = _socket;
    if (!_online || socket == null || cipher == null) return;
    bool current() =>
        ticket == _serial && _online && socket.readyState == WebSocket.open;

    // Existing relay accepts 16 frames/s. Pace fragments, never queue an old
    // transfer behind a newer copy and never retry it on a new connection.
    Future<bool> send(Uint8List bytes) async {
      final wait = _nextFrame - _clock.elapsedMilliseconds;
      if (wait > 0) await Future<void>.delayed(Duration(milliseconds: wait));
      if (!current()) return false;
      socket.add(bytes);
      _nextFrame = _clock.elapsedMilliseconds + 67;
      return true;
    }

    try {
      if (clip.data case final String text) {
        final bytes = await cipher.seal(text);
        if (bytes != null) await send(bytes);
      } else {
        await for (final packet in cipher.sealImage(clip.bytes)) {
          if (!current() || !await send(packet)) return;
        }
      }
    } catch (_) {
      // A lost connection must not queue clipboard content for later.
    }
  }

  Future<void> _receive(ClipboardCipher cipher, List<int> message) async {
    final ticket = _serial;
    try {
      final clip = await cipher.openClip(message);
      if (ticket != _serial || !_online || !identical(_cipher, cipher)) {
        // A disconnect or local copy can occur while authenticating a frame.
        cipher.discardPartial();
        return;
      }
      if (clip == null) return;
      _serial++;
      final ok = await _native.invokeMethod<bool>('paste', clip.data);
      if (ok == true && identical(_cipher, cipher) && !_disposed) {
        unawaited(history?.record(clip, remote: true));
      }
    } catch (_) {
      // Reject individual invalid frames without interrupting text sharing.
    }
  }

  Future<void> _run(SyncLink link, int generation) async {
    HttpSyncRemote? remote;
    bool current() => generation == _generation;
    try {
      remote = await HttpSyncRemote.connect(link.endpoint, link.syncKey);
      if (!current() || remote.keyId != link.keyId) return;
      _remote = remote;
      if (await remote.authenticate() != link.owner || !current()) return;
      final cipher = await ClipboardCipher.forLink(link);
      if (!current()) return;
      final socket = await remote
          .subscribe(clipboard: true)
          .timeout(const Duration(seconds: 12));
      if (!current()) return;
      _socket = socket;
      _cipher = cipher;
      await for (final message in socket) {
        if (!current()) return;
        if (message is String) {
          final peers = int.parse(message);
          if (peers < 0 || peers > 63) break;
          if (_online != (peers > 0)) {
            _online = peers > 0;
            _serial++;
            cipher.discardPartial();
            _configure();
          }
          _delay = 3;
          value = _online ? '已连接 $peers 台其他设备' : '等待同账号的另一台电脑开启';
        } else if (_online && message is List<int>) {
          await _receive(cipher, message);
        }
      }
    } catch (_) {
      // No payloads, secrets or URLs in diagnostics.
    } finally {
      remote?.close();
      if (current()) {
        _remote = null;
        _offline();
        value = '连接中断，将重试。请确认服务已升级';
        _retry = Timer(Duration(seconds: _delay), () {
          if (current()) unawaited(_run(link, ++_generation));
        });
        _delay = (_delay * 2).clamp(3, 120);
      }
    }
  }
}
