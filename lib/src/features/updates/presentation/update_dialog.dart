import 'package:flutter/material.dart';

import '../application/desktop_updater.dart';
import '../domain/desktop_release.dart';

class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.updater,
    required this.current,
    required this.release,
    required this.prepareExit,
  });

  final DesktopUpdater updater;
  final String current;
  final DesktopRelease release;
  final Future<bool> Function() prepareExit;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  double? _progress;
  bool _opening = false;
  bool _cancelled = false;
  String? _error;

  void _later() {
    if (_opening || _cancelled) return;
    _cancelled = true;
    if (_progress != null) widget.updater.cancel();
    Navigator.pop(context);
  }

  @override
  void dispose() {
    if (!_opening && !_cancelled && _progress != null) widget.updater.cancel();
    super.dispose();
  }

  Future<void> _install() async {
    if (_progress != null || _cancelled) return;
    setState(() {
      _error = null;
      _progress = 0;
    });
    try {
      await widget.updater.install(
        widget.release,
        progress: (value) {
          if (!mounted || _cancelled) return;
          if ((value * 100).floor() != (_progress! * 100).floor()) {
            setState(() => _progress = value);
          }
        },
        prepareExit: () async {
          if (!mounted || _cancelled) return false;
          setState(() => _opening = true);
          return await widget.prepareExit() && mounted;
        },
      );
      if (mounted && !_cancelled) Navigator.pop(context);
    } on UpdateFailure catch (error) {
      if (!mounted || _cancelled) return;
      setState(() {
        _error = error.message;
        _progress = null;
        _opening = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final release = widget.release;
    final mac = release.platform == UpdatePlatform.macOS;
    final size = (release.size / 1048576).toStringAsFixed(1);
    final progress = _progress;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _later();
      },
      child: AlertDialog(
        scrollable: true,
        title: Text('Memoir ${release.version} 可用'),
        content: SizedBox(
          width: 340,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '当前版本 ${widget.current}  ·  ${release.platform.label}  ·  $size MiB',
              ),
              const SizedBox(height: 12),
              if (progress == null) ...[
                Text(
                  mac
                      ? '确认后从 GitHub 下载并校验磁盘映像，随后在访达中显示。请自行打开 DMG 安装，Memoir 不会自动退出或替换。'
                      : '选择更新后，将从 GitHub 下载安装包并校验。安装向导打开后，Memoir 会退出。你可以在安装完成后重新打开它。',
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ] else ...[
                LinearProgressIndicator(value: progress == 1 ? null : progress),
                const SizedBox(height: 8),
                Text(
                  _opening
                      ? '正在打开安装向导…'
                      : progress == 1
                      ? '正在校验安装包…'
                      : '正在下载  ${(progress * 100).floor()}%',
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _opening ? null : _later,
            child: Text(progress == null ? '稍后提醒' : '取消下载'),
          ),
          if (progress == null)
            FilledButton(
              onPressed: _install,
              child: Text(mac ? '下载更新' : '立即更新'),
            ),
        ],
      ),
    );
  }
}
