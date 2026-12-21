import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../memos/domain/memo_repository.dart';
import '../infrastructure/http_sync_remote.dart';
import '../infrastructure/clipboard_cipher.dart';

/// Independent of memo scheduling. No library read, journal or retry of text
/// during relay. Only the current connection may operate the native listener.
class DesktopClipboard extends ValueNotifier<String> {
  DesktopClipboard({
    MethodChannel channel = const MethodChannel('memoir/clipboard'),
  }) : _native = channel,
       super('');
  final MethodChannel _native;
  static bool get supported => Platform.isWindows || Platform.isMacOS;
  HttpSyncRemote? _remote;
  Timer? _retry;
  int _generation = 0;
  int _delay = 3;
  bool get enabled => value.isNotEmpty;
  bool _disposed = false;
  VoidCallback? onPause;
  Future<void> _idle(MethodCall call) async {
    if (enabled && call.method == 'pause') onPause?.call();
  }

  Future<void> _configure(String method, bool active) async {
    try {
      await _native.invokeMethod<void>(method, active);
    } catch (_) {}
  }

  void stop() {
    _generation++;
    _retry?.cancel();
    _remote?.close();
    _remote = null;
    _native.setMethodCallHandler(null);
    if (enabled) {
      unawaited(_configure('enabled', false));
      value = '';
    }
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }

  void start(SyncLink link) {
    if (_disposed || !link.shareClipboard) return;
    stop();
    _delay = 3;
    value = '正在连接…';
    _native.setMethodCallHandler(_idle);
    unawaited(_configure('enabled', true));
    unawaited(_run(link, ++_generation));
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
      bool watching = false;
      int serial = 0;
      _native.setMethodCallHandler((call) async {
        if (current() && call.method == 'pause') return _idle(call);
        if (!current() || !watching || call.method != 'copy') return;
        final ticket = ++serial;
        try {
          final bytes = await cipher.seal(call.arguments as String);
          if (current() &&
              watching &&
              ticket == serial &&
              bytes != null &&
              socket.readyState == WebSocket.open) {
            socket.add(bytes);
          }
        } catch (_) {
          /* Drop this copy. Never retry stale text. */
        }
      });
      await for (final message in socket) {
        if (!current()) return;
        if (message is String) {
          final peers = int.parse(message);
          if (peers < 0 || peers > 63) break;
          if (watching != (peers > 0)) {
            watching = peers > 0;
            serial++;
            await _native.invokeMethod<void>('watch', watching);
          }
          if (!current()) return;
          _delay = 3;
          value = watching ? '已连接 $peers 台其他设备' : '等待同账号的另一台电脑开启';
        } else if (watching && message is List<int>) {
          final ticket = serial;
          final text = await cipher.open(message);
          if (current() && ticket == serial && text != null) {
            await _native.invokeMethod<void>('paste', text);
          }
        }
      }
    } catch (_) {
      // No payloads, secrets or URLs in diagnostics.
    } finally {
      remote?.close();
      if (current()) {
        _remote = null;
        _native.setMethodCallHandler(_idle);
        unawaited(_configure('watch', false));
        value = '连接中断，将重试。请确认服务已升级';
        _retry = Timer(Duration(seconds: _delay), () {
          if (current()) unawaited(_run(link, ++_generation));
        });
        _delay = (_delay * 2).clamp(3, 120);
      }
    }
  }
}
