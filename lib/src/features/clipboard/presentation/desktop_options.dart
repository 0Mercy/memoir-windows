import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../../app/login_item.dart';
import '../application/clipboard_history.dart';

Future<void> toggleHistory(
  BuildContext context,
  ClipboardHistory history,
  bool enable,
) async {
  if (enable) {
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('开启剪贴板历史？'),
        content: const Text('本机会保存最近 100 条复制或收到的文字和图片。关闭窗口后仍会记录，可在侧栏查看和清空。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('开启'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
  }
  await history.setEnabled(enable);
}

class HistoryTile extends StatelessWidget {
  const HistoryTile(this.history, {super.key});
  final ClipboardHistory history;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: history,
    builder: (context, _) {
      if (history.problem case final problem?) {
        return ListTile(
          leading: const Icon(CupertinoIcons.exclamationmark_circle),
          title: const Text('剪贴板历史'),
          subtitle: Text(problem),
          trailing: IconButton(
            tooltip: '重试',
            icon: const Icon(CupertinoIcons.arrow_clockwise),
            onPressed: history.load,
          ),
        );
      }
      return SwitchListTile.adaptive(
        secondary: const Icon(CupertinoIcons.clock, size: 21),
        title: const Text('剪贴板历史'),
        subtitle: const Text('本机保留最近 100 条文字和图片'),
        value: history.enabled,
        onChanged: history.ready
            ? (on) => toggleHistory(context, history, on)
            : null,
      );
    },
  );
}

class LoginTile extends StatefulWidget {
  const LoginTile({super.key, this.item = const LoginItem()});
  final LoginItem item;

  @override
  State<LoginTile> createState() => _LoginTileState();
}

class _LoginTileState extends State<LoginTile> {
  LoginStatus? _status;
  bool _busy = false;
  bool _failed = false;
  bool? _failedChange;
  late final AppLifecycleListener _listener;

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _listener.dispose();
    super.dispose();
  }

  Future<void> _refresh([bool? enabled]) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final result = enabled == null
          ? await widget.item.status()
          : await widget.item.setEnabled(enabled);
      _status = result;
      _failed = false;
      _failedChange =
          enabled != null &&
              result != LoginStatus.approval &&
              (result == LoginStatus.enabled) != enabled
          ? enabled
          : null;
    } catch (_) {
      _failed = enabled == null;
      _failedChange = enabled;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const icon = Icon(CupertinoIcons.power, size: 21);
    const title = Text('开机自启');
    if (_failed || _status == LoginStatus.approval) {
      return ListTile(
        leading: icon,
        title: title,
        subtitle: Text(_failed ? '无法确认登录项状态，请重试' : '请在系统设置中允许 Memoir 登录时打开'),
        trailing: TextButton(
          onPressed: _busy
              ? null
              : () async {
                  if (_failed) return _refresh();
                  try {
                    await widget.item.openSettings();
                  } catch (_) {
                    if (mounted) setState(() => _failed = true);
                  }
                },
          child: Text(_failed ? '重试' : '去设置'),
        ),
      );
    }
    final supported = _status != LoginStatus.unsupported;
    return SwitchListTile.adaptive(
      secondary: icon,
      title: title,
      subtitle: Text(switch (_failedChange) {
        true => '未能开启自启，请检查系统登录项后重试',
        false => '未能关闭自启，请检查系统登录项后重试',
        null => supported ? '登录这台电脑时自动打开 Memoir' : '请在系统设置的登录项中手动添加 Memoir',
      }),
      value: _status == LoginStatus.enabled,
      onChanged: _busy || !supported ? null : _refresh,
    );
  }
}
