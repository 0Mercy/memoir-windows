import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../application/vault_service.dart';
import '../domain/vault_entry.dart';
import '../domain/vault_ports.dart';
import 'vault_widgets.dart';

enum _Mode { unlock, create, restore, merge, rotate }

class VaultAccess extends StatefulWidget {
  const VaultAccess({
    super.key,
    required this.service,
    required this.exit,
    required this.onUnlocked,
  }) : _requested = null,
       backup = null;
  const VaultAccess._({
    required this.service,
    required _Mode mode,
    required this.exit,
    this.backup,
  }) : _requested = mode,
       onUnlocked = null;

  final VaultService service;
  final VoidCallback exit;
  final VoidCallback? onUnlocked;
  final _Mode? _requested;
  final Uint8List? backup;
  @override
  State<VaultAccess> createState() => _VaultAccessState();
}

class _VaultAccessState extends State<VaultAccess> {
  final _password = TextEditingController();
  final _next = TextEditingController();
  final _confirm = TextEditingController();
  _Mode? _mode;
  Uint8List? _backup;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mode = widget._requested;
    _backup = widget.backup;
    if (_mode == null) _load();
  }

  @override
  void dispose() {
    _password.dispose();
    _next.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final exists = await widget.service.exists();
      if (mounted) setState(() => _mode = exists ? _Mode.unlock : _Mode.create);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取本机密码库。请保留原文件，检查存储后重试。');
    }
  }

  void _reset() {
    _password.clear();
    _next.clear();
    _confirm.clear();
    setState(() {
      _error = null;
      _backup = null;
      _mode = _Mode.create;
    });
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } catch (e) {
      if (mounted) setState(() => _error = safeVaultError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() => _run(() async {
    final bytes = await widget.service.pickBackup();
    if (!mounted || bytes == null) return;
    _reset();
    setState(() {
      _backup = bytes;
      _mode = _Mode.restore;
    });
  });

  Future<void> _submit() => _run(() async {
    final mode = _mode!;
    final service = widget.service;
    final current = _password.text;
    final next = _next.text;
    if (mode != _Mode.create && current.isEmpty) {
      throw const VaultException('请输入主密码。');
    }
    if (mode == _Mode.create || mode == _Mode.rotate) {
      final problem = VaultService.passwordError(next);
      if (problem != null) throw VaultException(problem);
      if (next != _confirm.text) throw const VaultException('两次输入的主密码不一致。');
    }
    switch (mode) {
      case _Mode.unlock:
        await service.unlock(current);
      case _Mode.create:
        await service.create(next);
      case _Mode.restore:
        await service.importBackup(_backup!, current, restore: true);
      case _Mode.merge:
        final n = await service.importBackup(_backup!, current, restore: false);
        if (mounted) {
          Navigator.pop(context, n == 0 ? '没有需要新增的记录' : '已新增 $n 条记录');
        }
        return;
      case _Mode.rotate:
        await service.changePassword(current, next);
        if (mounted) Navigator.pop(context, '主密码已更改，请重新导出备份');
        return;
    }
    if (mounted) widget.onUnlocked!();
  });

  @override
  Widget build(BuildContext context) {
    final mode = _mode;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    const lengthHint = '至少 ${VaultService.minPasswordLength} 个字符';
    final (title, text, action) = switch (mode) {
      _Mode.create => (
        '创建密码库',
        '设置独立主密码，$lengthHint。\n数据只保存在本机，忘记主密码将无法恢复。',
        '创建密码库',
      ),
      _Mode.unlock => ('密码库已锁定', '输入主密码以查看本机密码库', '解锁'),
      _Mode.restore => ('从备份恢复', '输入导出时的主密码。恢复后的密码库将沿用该主密码。', '恢复密码库'),
      _Mode.merge => ('导入加密备份', '相同内容会跳过，不同版本分别保留。\n本机已有记录和主密码不会被替换。', '确认导入'),
      _Mode.rotate => ('更改主密码', '$lengthHint。旧备份仍需原主密码才能打开，请在更改后重新备份。', '确认更改'),
      null => ('密码库', '', '重试'),
    };
    final rotate = mode == _Mode.rotate;
    final setup = mode == _Mode.create;
    final restore = mode == _Mode.restore;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: widget._requested == null && !restore ? '返回备忘录' : '返回',
          onPressed: _busy
              ? null
              : restore
              ? _reset
              : widget.exit,
          icon: const Icon(CupertinoIcons.chevron_back),
        ),
        actions: [if (widget._requested != null) const LockButton()],
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 36),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 370),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    CupertinoIcons.lock_shield_fill,
                    size: 62,
                    color: colors.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (text.isNotEmpty) VaultCaption(text, center: true),
                  const SizedBox(height: 12),
                  if (mode != null)
                    VaultGroup(
                      children: [
                        if (!setup)
                          VaultInput(
                            key: const ValueKey('vault-current'),
                            controller: _password,
                            label: rotate
                                ? '原主密码'
                                : _backup != null
                                ? '备份主密码'
                                : '主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                            autofocus: theme.platform != TargetPlatform.iOS,
                            submit: rotate ? null : _submit,
                          ),
                        if (setup || rotate) ...[
                          VaultInput(
                            key: const ValueKey('vault-new'),
                            controller: _next,
                            label: rotate ? '新主密码' : '主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                          ),
                          VaultInput(
                            key: const ValueKey('vault-repeat'),
                            controller: _confirm,
                            label: '确认主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                            submit: _submit,
                          ),
                        ],
                      ],
                    ),
                  if (_error != null)
                    VaultCaption(_error!, error: true, center: true),
                  const SizedBox(height: 18),
                  if (mode != null || _error != null)
                    FilledButton(
                      key: const ValueKey('vault-submit'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(46),
                        backgroundColor: const Color(0xffffc23d),
                        foregroundColor: const Color(0xff332003),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(13),
                        ),
                      ),
                      onPressed: _busy
                          ? null
                          : mode == null
                          ? _load
                          : _submit,
                      child: _busy
                          ? const CupertinoActivityIndicator()
                          : Text(
                              action,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  if (setup)
                    TextButton(
                      onPressed: _busy ? null : _pick,
                      child: const Text('从加密备份恢复'),
                    ),
                  if (mode == null && _error == null)
                    const CupertinoActivityIndicator(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class VaultSettings extends StatefulWidget {
  const VaultSettings({super.key, required this.service});
  final VaultService service;
  @override
  State<VaultSettings> createState() => _VaultSettingsState();
}

class _VaultSettingsState extends State<VaultSettings> {
  bool _busy = false;
  Future<void> _action(_Mode? mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = widget.service;
      if (mode == null) {
        final saved = await service.exportBackup();
        if (mounted && saved) vaultMessage(context, '已导出加密备份');
        return;
      }
      final backup = mode == _Mode.merge ? await service.pickBackup() : null;
      if (!mounted || mode == _Mode.merge && backup == null) return;
      final result = await vaultRoute<String>(
        context,
        VaultAccess._(
          service: service,
          mode: mode,
          backup: backup,
          exit: () => Navigator.pop(context),
        ),
      );
      if (mounted && result != null) vaultMessage(context, result);
    } catch (e) {
      if (mounted) vaultMessage(context, safeVaultError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget option(String text, IconData icon, _Mode? mode) => ListTile(
      leading: Icon(
        icon,
        color: Theme.of(context).colorScheme.primary,
        size: 22,
      ),
      title: Text(text),
      trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
      enabled: !_busy,
      onTap: () => _action(mode),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('密码库设置'), actions: const [LockButton()]),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(18),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  VaultGroup(
                    children: [
                      option('导出加密备份', CupertinoIcons.square_arrow_up, null),
                      option(
                        '导入加密备份',
                        CupertinoIcons.square_arrow_down,
                        _Mode.merge,
                      ),
                    ],
                  ),
                  const VaultCaption(
                    '仅保存在本机，不随备忘录同步。换机时，先导出备份，再在新设备上选择“从加密备份恢复”。请妥善保管备份和导出时的主密码。',
                  ),
                  const SizedBox(height: 12),
                  VaultGroup(
                    children: [
                      option('更改主密码', CupertinoIcons.lock_shield, _Mode.rotate),
                    ],
                  ),
                  const VaultCaption(
                    '闲置 1 分钟后自动锁定。切换应用时立即遮挡，1 分钟内可返回。锁定会丢弃尚未保存的编辑。',
                  ),
                  const VaultCaption(
                    '单字段复制后，应用会尝试在 30 秒后清理剪贴板。系统剪贴板历史或其他工具可能留有副本。',
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
