import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/vault_service.dart';
import '../domain/vault_entry.dart';
import 'vault_access.dart';
import 'vault_editor.dart';
import 'vault_widgets.dart';

class VaultBrowser extends StatefulWidget {
  const VaultBrowser({super.key, required this.service, required this.exit});
  final VaultService service;
  final VoidCallback exit;
  @override
  State<VaultBrowser> createState() => _VaultBrowserState();
}

class _VaultBrowserState extends State<VaultBrowser> {
  final _query = TextEditingController();
  final _search = FocusNode();
  String? _selected;
  String _filter = 'all';
  bool _writing = false;

  VaultService get service => widget.service;
  @override
  void dispose() {
    _query.dispose();
    _search.dispose();
    super.dispose();
  }

  void _reset() {
    _query.clear();
    _filter = 'all';
    _selected = null;
  }

  Future<void> _edit([VaultEntry? entry]) async {
    if (_writing) return;
    final saved = await vaultRoute<VaultEntry>(
      context,
      VaultEditor(entry: entry, service: service),
    );
    if (!mounted || saved == null) return;
    setState(() {
      if (entry == null || !saved.matches(_query.text)) _reset();
      _selected = saved.id;
    });
  }

  Future<void> _modify(VaultEntry entry, {bool delete = false}) async {
    if (_writing) return;
    if (delete) {
      VaultPrivacy.of(context).reveal(null);
      final confirmed = await vaultConfirm(
        context,
        title: '删除这条记录？',
        action: '确认删除',
        message: '删除后不会进入备忘录的“最近删除”。已有备份不受影响。',
      );
      if (!mounted || !confirmed) return;
    }
    setState(() => _writing = true);
    try {
      if (delete) {
        await service.delete(entry);
      } else {
        await service.save(entry.copyWith(favorite: !entry.favorite));
      }
      if (!mounted) return;
      setState(() {
        if (delete || _filter == 'favorites' && entry.favorite) {
          _selected = null;
        }
      });
      if (delete) vaultMessage(context, '记录已删除');
    } catch (e) {
      if (mounted) vaultMessage(context, safeVaultError(e));
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  Future<void> _settings() async {
    await vaultRoute<void>(
      context,
      VaultSettings(service: service),
      swipeBack: true,
    );
    if (mounted) setState(() {});
  }

  Future<void> _copy(VaultField field) async {
    try {
      await service.copy(field);
      if (mounted) vaultMessage(context, '已复制${field.label}');
    } catch (e) {
      if (mounted) vaultMessage(context, safeVaultError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final desktop =
        theme.platform == TargetPlatform.macOS ||
        theme.platform == TargetPlatform.windows;
    final wide = desktop && MediaQuery.sizeOf(context).width >= 720;
    final matches = service.entries
        .where(
          (e) =>
              e.matches(_query.text) &&
              (_filter == 'all' ||
                  (_filter == 'favorites' && e.favorite) ||
                  _filter == e.template.name),
        )
        .toList();
    final explicit = matches.where((e) => e.id == _selected).firstOrNull;
    final current = explicit ?? (wide ? matches.firstOrNull : null);
    final inDetail = !wide && current != null;
    final privacy = VaultPrivacy.of(context);
    void back() {
      privacy.reveal(null);
      if (inDetail) {
        setState(() => _selected = null);
      } else if (_query.text.isNotEmpty) {
        setState(() => _query.clear());
      } else {
        widget.exit();
      }
    }

    void find() {
      privacy.reveal(null);
      if (!wide) setState(() => _selected = null);
      _search.requestFocus();
    }

    void quickCopy(bool password) {
      if (_search.hasFocus || explicit == null || _writing) return;
      final fields = explicit.fields.where(
        (e) => password ? e.kind == FieldKind.password : e.kind.login,
      );
      if (fields.length == 1) {
        _copy(fields.single);
      } else {
        vaultMessage(context, '请使用对应字段旁的复制按钮');
      }
    }

    final list = _VaultList(
      query: _query,
      focus: _search,
      filter: _filter,
      matches: matches,
      active: current?.id,
      empty: service.entries.isEmpty,
      exit: widget.exit,
      onCreate: _edit,
      settings: _settings,
      onFilter: (value) {
        privacy.reveal(null);
        setState(() {
          _filter = value;
          _selected = null;
        });
      },
      onQuery: (_) {
        privacy.touch();
        privacy.reveal(null);
        setState(() => _selected = null);
      },
      onSelect: (entry) {
        privacy.reveal(null);
        _search.unfocus();
        setState(() => _selected = entry.id);
      },
    );
    final details = current == null
        ? Center(
            child: Icon(
              CupertinoIcons.lock_shield,
              size: 76,
              color: colors.outlineVariant,
            ),
          )
        : _Details(
            key: ValueKey(current.id),
            entry: current,
            back: wide ? null : back,
            onEdit: () => _edit(current),
            onFavorite: () => _modify(current),
            onDelete: () => _modify(current, delete: true),
            onCopy: _copy,
          );

    return CallbackShortcuts(
      bindings: {
        if (desktop) ...{
          for (final meta in [true, false]) ...{
            SingleActivator(
              LogicalKeyboardKey.keyN,
              meta: meta,
              control: !meta,
            ): () =>
                _edit(),
            SingleActivator(
              LogicalKeyboardKey.keyF,
              meta: meta,
              control: !meta,
            ): find,
            SingleActivator(
              LogicalKeyboardKey.keyB,
              meta: meta,
              control: !meta,
            ): () =>
                quickCopy(false),
            SingleActivator(
              LogicalKeyboardKey.keyC,
              meta: meta,
              control: !meta,
              shift: true,
            ): () =>
                quickCopy(true),
          },
          const SingleActivator(LogicalKeyboardKey.escape): back,
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: AbsorbPointer(
              absorbing: _writing,
              child: wide
                  ? Row(
                      children: [
                        SizedBox(
                          width: (MediaQuery.sizeOf(context).width * .34).clamp(
                            300,
                            384,
                          ),
                          child: ColoredBox(color: colors.surface, child: list),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: details),
                      ],
                    )
                  : inDetail
                  ? details
                  : list,
            ),
          ),
        ),
      ),
    );
  }
}

class _VaultList extends StatelessWidget {
  const _VaultList({
    required this.query,
    required this.focus,
    required this.filter,
    required this.matches,
    required this.active,
    required this.empty,
    required this.exit,
    required this.settings,
    required this.onCreate,
    required this.onQuery,
    required this.onFilter,
    required this.onSelect,
  });
  final TextEditingController query;
  final FocusNode focus;
  final String filter;
  final String? active;
  final bool empty;
  final List<VaultEntry> matches;
  final ValueChanged<String> onQuery;
  final ValueChanged<String> onFilter;
  final ValueChanged<VaultEntry> onSelect;
  final VoidCallback exit, settings, onCreate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final category = VaultTemplate.values
        .where((t) => t.name == filter)
        .firstOrNull;
    final accent = colors.primary;
    Widget chip(
      String text,
      bool active, {
      VoidCallback? tap,
      bool menu = false,
    }) {
      final color = active ? accent : colors.onSurfaceVariant;
      return Material(
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        color: active ? accent.withValues(alpha: .13) : Colors.transparent,
        child: InkWell(
          onTap: tap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                if (menu) ...[
                  const SizedBox(width: 4),
                  Icon(CupertinoIcons.chevron_down, size: 13, color: color),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 2, 6, 0),
          child: Row(
            children: [
              IconButton(
                tooltip: '返回备忘录',
                onPressed: exit,
                icon: const Icon(CupertinoIcons.chevron_back, size: 21),
              ),
              const Spacer(),
              IconButton(
                tooltip: '密码库设置',
                onPressed: settings,
                icon: const Icon(CupertinoIcons.gear, size: 22),
              ),
              const LockButton(),
              IconButton(
                tooltip: '新建记录',
                onPressed: onCreate,
                icon: Icon(CupertinoIcons.plus, color: accent, size: 24),
              ),
            ],
          ),
        ),
        Expanded(
          child: CustomScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '密码库',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -.5,
                        ),
                      ),
                      const SizedBox(height: 12),
                      CupertinoSearchTextField(
                        controller: query,
                        focusNode: focus,
                        placeholder: '搜索名称、别名或账号',
                        style: TextStyle(color: colors.onSurface, fontSize: 15),
                        onChanged: onQuery,
                        autocorrect: false,
                        enableIMEPersonalizedLearning: false,
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 2,
                        runSpacing: 4,
                        children: [
                          chip(
                            '全部',
                            filter == 'all',
                            tap: () => onFilter('all'),
                          ),
                          chip(
                            '收藏',
                            filter == 'favorites',
                            tap: () => onFilter('favorites'),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '按分类查看',
                            onSelected: onFilter,
                            initialValue: category?.name,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            color: colors.surface,
                            surfaceTintColor: Colors.transparent,
                            itemBuilder: (context) => [
                              for (final template in VaultTemplate.values)
                                PopupMenuItem(
                                  value: template.name,
                                  child: Row(
                                    children: [
                                      VaultBadge(template, size: 25),
                                      const SizedBox(width: 10),
                                      Flexible(child: Text(template.label)),
                                    ],
                                  ),
                                ),
                            ],
                            child: chip(
                              category?.label ?? '分类',
                              category != null,
                              menu: true,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (matches.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            empty
                                ? CupertinoIcons.lock_shield
                                : CupertinoIcons.search,
                            size: 40,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            empty ? '还没有记录' : '没有匹配的记录',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (empty)
                            TextButton(
                              onPressed: onCreate,
                              child: const Text('添加第一条记录'),
                            ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 18),
                  sliver: SliverList.builder(
                    itemCount: matches.length,
                    itemBuilder: (context, i) {
                      final entry = matches[i];
                      final selected = active == entry.id;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Material(
                          color: selected
                              ? accent.withValues(alpha: .14)
                              : colors.surface,
                          borderRadius: BorderRadius.circular(12),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => onSelect(entry),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 12,
                              ),
                              child: Row(
                                children: [
                                  VaultBadge(entry.template),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 16,
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          entry.importedCopy
                                              ? '导入副本 · ${entry.subtitle}'
                                              : entry.subtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (entry.favorite)
                                    Icon(
                                      CupertinoIcons.star_fill,
                                      size: 16,
                                      color: accent,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({
    super.key,
    required this.entry,
    required this.back,
    required this.onEdit,
    required this.onFavorite,
    required this.onDelete,
    required this.onCopy,
  });
  final VaultEntry entry;
  final VoidCallback? back;
  final VoidCallback onEdit, onFavorite, onDelete;
  final ValueChanged<VaultField> onCopy;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final privacy = VaultPrivacy.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          child: Row(
            children: [
              if (back != null)
                IconButton(
                  tooltip: '返回密码库',
                  onPressed: back,
                  icon: const Icon(CupertinoIcons.chevron_back, size: 21),
                ),
              const Spacer(),
              IconButton(
                tooltip: entry.favorite ? '取消收藏' : '收藏记录',
                onPressed: onFavorite,
                icon: Icon(
                  entry.favorite
                      ? CupertinoIcons.star_fill
                      : CupertinoIcons.star,
                  size: 21,
                  color: colors.primary,
                ),
              ),
              TextButton(
                onPressed: onEdit,
                child: const Text('编辑', style: TextStyle(fontSize: 16)),
              ),
              if (back != null) const LockButton(),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Column(
                  children: [
                    VaultBadge(entry.template, size: 62),
                    const SizedBox(height: 14),
                    Text(
                      entry.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (entry.importedCopy) const VaultCaption('导入副本 · 原记录已保留'),
                    const SizedBox(height: 24),
                    VaultGroup(
                      children: [
                        for (final field in entry.fields)
                          Builder(
                            builder: (context) {
                              final visible = identical(privacy.shown, field);
                              final hide = field.kind.hidden && !visible;
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(16, 9, 4, 9),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            field.label,
                                            style: TextStyle(
                                              fontSize: 13,
                                              color: colors.onSurfaceVariant,
                                            ),
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            hide ? '••••••••' : field.value,
                                            style: TextStyle(
                                              fontSize: 16,
                                              letterSpacing: hide ? 2 : null,
                                              height: 1.35,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (field.kind.hidden)
                                      IconButton(
                                        tooltip:
                                            '${visible ? '隐藏' : '显示'}${field.label}',
                                        onPressed: () => privacy.reveal(
                                          visible ? null : field,
                                        ),
                                        icon: Icon(
                                          visible
                                              ? CupertinoIcons.eye_slash
                                              : CupertinoIcons.eye,
                                          size: 20,
                                        ),
                                      ),
                                    IconButton(
                                      tooltip: '复制${field.label}',
                                      onPressed: () => onCopy(field),
                                      icon: Icon(
                                        CupertinoIcons.doc_on_doc,
                                        size: 20,
                                        color: colors.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    TextButton(
                      onPressed: onDelete,
                      child: Text(
                        '删除记录',
                        style: TextStyle(color: colors.error),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
