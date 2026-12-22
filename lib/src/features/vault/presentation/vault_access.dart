import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../application/vault_service.dart';
import '../domain/vault_entry.dart';
import '../domain/vault_ports.dart';
import 'vault_widgets.dart';

enum _Mode {
  unlock,
  device,
  create,
  restore,
  merge,
  rotate,
  enable,
  disable,
  export,
}

class VaultAccess extends StatefulWidget {
  const VaultAccess({
    super.key,
    required this.service,
    required this.exit,
    required this.onUnlocked,
    required this.autoOpen,
  }) : _requested = null,
       backup = null;
  const VaultAccess._({
    required this.service,
    required _Mode mode,
    required this.exit,
    this.backup,
  }) : _requested = mode,
       autoOpen = false,
       onUnlocked = null;

  final VaultService service;
  final VoidCallback exit;
  final VoidCallback? onUnlocked;
  final bool autoOpen;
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
  bool _requirePassword = false;
  bool _faceEnabled = false;
  bool get _needsCurrent => switch (_mode) {
    _Mode.unlock ||
    _Mode.disable ||
    _Mode.rotate ||
    _Mode.restore ||
    _Mode.merge => true,
    _ => false,
  };
  bool get _needsNew =>
      _mode == _Mode.enable ||
      _mode == _Mode.rotate ||
      _mode == _Mode.export ||
      (_mode == _Mode.create && _requirePassword);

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
      final mode = await widget.service.accessMode();
      _faceEnabled =
          mode == VaultAccessMode.password &&
          await widget.service.faceStatus() == FaceStatus.enabled;
      if (!mounted) return;
      if (mode == VaultAccessMode.device && widget.autoOpen) {
        await _run(() async {
          await widget.service.openDevice();
          if (mounted) widget.onUnlocked!();
        });
        if (mounted && !widget.service.unlocked) {
          setState(() => _mode = _Mode.device);
        }
        return;
      }
      setState(() {
        _error = null;
        _mode = switch (mode) {
          VaultAccessMode.empty => _Mode.create,
          VaultAccessMode.password => _Mode.unlock,
          VaultAccessMode.device => _Mode.device,
        };
      });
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
    if (_needsCurrent && current.isEmpty) {
      throw VaultException(_backup != null ? '请输入备份密码。' : '请输入主密码。');
    }
    if (_needsNew) {
      final problem = VaultService.passwordError(next);
      final label = mode == _Mode.export ? '备份密码' : '主密码';
      if (problem != null) {
        throw VaultException(problem.replaceAll('主密码', label));
      }
      if (next != _confirm.text) throw VaultException('两次输入的$label不一致。');
    }
    switch (mode) {
      case _Mode.unlock:
        await service.unlock(current);
      case _Mode.device:
        await service.openDevice();
      case _Mode.create:
        await service.create(_requirePassword ? next : null);
      case _Mode.enable:
        await service.enablePassword(next);
        if (mounted) Navigator.pop(context, '已开启主密码验证');
        return;
      case _Mode.disable:
        await service.disablePassword(current);
        if (mounted) Navigator.pop(context, '本机已改为免密打开');
        return;
      case _Mode.export:
        final saved = await service.exportBackup(backupPassword: next);
        if (mounted) Navigator.pop(context, saved ? '已导出加密备份' : null);
        return;
      case _Mode.restore:
        await service.importBackup(
          _backup!,
          current,
          restore: true,
          keepPassword: _requirePassword,
        );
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
        _requirePassword
            ? '设置独立主密码，$lengthHint。忘记后无法找回。'
            : '默认免密打开，数据在本机加密。能使用这台已解锁设备的人也能查看密码库。',
        '创建密码库',
      ),
      _Mode.unlock => ('密码库已锁定', '输入主密码以查看本机密码库', '解锁'),
      _Mode.device => ('密码库已收起', '本机未开启主密码验证。', '重新打开'),
      _Mode.enable => ('设置主密码', '$lengthHint。下次打开密码库时需要输入。', '开启主密码验证'),
      _Mode.disable => (
        '关闭主密码验证',
        '请输入原主密码。关闭后，能使用这台已解锁设备的人也能查看密码库。旧备份仍需原密码。',
        '确认关闭',
      ),
      _Mode.export => ('设置备份密码', '$lengthHint。仅用于恢复这份备份，不改变本机的免密设置。', '导出加密备份'),
      _Mode.restore => (
        '从备份恢复',
        _requirePassword ? '输入导出时的密码，恢复后使用该密码打开。' : '输入导出时的密码。恢复后本机默认免密打开。',
        '恢复密码库',
      ),
      _Mode.merge => ('导入加密备份', '相同内容会跳过，不同版本分别保留。\n本机已有记录和主密码不会被替换。', '确认导入'),
      _Mode.rotate => ('更改主密码', '$lengthHint。旧备份仍需原主密码才能打开，请在更改后重新备份。', '确认更改'),
      null => ('密码库', '', '重试'),
    };
    final rotate = mode == _Mode.rotate;
    final exporting = mode == _Mode.export;
    final setup = mode == _Mode.create;
    final restore = mode == _Mode.restore;
    final page = Scaffold(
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
                  if (setup || restore)
                    SwitchListTile.adaptive(
                      key: const ValueKey('vault-use-password'),
                      title: const Text('使用主密码解锁'),
                      contentPadding: EdgeInsets.zero,
                      value: _requirePassword,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              _requirePassword = value;
                              _next.clear();
                              _confirm.clear();
                              _error = null;
                            }),
                    ),
                  if (_needsCurrent || _needsNew)
                    VaultGroup(
                      children: [
                        if (_needsCurrent)
                          VaultInput(
                            key: const ValueKey('vault-current'),
                            controller: _password,
                            label: rotate || mode == _Mode.disable
                                ? '原主密码'
                                : _backup != null
                                ? '备份密码'
                                : '主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                            autofocus: theme.platform != TargetPlatform.iOS,
                            submit: rotate ? null : _submit,
                          ),
                        if (_needsNew) ...[
                          VaultInput(
                            key: const ValueKey('vault-new'),
                            controller: _next,
                            label: exporting
                                ? '备份密码'
                                : rotate
                                ? '新主密码'
                                : '主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                          ),
                          VaultInput(
                            key: const ValueKey('vault-repeat'),
                            controller: _confirm,
                            label: exporting ? '确认备份密码' : '确认主密码',
                            kind: FieldKind.password,
                            enabled: !_busy,
                            fixedMask: true,
                            submit: _submit,
                          ),
                        ],
                      ],
                    ),
                  if (mode == _Mode.unlock && _faceEnabled)
                    OutlinedButton.icon(
                      icon: const Icon(CupertinoIcons.viewfinder),
                      label: const Text('使用面容 ID 解锁'),
                      onPressed: _busy
                          ? null
                          : () => _run(() async {
                              _password.clear();
                              await widget.service.unlockFaceID();
                              if (mounted) widget.onUnlocked!();
                            }),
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
    return PopScope(canPop: !_busy, child: page);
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
  FaceStatus _face = FaceStatus.unsupported;
  @override
  void initState() {
    super.initState();
    _loadFace();
  }

  Future<void> _loadFace() async {
    final status = await widget.service.faceStatus();
    if (mounted) setState(() => _face = status);
  }

  Future<void> _toggleFace(bool value) async {
    setState(() => _busy = true);
    try {
      await widget.service.setFaceID(value);
      await _loadFace();
    } catch (e) {
      if (mounted) vaultMessage(context, safeVaultError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _action(_Mode? mode) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final service = widget.service;
      if (mode == null && !service.passwordRequired) mode = _Mode.export;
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
      if (mounted && result != null) {
        if (mode == _Mode.enable || mode == _Mode.disable) {
          VaultPrivacy.of(context).refresh();
        }
        vaultMessage(context, result);
        await _loadFace();
      }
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
    final page = Scaffold(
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
                    '仅保存在本机，不随备忘录同步。换机时，先导出备份，再在新设备上选择“从加密备份恢复”。请妥善保管导出时的密码。',
                  ),
                  const SizedBox(height: 12),
                  VaultGroup(
                    children: [
                      SwitchListTile.adaptive(
                        title: const Text('使用主密码解锁'),
                        value: widget.service.passwordRequired,
                        onChanged: _busy
                            ? null
                            : (v) => _action(v ? _Mode.enable : _Mode.disable),
                      ),
                      if (_face != FaceStatus.unsupported)
                        SwitchListTile.adaptive(
                          title: const Text('使用面容 ID 解锁'),
                          subtitle: Text(
                            !widget.service.passwordRequired
                                ? '请先开启主密码，以便面容 ID 不可用时解锁。'
                                : _face == FaceStatus.unavailable
                                ? '请先在系统设置中启用面容 ID。'
                                : '仅限这台 iPhone。更改主密码或重新录入面容后需重新开启。',
                          ),
                          value:
                              widget.service.passwordRequired &&
                              _face == FaceStatus.enabled,
                          onChanged:
                              _busy ||
                                  !widget.service.passwordRequired ||
                                  _face == FaceStatus.unavailable
                              ? null
                              : _toggleFace,
                        ),
                      if (widget.service.passwordRequired)
                        option(
                          '更改主密码',
                          CupertinoIcons.lock_shield,
                          _Mode.rotate,
                        ),
                    ],
                  ),
                  VaultCaption(
                    !widget.service.passwordRequired
                        ? '本机免密打开，导出时单独设置备份密码。闲置 1 分钟后收起，未保存的编辑会丢失。'
                        : '闲置 1 分钟后自动锁定。切换应用时立即遮挡，1 分钟内可返回。锁定会丢弃尚未保存的编辑。',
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
    return PopScope(canPop: !_busy, child: page);
  }
}
