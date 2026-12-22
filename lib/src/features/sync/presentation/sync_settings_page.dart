import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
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
    required this.onPair,
    required this.onIssue,
    required this.clipboard,
    required this.onClipboard,
    this.updateTile,
  });
  final Widget? updateTile;
  final LibraryView view;
  final bool busy;
  final String? problem;
  final Future<void> Function(String endpoint, String key) onConnect;
  final Future<void> Function() onDisconnect;
  final Future<void> Function() onRefresh;
  final VoidCallback onBack;
  final VoidCallback onLegacy;
  final Future<void> Function(String) onPair;
  final Future<String> Function() onIssue;
  final ValueListenable<String>? clipboard;
  final ValueChanged<bool> onClipboard;

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  bool _issuing = false;
  bool _useKey = false;
  final _pair = TextEditingController();

  Future<void> _issue() async {
    setState(() => _issuing = true);
    try {
      final code = await widget.onIssue();
      if (!mounted || widget.view.endpoint == null) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('在另一台设备输入配对码'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  code,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    fontSize: 17,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '5 分钟内有效，仅可使用一次。重新生成会使旧码失效。持有此码的人可以加入你的账号并读取备忘录，请勿分享给他人。关闭窗口不会撤销配对码。',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('完成'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法生成配对码，请检查网络或升级同步服务')));
      }
    } finally {
      if (mounted) setState(() => _issuing = false);
    }
  }

  Future<void> _join() async {
    final code = _pair.text.trim();
    if (code.isEmpty || widget.busy) return;
    final agreed = await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('加入这台设备的账号？'),
        content: Text(
          '请确认配对码来自自己的设备。连接后，本机所有备忘录将与该账号合并。\n${Uri.tryParse(code.split("#").first)?.host ?? ""}',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('配对并同步'),
          ),
        ],
      ),
    );
    if (agreed == true && mounted && !widget.busy) {
      _pair.clear();
      await widget.onPair(code);
    }
  }

  Future<void> _toggle(bool enabled) async {
    if (enabled) {
      final agreed = await showCupertinoDialog<bool>(
        context: context,
        builder: (context) => CupertinoAlertDialog(
          title: const Text('开启跨设备剪贴板？'),
          content: const Text(
            '复制的文字会自动发送到同一账号已开启此功能的在线电脑，收到的内容会替换本机剪贴板。除密码库和明确标记的内容外，不识别密码或验证码。关闭窗口后仍会运行。',
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('开启'),
            ),
          ],
        ),
      );
      if (!mounted || agreed != true || widget.view.endpoint == null) return;
    }
    widget.onClipboard(enabled);
  }

  final _address = TextEditingController();
  final _key = TextEditingController();

  @override
  void didUpdateWidget(SyncSettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.view.endpoint != null && oldWidget.view.endpoint == null) {
      _pair.clear();
      _key.clear();
    }
  }

  @override
  void dispose() {
    _pair.dispose();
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
        content: const Text('本机备忘录会保留，修改将停止同步。可用原账号的配对码或同步密钥重新连接。'),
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
      _pair.clear();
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
                      title: Text('账号 · ${view.accountLabel}'),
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
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: widget.busy
                          ? null
                          : () => setState(() {
                              _pair.clear();
                              _key.clear();
                              _useKey = !_useKey;
                            }),
                      child: Text(_useKey ? '改用配对码' : '使用同步密钥'),
                    ),
                  ),
                  Text(
                    view.bound
                        ? '请使用原账号的配对码或密钥。'
                        : _useKey
                        ? '连接后，本机全部备忘录会加密并与该账号合并。'
                        : '在已连接的设备上打开「账户与同步」，点「生成配对码」。连接后本机笔记将与该账号合并。',
                    style: caption,
                  ),
                  const SizedBox(height: 16),
                  if (!_useKey)
                    group([
                      TextField(
                        controller: _pair,
                        enabled: !widget.busy,
                        autocorrect: false,
                        enableSuggestions: false,
                        enableIMEPersonalizedLearning: false,
                        onSubmitted: (_) => _join(),
                        decoration: const InputDecoration(
                          labelText: '一次性配对码',
                          hintText: '含服务地址的完整配对码',
                          contentPadding: EdgeInsets.all(16),
                        ),
                      ),
                    ])
                  else ...[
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
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: widget.busy
                        ? null
                        : (_useKey ? _connect : _join),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: const Color(0xFFFFC443),
                      foregroundColor: Colors.black,
                    ),
                    child: Text(
                      _useKey ? '连接并同步' : '配对并同步',
                      style: const TextStyle(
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
                    ListTile(
                      leading: const Icon(CupertinoIcons.link),
                      title: Text(_issuing ? '正在配对…' : '生成配对码'),
                      subtitle: const Text('将另一台设备加入同一账号'),
                      onTap: widget.busy || _issuing ? null : _issue,
                    ),
                    if (widget.clipboard case final status?) ...[
                      const Divider(indent: 18),
                      ValueListenableBuilder<String>(
                        valueListenable: status,
                        builder: (_, value, child) => SwitchListTile.adaptive(
                          title: const Text('跨设备剪贴板'),
                          subtitle: Text(
                            value.isEmpty ? '在 Mac 和 Windows 间直接复制粘贴文字' : value,
                          ),
                          value: value.isNotEmpty,
                          onChanged: _toggle,
                        ),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 18),
                  group([
                    TextButton(
                      onPressed: widget.busy || _issuing ? null : _disconnect,
                      child: Text(
                        '断开此设备',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ]),
                ],
                if (widget.updateTile case final tile?) ...[
                  const SizedBox(height: 18),
                  group([tile]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
