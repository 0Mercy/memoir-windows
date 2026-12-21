import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../memos/application/memo_service.dart';
import '../../memos/presentation/memo_home_page.dart' show memoTime;

class SyncSettingsPage extends StatefulWidget {
  const SyncSettingsPage({
    super.key,
    required this.view,
    required this.busy,
    required this.problem,
    required this.onConnect,
    required this.onDisconnect,
    required this.onRefresh,
    required this.onBack,
    required this.onLegacy,
  });
  final LibraryView view;
  final bool busy;
  final String? problem;
  final Future<void> Function(String endpoint, String key) onConnect;
  final Future<void> Function() onDisconnect;
  final Future<void> Function() onRefresh;
  final VoidCallback onBack;
  final VoidCallback onLegacy;

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  final _address = TextEditingController();
  final _key = TextEditingController();

  @override
  void didUpdateWidget(SyncSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.view.endpoint != null && oldWidget.view.endpoint == null) {
      _key.clear();
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    await widget.onConnect(_address.text.trim(), _key.text.trim());
  }

  Future<void> _disconnect() async {
    final agreed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('断开这台设备？'),
        content: const Text('本机备忘录会保留，修改将停止同步。重新连接需要原来的同步密钥。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: const Text('断开'),
          ),
        ],
      ),
    );
    if (agreed == true && mounted) {
      _key.clear();
      await widget.onDisconnect();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final view = widget.view;
    final connected = view.endpoint != null;
    final last = DateTime.tryParse(view.lastSync ?? '')?.toLocal();
    final detail =
        widget.problem ??
        (widget.busy
            ? '正在连接与同步…'
            : !connected
            ? '仅保存在这台设备上'
            : view.pending > 0
            ? '${view.pending} 项修改等待同步'
            : last == null
            ? '已连接'
            : '最近同步于 ${last.month}月${last.day}日 ${memoTime(last)}');
    final caption = TextStyle(
      color: colors.onSurfaceVariant,
      fontSize: 14,
      height: 1.5,
    );
    Widget group(List<Widget> children) => Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('账户与同步'),
        leading: BackButton(onPressed: widget.onBack),
        actions: [
          PopupMenuButton<String>(
            tooltip: '更多设置',
            icon: const Icon(CupertinoIcons.ellipsis_circle),
            onSelected: (_) => widget.onLegacy(),
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'legacy',
                child: Text('旧版 CloudBase 设置'),
              ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
              children: [
                group([
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    leading: Icon(
                      connected
                          ? CupertinoIcons.cloud
                          : CupertinoIcons.lock_shield,
                      color: colors.primary,
                      size: 30,
                    ),
                    title: Text(
                      connected ? '跨设备同步' : '本地备忘录',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: Text(
                      detail,
                      style: widget.problem == null
                          ? caption
                          : caption.copyWith(color: colors.error),
                    ),
                    trailing: widget.busy
                        ? const CupertinoActivityIndicator()
                        : null,
                  ),
                  if (connected) ...[
                    const Divider(indent: 18),
                    ListTile(
                      title: const Text('服务器'),
                      subtitle: Text(view.endpoint!),
                    ),
                    const Divider(indent: 18),
                    TextButton(
                      onPressed: widget.busy ? null : widget.onRefresh,
                      child: const Text('立即同步'),
                    ),
                  ],
                ]),
                const SizedBox(height: 24),
                if (!connected) ...[
                  Text(
                    view.bound ? '重新连接' : '在其他设备上继续',
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    view.bound
                        ? '请输入原服务器地址和同步密钥，避免与其他账号的内容混合。'
                        : '在 Mac、iPhone 和 Windows 上填写相同的服务器地址和同步密钥。连接后，本机全部备忘录会加密并与该账号合并。',
                    style: caption,
                  ),
                  const SizedBox(height: 16),
                  group([
                    TextField(
                      controller: _address,
                      enabled: !widget.busy,
                      autocorrect: false,
                      enableSuggestions: false,
                      keyboardType: TextInputType.url,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '服务器地址',
                        hintText: 'https://notes.example.com',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                    const Divider(indent: 16),
                    TextField(
                      controller: _key,
                      enabled: !widget.busy,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      enableIMEPersonalizedLearning: false,
                      keyboardType: TextInputType.visiblePassword,
                      onSubmitted: (_) => _connect(),
                      decoration: const InputDecoration(
                        labelText: '同步密钥',
                        hintText: 'm1.…',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Text('密钥由自托管服务的管理员生成。请单独保存，勿发给他人。', style: caption),
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: widget.busy ? null : _connect,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: const Color(0xFFFFC443),
                      foregroundColor: Colors.black,
                    ),
                    child: const Text(
                      '连接并同步',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ] else ...[
                  Text(
                    '打开应用时会自动同步。离线修改先保存在本机，联网后重试。遇到不同版本会保留副本。',
                    style: caption,
                  ),
                  const SizedBox(height: 18),
                  group([
                    TextButton(
                      onPressed: widget.busy ? null : _disconnect,
                      child: Text(
                        '断开此设备',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
