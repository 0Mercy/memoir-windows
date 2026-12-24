import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../clipboard/presentation/desktop_options.dart';
import '../../memos/application/memo_service.dart';
import '../../memos/presentation/memo_home_page.dart' show memoTime;
import '../application/desktop_clipboard.dart';
import '../application/sync_engine.dart';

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
    this.invitation,
    this.onRegister,
  });
  final Widget? updateTile;
  final Future<String?> Function({required bool issue})? invitation;
  final Future<void> Function(String, String, String)? onRegister;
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
  final DesktopClipboard? clipboard;
  final ValueChanged<bool> onClipboard;

  @override
  State<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends State<SyncSettingsPage> {
  bool _issuing = false;
  bool _useKey = false;
  final _pair = TextEditingController();

  bool _allowed = false;

  @override
  void initState() {
    super.initState();
    _permissions();
  }

  Future<void> _permissions() async {
    final view = widget.view;
    if (view.endpoint == null || widget.invitation == null) return;
    try {
      final result = await widget.invitation!(issue: false);
      if (mounted &&
          view.endpoint == widget.view.endpoint &&
          view.accountLabel == widget.view.accountLabel) {
        setState(() => _allowed = result != null);
      }
    } catch (_) {
      // Older servers still support ordinary sync and device pairing.
    }
  }

  Future<void> _invite() async {
    setState(() => _issuing = true);
    try {
      final code = await widget.invitation!(issue: true);
      if (!mounted || code == null || widget.view.endpoint == null) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('邀请朋友注册'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('可供一人注册独立账号，7 天内有效。'),
                const SizedBox(height: 14),
                SelectableText(
                  code,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Text(widget.view.endpoint!),
              ],
            ),
          ),
          actions: [
            TextButton.icon(
              icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
              label: const Text('复制邀请码'),
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: code));
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制邀请码，请私下发送给朋友')),
                    );
                  }
                } catch (_) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('复制失败，请手动选择邀请码')),
                    );
                  }
                }
              },
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('完成'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('生成邀请码失败，请检查权限、网络或未使用的邀请码数量')),
        );
      }
    } finally {
      if (mounted) setState(() => _issuing = false);
    }
  }

  Future<void> _register() async {
    final signup = await showDialog<({String code, String server})>(
      context: context,
      builder: (_) => const _SignupDialog(),
    );
    if (signup == null || !mounted || widget.view.bound) return;
    final key = SyncEngine.newRecoveryKey();
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('保存你的恢复密钥'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('密钥仅显示一次，遗失后无法找回。'),
              const SizedBox(height: 14),
              SelectableText(
                key,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              Text('确认后创建独立账号，本机全部备忘录将加密同步至 ${signup.server}。密码库仅保留在本机。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('已保存，注册并同步'),
          ),
        ],
      ),
    );
    if (accepted == true && mounted && !widget.view.bound) {
      await widget.onRegister!(signup.server, signup.code, key);
    }
  }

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
                SelectableText(
                  code,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    fontSize: 17,
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '5 分钟内有效，仅可使用一次。重新生成会使旧码失效。配对后，新设备将同步此账号的备忘录。关闭窗口不会撤销配对码。',
                ),
              ],
            ),
          ),
          actions: [
            _CopyPairCode(code: code),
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

  Future<void> _pastePair() async {
    final previous = _pair.text;
    String? code;
    try {
      code = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法读取剪贴板，请在输入框中手动粘贴')));
      }
      return;
    }
    if (!mounted ||
        widget.busy ||
        _useKey ||
        widget.view.endpoint != null ||
        _pair.text != previous) {
      return;
    }
    if (code == null || !SyncEngine.validPairCode(code)) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('剪贴板中没有完整的配对码')));
      return;
    }
    _pair.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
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
            '同一账号下开启共享的在线电脑可互相复制粘贴文字和图片。收到的内容会替换本机剪贴板，关闭窗口后仍可共享。',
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
    if (widget.view.endpoint != oldWidget.view.endpoint) {
      _allowed = false;
      _permissions();
    }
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
    final compact =
        MediaQuery.sizeOf(context).width < 450 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    final caption = Theme.of(context).textTheme.bodySmall!.copyWith(
      color: colors.onSurfaceVariant,
      fontSize: 13,
      height: 1.4,
    );
    final rule = Divider(
      indent: 16,
      endIndent: 16,
      color: colors.outlineVariant,
    );
    const chevron = Icon(CupertinoIcons.chevron_right, size: 15);
    Widget group(List<Widget> children) => Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTileTheme(
        data: ListTileThemeData(
          iconColor: colors.onSurfaceVariant,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 2,
          ),
          horizontalTitleGap: 12,
          minLeadingWidth: 22,
          titleTextStyle: Theme.of(context).textTheme.bodyMedium!.copyWith(
            color: colors.onSurface,
            fontSize: 15,
            fontWeight: FontWeight.w500,
          ),
          subtitleTextStyle: caption,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
    final syncButton = TextButton.icon(
      onPressed: widget.busy ? null : widget.onRefresh,
      style: TextButton.styleFrom(
        backgroundColor: colors.primary.withValues(alpha: .09),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      ),
      icon: const Icon(CupertinoIcons.arrow_clockwise, size: 16),
      label: const Text('立即同步'),
    );
    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        backgroundColor: colors.surface,
        scrolledUnderElevation: 0,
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
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: .10),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Icon(
                            connected
                                ? CupertinoIcons.cloud
                                : CupertinoIcons.lock_shield,
                            color: colors.primary,
                            size: 25,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                connected ? '跨设备同步' : '本地备忘录',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  fontSize: 17,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                detail,
                                style: widget.problem == null
                                    ? caption
                                    : caption.copyWith(color: colors.error),
                              ),
                            ],
                          ),
                        ),
                        if (widget.busy)
                          const CupertinoActivityIndicator()
                        else if (connected && !compact) ...[
                          const SizedBox(width: 12),
                          syncButton,
                        ],
                      ],
                    ),
                  ),
                  if (connected) ...[
                    rule,
                    ListTile(
                      leading: const Icon(
                        CupertinoIcons.person_crop_circle,
                        size: 22,
                      ),
                      title: Text('账号 · ${view.accountLabel}'),
                      subtitle: Text(view.endpoint!),
                    ),
                    if (compact && !widget.busy)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                        child: syncButton,
                      ),
                  ],
                ]),
                const SizedBox(height: 18),
                if (!connected) ...[
                  if (!view.bound && widget.onRegister != null) ...[
                    group([
                      ListTile(
                        leading: const Icon(CupertinoIcons.envelope),
                        title: const Text('使用邀请码注册'),
                        subtitle: const Text('创建独立账号，同步自己的备忘录'),
                        trailing: const Icon(
                          CupertinoIcons.chevron_right,
                          size: 16,
                        ),
                        onTap: widget.busy ? null : _register,
                      ),
                    ]),
                    const SizedBox(height: 18),
                  ],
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
                        decoration: InputDecoration(
                          labelText: '一次性配对码',
                          hintText: '含服务地址的完整配对码',
                          contentPadding: const EdgeInsets.all(16),
                          suffixIcon: IconButton(
                            tooltip: '粘贴配对码',
                            icon: const Icon(
                              CupertinoIcons.doc_on_clipboard,
                              size: 20,
                            ),
                            onPressed: widget.busy ? null : _pastePair,
                          ),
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
                    Text('密钥由自托管服务的管理员生成。', style: caption),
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
                  group([
                    ListTile(
                      leading: const Icon(CupertinoIcons.link, size: 22),
                      title: Text(_issuing ? '正在配对…' : '生成配对码'),
                      subtitle: const Text('将另一台设备加入同一账号'),
                      trailing: chevron,
                      onTap: widget.busy || _issuing ? null : _issue,
                    ),
                    if (_allowed) ...[
                      rule,
                      ListTile(
                        leading: const Icon(CupertinoIcons.envelope, size: 21),
                        title: const Text('生成邀请码'),
                        subtitle: const Text('邀请朋友注册独立账号，不共享你的内容'),
                        trailing: chevron,
                        onTap: widget.busy || _issuing ? null : _invite,
                      ),
                    ],
                    if (widget.clipboard case final status?) ...[
                      rule,
                      ValueListenableBuilder<String>(
                        valueListenable: status,
                        builder: (_, value, child) => SwitchListTile.adaptive(
                          secondary: const Icon(
                            CupertinoIcons.doc_on_clipboard,
                            size: 21,
                          ),
                          title: const Text('跨设备剪贴板'),
                          subtitle: Text(
                            value.isEmpty
                                ? '在 Mac 和 Windows 间直接复制粘贴文字和图片'
                                : '文字和图片 · $value',
                          ),
                          value: value.isNotEmpty,
                          onChanged: _toggle,
                        ),
                      ),
                    ],
                  ]),
                ],
                if (widget.clipboard?.history case final history?) ...[
                  const SizedBox(height: 18),
                  group([HistoryTile(history), rule, const LoginTile()]),
                ],
                if (widget.updateTile case final tile?) ...[
                  const SizedBox(height: 18),
                  group([tile]),
                ],
                if (connected) ...[
                  const SizedBox(height: 16),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '打开应用时自动同步。离线修改会在联网后重试，遇到冲突时保留副本。',
                      style: caption,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: widget.busy || _issuing ? null : _disconnect,
                      style: TextButton.styleFrom(
                        foregroundColor: colors.error,
                      ),
                      child: const Text('断开此设备'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SignupDialog extends StatefulWidget {
  const _SignupDialog();
  @override
  State<_SignupDialog> createState() => _SignupDialogState();
}

class _SignupDialogState extends State<_SignupDialog> {
  final _form = GlobalKey<FormState>();
  String code = '', server = SyncEngine.defaultServer;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('使用邀请码注册'),
    content: SingleChildScrollView(
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: '一次性邀请码',
                hintText: 'MEMO-…',
              ),
              onChanged: (v) => code = v.trim().toUpperCase(),
              validator: (_) =>
                  SyncEngine.validCode(code) ? null : '请填写完整的 MEMO 邀请码',
            ),
            TextFormField(
              initialValue: server,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(labelText: '同步服务器'),
              onChanged: (v) => server = v.trim(),
              validator: (_) {
                final uri = Uri.tryParse(server);
                return uri != null &&
                        uri.scheme == 'https' &&
                        uri.host.isNotEmpty &&
                        uri.userInfo.isEmpty &&
                        !uri.hasQuery &&
                        !uri.hasFragment &&
                        (uri.path.isEmpty || uri.path == '/')
                    ? null
                    : '请填写 HTTPS 服务地址';
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, (code: code, server: server));
          }
        },
        child: const Text('下一步'),
      ),
    ],
  );
}

class _CopyPairCode extends StatefulWidget {
  const _CopyPairCode({required this.code});
  final String code;

  @override
  State<_CopyPairCode> createState() => _CopyPairCodeState();
}

class _CopyPairCodeState extends State<_CopyPairCode> {
  bool _copying = false;
  bool _copied = false;
  bool _failed = false;

  Future<void> _copy() async {
    setState(() => _copying = true);
    try {
      await Clipboard.setData(ClipboardData(text: widget.code));
      _copied = true;
      _failed = false;
    } catch (_) {
      _copied = false;
      _failed = true;
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: _copying ? null : _copy,
    icon: Icon(
      _copied ? CupertinoIcons.check_mark : CupertinoIcons.doc_on_doc,
      size: 18,
    ),
    label: Text(
      _copied
          ? '已复制'
          : _failed
          ? '复制失败，重试'
          : '复制',
    ),
  );
}
