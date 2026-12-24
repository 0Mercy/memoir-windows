import 'package:flutter/foundation.dart';
import '../domain/clip.dart';

/// Local only. Recording may be enabled offline and remains independent of a
/// sync account. Stopping recording leaves previously saved items accessible.
class ClipboardHistory extends ChangeNotifier {
  ClipboardHistory(this._store);
  final ClipStore _store;
  ClipIndex _index = const ClipIndex();
  List<ClipEntry> get entries => _index.entries;
  bool get enabled => _index.enabled && !_stopping && ready;
  bool ready = false;
  bool _stopping = false;
  bool _disposed = false;
  String? problem;
  Future<void> _pending = Future.value();
  // Keep at most one history's worth of pending content if disk I/O stalls.
  // Enqueued tasks hold only tickets, so superseded copies can be released.
  final _waiting = <Object, Clip>{};

  Future<void> _queue(
    Future<ClipIndex>? Function() operation, {
    bool stopping = false,
  }) {
    return _pending = _pending.then((_) async {
      try {
        final result = operation();
        if (result == null) return;
        _index = await result;
        if (stopping) _stopping = false;
        ready = true;
        problem = null;
      } catch (_) {
        // Fail closed, without touching the notebook or destroying a damaged archive.
        _waiting.clear();
        ready = false;
        problem = _stopping
            ? '已暂停，但关闭设置未能保存。请在退出前重试，避免重启后继续记录。'
            : '剪贴板历史暂时不可用，已暂停记录。请检查本机存储后重试。';
      }
      if (!_disposed) notifyListeners();
    });
  }

  void unavailable() {
    ready = false;
    problem = "无法监听系统剪贴板，请重试。";
    if (!_disposed) notifyListeners();
  }

  Future<void> load() => _stopping ? setEnabled(false) : _queue(_store.load);
  Future<void> setEnabled(bool value) {
    if (!value) {
      _stopping = true;
      notifyListeners();
    }
    return _queue(() => _store.setEnabled(value), stopping: !value);
  }

  Future<void> record(Clip item, {required bool remote}) {
    if (!enabled) return Future.value();
    final ticket = Object();
    _waiting[ticket] = item;
    if (_waiting.length > ClipIndex.limit) _waiting.remove(_waiting.keys.first);
    return _queue(() {
      final pending = _waiting.remove(ticket);
      if (pending == null || !ready) return null;
      return _store.append(pending, remote: remote);
    });
  }

  Future<Clip> read(ClipEntry entry) => _store.read(entry);
  Future<void> remove(String id) => _queue(() => _store.remove(id));
  Future<void> clear() => _queue(_store.clear);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
