import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../application/vault_service.dart';
import '../domain/vault_entry.dart';
import 'vault_widgets.dart';

class _DraftField {
  _DraftField(this.kind, String title, [String value = ''])
    : label = TextEditingController(text: title),
      text = TextEditingController(text: value);
  final FieldKind kind;
  final TextEditingController label;
  final TextEditingController text;
  void dispose() {
    label.dispose();
    text.dispose();
  }
}

class VaultEditor extends StatefulWidget {
  const VaultEditor({super.key, required this.service, this.entry});
  final VaultService service;
  final VaultEntry? entry;
  @override
  State<VaultEditor> createState() => _VaultEditorState();
}

class _VaultEditorState extends State<VaultEditor> {
  final _name = TextEditingController();
  final _alias = TextEditingController();
  final _fields = <_DraftField>[];
  final _scroll = ScrollController();
  VaultTemplate? _template;
  bool _manage = false;
  bool _saving = false;
  bool _dirty = false;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    if (entry != null) {
      _template = entry.template;
      _name.text = entry.name;
      _alias.text = entry.alias;
      for (final f in entry.fields) {
        _fields.add(_DraftField(f.kind, f.label, f.value));
      }
      _listen();
    }
  }

  void _listen() {
    _name.addListener(_changed);
    _alias.addListener(_changed);
    for (final f in _fields) {
      f.text.addListener(_changed);
      f.label.addListener(_changed);
    }
  }

  void _changed() => _dirty = true;

  @override
  void dispose() {
    _scroll.dispose();
    _name.dispose();
    _alias.dispose();
    for (final f in _fields) {
      f.dispose();
    }
    super.dispose();
  }

  void _choose(VaultTemplate template) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _template = template;
      if (template == VaultTemplate.apple) _name.text = 'Apple';
      for (final kind in template.kinds) {
        _fields.add(_DraftField(kind, template.fieldLabel(kind)));
      }
      _listen();
    });
  }

  void _add(FieldKind kind) {
    var label = kind.label;
    var i = 2;
    while (_fields.any((f) => f.label.text == label)) {
      label = '${kind.label} ${i++}';
    }
    final field = _DraftField(kind, label);
    field.text.addListener(_changed);
    field.label.addListener(_changed);
    setState(() {
      _fields.add(field);
      _dirty = true;
      _manage = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _cancel() async {
    if (_saving || _confirming) return;
    VaultPrivacy.of(context).reveal(null);
    _confirming = true;
    final discard =
        !_dirty ||
        await vaultConfirm(
          context,
          title: '放弃本次编辑？',
          action: '放弃编辑',
          message: '已保存的记录不会改变。',
        );
    _confirming = false;
    if (mounted && discard) Navigator.pop(context);
  }

  void _move(int index, int direction) {
    FocusScope.of(context).unfocus();
    setState(() {
      final field = _fields.removeAt(index);
      _fields.insert(index + direction, field);
      _dirty = true;
    });
  }

  void _remove(_DraftField field) {
    setState(() {
      _fields.remove(field);
      _dirty = true;
    });
    field.dispose();
  }

  Future<void> _generate(_DraftField field) async {
    FocusScope.of(context).unfocus();
    VaultPrivacy.of(context).reveal(null);
    final value = await showDialog<String>(
      context: context,
      useRootNavigator: false,
      builder: (_) => _Generator(replace: field.text.text.isNotEmpty),
    );
    if (!mounted || value == null) return;
    field.text.text = value;
    vaultMessage(context, '已生成新密码，保存后生效');
  }

  String? _collect(List<VaultField> result) {
    if (_name.text.trim().isEmpty) return '请输入名称。';
    if (_name.text.trim().length > 120 || _alias.text.trim().length > 80) {
      return '请缩短名称或别名。';
    }
    final labels = <String>{};
    for (final f in _fields) {
      final label = f.label.text.trim();
      final text = f.text.text;
      if (text.isEmpty) continue;
      if (label.isEmpty || label.length > 80 || !labels.add(label)) {
        return '请在“管理字段”中填写不重复的字段名，最多 80 个字符。';
      }
      final field = VaultField(f.kind, label, text);
      if (!field.valid) {
        return f.kind == FieldKind.card
            ? '银行卡号请填写 8 至 19 位数字，不带空格。'
            : '字段包含无效字符或内容过长。';
      }
      result.add(field);
    }
    if (_template == VaultTemplate.bank &&
        !result.any((f) => f.kind == FieldKind.card)) {
      return '请添加并填写银行卡号。';
    }
    if (result.isEmpty) return '请至少填写一个字段。';
    return null;
  }

  Future<void> _save() async {
    if (_saving || _confirming || _template == null) return;
    FocusScope.of(context).unfocus();
    final fields = <VaultField>[];
    final problem = _collect(fields);
    if (problem != null) {
      vaultMessage(context, problem);
      return;
    }
    final prior = widget.entry;
    final record = VaultEntry(
      id: prior?.id ?? const Uuid().v4(),
      name: _name.text.trim(),
      alias: _alias.text.trim(),
      template: _template!,
      fields: fields,
      importedCopy: prior?.importedCopy ?? false,
      favorite: prior?.favorite ?? false,
    );
    setState(() => _saving = true);
    try {
      await widget.service.save(record);
      if (mounted) Navigator.of(context).pop(record);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      vaultMessage(context, safeVaultError(e));
    }
  }

  Widget _templates() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const VaultCaption('选择模板'),
      VaultGroup(
        children: [
          for (final t in VaultTemplate.values)
            ListTile(
              key: ValueKey('template-${t.name}'),
              leading: VaultBadge(t, size: 38),
              title: Text(t.label),
              subtitle: Text(
                t == VaultTemplate.custom
                    ? '自行添加字段'
                    : t.kinds.map(t.fieldLabel).join('、'),
                style: const TextStyle(fontSize: 13),
              ),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
              onTap: () => _choose(t),
            ),
        ],
      ),
    ],
  );

  Widget _field(_DraftField field, int index) {
    final kind = field.kind;
    if (_manage) {
      return Column(
        key: ObjectKey(field),
        children: [
          VaultInput(controller: field.label, label: '字段名称 · ${kind.label}'),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: '上移',
                onPressed: index == 0 ? null : () => _move(index, -1),
                icon: const Icon(CupertinoIcons.arrow_up, size: 19),
              ),
              IconButton(
                tooltip: '下移',
                onPressed: index == _fields.length - 1
                    ? null
                    : () => _move(index, 1),
                icon: const Icon(CupertinoIcons.arrow_down, size: 19),
              ),
              IconButton(
                tooltip: '移除字段',
                onPressed: () => _remove(field),
                icon: Icon(
                  CupertinoIcons.minus_circle,
                  size: 20,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ),
        ],
      );
    }
    return Row(
      key: ObjectKey(field),
      children: [
        Expanded(
          child: VaultInput(
            controller: field.text,
            label: field.label.text.isEmpty ? kind.label : field.label.text,
            kind: kind,
          ),
        ),
        if (kind == FieldKind.password)
          IconButton(
            tooltip: '生成密码',
            onPressed: () => _generate(field),
            icon: Icon(
              CupertinoIcons.wand_stars,
              size: 22,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
      ],
    );
  }

  Widget _form(VaultTemplate template) {
    final colors = Theme.of(context).colorScheme;
    final nameLabel = switch (template) {
      VaultTemplate.bank => '银行名称',
      VaultTemplate.cloud => '服务商',
      VaultTemplate.email => '邮箱服务商',
      _ => '名称',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            VaultBadge(template, size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                template.label,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        VaultGroup(
          children: [
            VaultInput(
              key: const ValueKey('entry-name'),
              controller: _name,
              label: nameLabel,
            ),
            VaultInput(
              key: const ValueKey('entry-alias'),
              controller: _alias,
              label: '别名（选填）',
              hint: '个人、工作…',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            const Expanded(child: VaultCaption('记录内容')),
            if (_fields.isNotEmpty || _manage)
              TextButton(
                onPressed: () => setState(() => _manage = !_manage),
                child: Text(_manage ? '完成管理' : '管理字段'),
              ),
          ],
        ),
        VaultGroup(
          children: [
            for (var i = 0; i < _fields.length; i++) _field(_fields[i], i),
            if (_fields.length < 40)
              PopupMenuButton<FieldKind>(
                tooltip: '添加字段',
                onSelected: _add,
                color: colors.surface,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                itemBuilder: (ctx) => [
                  for (final kind in FieldKind.values)
                    PopupMenuItem(
                      value: kind,
                      child: Row(
                        children: [
                          Expanded(child: Text(kind.label)),
                          if (kind.hidden)
                            const Icon(CupertinoIcons.lock, size: 16),
                        ],
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.all(15),
                  child: Row(
                    children: [
                      Icon(
                        CupertinoIcons.plus_circle,
                        size: 20,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 9),
                      Text(
                        '添加字段',
                        style: TextStyle(color: colors.primary, fontSize: 15),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        if (template == VaultTemplate.bank)
          const VaultCaption('卡号仅填写数字，默认隐藏。请勿在此记录取款或支付密码。'),
        const VaultCaption('空字段不会保存。敏感内容请用“密码”或“隐藏文本”。锁定后会丢弃未保存的编辑。'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.escape): _cancel,
      const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _save,
      const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
    },
    child: Focus(
      autofocus: true,
      child: Scaffold(
        appBar: AppBar(
          leadingWidth: 68,
          leading: TextButton(onPressed: _cancel, child: const Text('取消')),
          title: Text(widget.entry == null ? '新建记录' : '编辑记录'),
          actions: [
            const LockButton(),
            if (_template != null)
              TextButton(
                onPressed: _saving ? null : _save,
                child: const Text(
                  '保存',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: AbsorbPointer(
              absorbing: _saving,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 32),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: _template == null ? _templates() : _form(_template!),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _Generator extends StatefulWidget {
  const _Generator({required this.replace});
  final bool replace;
  @override
  State<_Generator> createState() => _GeneratorState();
}

class _GeneratorState extends State<_Generator> {
  int _length = 20;
  bool _symbols = true;

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    surfaceTintColor: Colors.transparent,
    title: const Text(
      '生成密码',
      style: TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
    ),
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('长度  $_length 位'),
          Slider(
            min: 12,
            max: 64,
            divisions: 52,
            value: _length.toDouble(),
            onChanged: (value) => setState(() => _length = value.round()),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text('包含符号'),
            value: _symbols,
            onChanged: (v) => setState(() => _symbols = v),
          ),
          if (widget.replace) const VaultCaption('生成后会替换当前输入框中的密码。'),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(
          context,
          generatePassword(length: _length, symbols: _symbols),
        ),
        child: Text(widget.replace ? '生成并替换' : '生成'),
      ),
    ],
  );
}
