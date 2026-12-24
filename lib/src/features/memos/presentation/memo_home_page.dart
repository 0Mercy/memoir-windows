import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/utils/memo_title.dart';
import '../domain/memo.dart';
import 'memo_actions.dart';
import 'memo_columns.dart';
import 'memo_editor_page.dart';
import 'memo_sidebar.dart';

String memoTime(DateTime date) =>
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';

String _section(DateTime? date, DateTime today) {
  if (date == null) return '更早';
  final days = DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(date.year, date.month, date.day)).inDays;
  if (days <= 0) return '今天';
  if (days == 1) return '昨天';
  if (days < 7) return '过去 7 天';
  if (days < 30) return '过去 30 天';
  return date.year == today.year ? '${date.month}月' : '${date.year}年';
}

class MemoHomePage extends StatefulWidget {
  const MemoHomePage({
    super.key,
    required this.initialId,
    required this.copyImage,
    required this.batch,
    required this.departing,
    required this.initialWidths,
    required this.saveWidths,
    required this.memos,
    required this.folders,
    required this.placements,
    required this.editFolder,
    required this.move,
    required this.pin,
    required this.onOpen,
    required this.editor,
    required this.onSettings,
    required this.onDelete,
    required this.onTrash,
    this.onHistory,
    required this.onVault,
    required this.trashCount,
    required this.pending,
    this.onRefresh,
    this.syncProblem,
  });
  final Future<void> Function(Uint8List bytes) copyImage;
  final MemoEditorPage Function(
    Memo?,
    String?, {
    Key? key,
    VoidCallback? onClose,
    ValueChanged<Memo>? onSaved,
  })
  editor;
  final Set<String> departing;
  final String? initialId;
  final Future<bool> Function(List<Memo> notes, String? folder) batch;
  final ColumnWidths? initialWidths;
  final Future<void> Function(ColumnWidths) saveWidths;
  final List<Memo> memos;
  final void Function(Memo?, String?) onOpen;
  final Map<String, String> folders;
  final Map<String, Placement> placements;
  final EditFolder editFolder;
  final FileMemo move;
  final void Function(Memo, bool) pin;
  final VoidCallback onSettings;
  final ValueChanged<Memo> onDelete;
  final VoidCallback onTrash;
  final VoidCallback? onHistory;
  final VoidCallback? onVault;
  final int trashCount;
  final int pending;
  final String? syncProblem;
  final Future<void> Function()? onRefresh;

  @override
  State<MemoHomePage> createState() => MemoHomePageState();
}

class MemoHomePageState extends State<MemoHomePage> {
  var _editorKey = GlobalKey<MemoEditorPageState>();
  String? _activeId;
  bool _draft = false;
  bool _initialized = false;
  bool _selecting = false;
  bool _working = false;
  final _checked = <String, Memo>{};

  void _exitSelection() {
    _selecting = false;
    _checked.clear();
  }

  void _startSelection([Memo? first]) => _afterSave(() {
    _listFocus.requestFocus();
    if (first == null && _scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (first != null) _checked[first.id] = first;
      if (_draft) _activate(null);
      _selecting = true;
    });
  });

  Future<void> _applySelection({required bool move}) async {
    if (_working || _checked.isEmpty) return;
    final notes = _checked.values.toList();
    String? folder;
    if (move) {
      folder = await chooseFolder(context, widget.folders, null);
      if (folder == null) return;
    } else if (!await confirmDelete(context, count: notes.length)) {
      return;
    }
    if (!mounted) return;
    setState(() => _working = true);
    final success = await widget.batch(notes, folder);
    if (mounted) {
      setState(() {
        _working = false;
        if (success) _exitSelection();
      });
    }
  }

  bool _switching = false;
  Future<bool> saveBeforeUpdate() async {
    if (_working || _switching) return false;
    final editor = _editorKey.currentState;
    return editor == null || await editor.saveBeforeSwitch();
  }

  bool get _desktop => switch (Theme.of(context).platform) {
    TargetPlatform.macOS || TargetPlatform.windows => true,
    _ => false,
  };

  // Change editor identity only on a deliberate switch. The first save of a
  // draft assigns a real id but must keep its controller, selection and undo.
  void _activate(Memo? memo, {bool draft = false}) {
    _editorKey = GlobalKey<MemoEditorPageState>();
    _activeId = memo?.id;
    _draft = draft;
  }

  Future<void> _afterSave(VoidCallback action) async {
    if (_switching) return;
    final editor = _editorKey.currentState;
    if (editor != null) {
      _switching = true;
      try {
        if (!await editor.saveBeforeSwitch() || !mounted) return;
      } finally {
        _switching = false;
      }
    }
    action();
  }

  void _open(Memo memo) {
    if (!_desktop) return widget.onOpen(memo, _folder);
    final keyboard = HardwareKeyboard.instance;
    if (Theme.of(context).platform == TargetPlatform.macOS
        ? keyboard.isMetaPressed
        : keyboard.isControlPressed) {
      _startSelection(memo);
      return;
    }
    if (_activeId == memo.id) return;
    _afterSave(() {
      _search.unfocus();
      setState(() => _activate(memo));
    });
  }

  final _shell = GlobalKey<ScaffoldState>();
  String? _selection;
  bool _collapsed = false;
  String? get _folder =>
      _selection == '' || widget.folders.containsKey(_selection)
      ? _selection
      : null;
  String _filed(Memo m) {
    final folder = widget.placements[m.id]?.folderId;
    return widget.folders.containsKey(folder) ? folder! : '';
  }

  bool _pinned(Memo m) => widget.placements[m.id]?.pinned ?? false;
  void _select(String? id) => _afterSave(() {
    _shell.currentState?.closeDrawer();
    _search.unfocus();
    _query.clear();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _exitSelection();
      _selection = id;
      _activate(null);
    });
  });

  final _listFocus = FocusNode();
  final _search = FocusNode();
  final _scroll = ScrollController();
  final _query = TextEditingController();

  @override
  void dispose() {
    _listFocus.dispose();
    _search.dispose();
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  void _find() {
    if (_selecting) return;
    if (!_scroll.hasClients && _desktop) {
      _afterSave(() {
        setState(() => _activate(null));
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scroll.hasClients) _find();
        });
      });
      return;
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _search.requestFocus();
    _query.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _query.text.length,
    );
  }

  void _create() => _afterSave(() {
    if (_selecting) return;
    _query.clear();
    _search.unfocus();
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      if (_desktop) _activate(null, draft: true);
    });
    if (!_desktop) widget.onOpen(null, _folder);
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final desktop = _desktop;
    final split = desktop && width >= 560;
    final canDock = desktop && width >= 760;
    final wide = canDock && !_collapsed;
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final glass = mac && wide;
    final titleInset = mac && !wide ? 30.0 : 0.0;
    final editorInset = glass ? 16.0 : 0.0;
    if (!_initialized) {
      _initialized = true;
      if (desktop) _activeId = widget.initialId;
    }
    final bg = Theme.of(context).platform == TargetPlatform.windows
        ? colors.surface
        : colors.brightness == Brightness.dark
        ? const Color(0xff19191b)
        : Colors.white;
    final counts = <String, int>{'*': widget.memos.length};
    for (final memo in widget.memos) {
      counts.update(_filed(memo), (n) => n + 1, ifAbsent: () => 1);
    }
    final connected = widget.onRefresh != null;
    final syncProblem = connected && widget.syncProblem != null;
    final sidebar = MemoSidebar(
      syncProblem: syncProblem,
      onSettings: () {
        _shell.currentState?.closeDrawer();
        _afterSave(widget.onSettings);
      },
      glass: glass,
      onHide: () {
        if (wide) {
          setState(() => _collapsed = true);
        } else {
          _shell.currentState?.closeDrawer();
        }
      },
      folders: widget.folders,
      counts: counts,
      selected: _folder,
      select: _select,
      move: widget.move,
      edit: widget.editFolder,
      trashCount: widget.trashCount,
      onHistory: widget.onHistory == null
          ? null
          : () {
              _shell.currentState?.closeDrawer();
              _afterSave(widget.onHistory!);
            },
      onVault: widget.onVault == null
          ? null
          : () {
              _shell.currentState?.closeDrawer();
              _afterSave(widget.onVault!);
            },
      onTrash: () {
        _shell.currentState?.closeDrawer();
        _afterSave(widget.onTrash);
      },
    );
    final today = DateTime.now();
    final sections = <String, List<Memo>>{};
    final query = _query.text.trim().toLowerCase();
    var count = 0;
    final pinned = <Memo>[];
    for (final memo in widget.memos) {
      if (_folder != null && _filed(memo) != _folder) continue;
      // Keep the open note visible while edits remove its last search match.
      if (memo.id != _activeId &&
          query.isNotEmpty &&
          !memo.title.toLowerCase().contains(query) &&
          !memo.displayContent.toLowerCase().contains(query)) {
        continue;
      }
      if (_pinned(memo)) {
        pinned.add(memo);
        count++;
        continue;
      }
      final label = _section(
        DateTime.tryParse(memo.updatedAt)?.toLocal(),
        today,
      );
      (sections[label] ??= []).add(memo);
      count++;
    }
    final visible = pinned.followedBy(sections.values.expand((group) => group));
    Memo? active;
    if (desktop && !_draft) {
      active = widget.memos.where((m) => m.id == _activeId).firstOrNull;
      final editor = _editorKey.currentState;
      if (editor == null || editor.canReplace) {
        if (active == null || (_folder != null && _filed(active) != _folder)) {
          final next = split ? visible.firstOrNull : null;
          if (_activeId != next?.id) _activate(next);
          active = next;
        }
      }
    }
    final editing =
        desktop && (split || !_selecting) && (_draft || _activeId != null);

    final toolColor = colors.onSurfaceVariant;
    final choose = IconButton(
      tooltip: '选择备忘录',
      onPressed: count == 0 ? null : _startSelection,
      icon: Icon(
        CupertinoIcons.check_mark_circled,
        size: split ? 18 : 22,
        color: toolColor,
      ),
    );
    final all = count > 0 && visible.every((m) => _checked.containsKey(m.id));
    void selectAll() => setState(() {
      _checked.clear();
      _checked.addEntries(visible.map((m) => MapEntry(m.id, m)));
    });
    final selectionHeader = SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            TextButton(
              onPressed: _working
                  ? null
                  : all
                  ? () => setState(_checked.clear)
                  : selectAll,
              child: Text(all ? '全不选' : '全选'),
            ),
            Expanded(
              child: IgnorePointer(
                ignoring: mac && split,
                child: Text(
                  '已选 ${_checked.length} 项',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            TextButton(
              onPressed: _working ? null : () => setState(_exitSelection),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
    final compose = IconButton(
      tooltip: '新建备忘录',
      onPressed: _create,
      icon: Icon(
        CupertinoIcons.square_pencil,
        color: colors.primary,
        size: split ? 18 : 24,
      ),
    );
    final header = Padding(
      padding: split
          ? const EdgeInsets.fromLTRB(10, 4, 10, 8)
          : const EdgeInsets.fromLTRB(20, 8, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (!wide)
                IconButton(
                  tooltip: '显示边栏',
                  onPressed: () {
                    if (canDock) {
                      setState(() => _collapsed = false);
                    } else {
                      _shell.currentState?.openDrawer();
                    }
                  },
                  icon: Icon(
                    CupertinoIcons.sidebar_left,
                    size: split ? 18 : 22,
                    color: syncProblem ? colors.error : toolColor,
                  ),
                ),
              Expanded(
                child: IgnorePointer(
                  ignoring: mac && split,
                  child: Text(
                    _folder == ''
                        ? '未分类'
                        : memoFolderLabel(widget.folders[_folder] ?? '备忘录'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: split ? 15 : 27,
                      fontWeight: FontWeight.bold,
                      letterSpacing: split ? -.3 : -.8,
                    ),
                  ),
                ),
              ),
              if (!split) choose,
              if (desktop) compose,
            ],
          ),
          SizedBox(height: split ? 2 : 10),
          CupertinoSearchTextField(
            controller: _query,
            focusNode: _search,
            placeholder: '搜索',
            style: TextStyle(
              fontSize: split ? 13 : 16,
              color: colors.onSurface,
            ),
            itemSize: split ? 15 : 18,
            padding: EdgeInsets.symmetric(
              horizontal: 5,
              vertical: split ? 5 : 7,
            ),
            placeholderStyle: TextStyle(
              fontSize: split ? 13 : 16,
              color: toolColor,
            ),
            onChanged: (_) {
              setState(() {});
              if (split) _afterSave(() => setState(() => _activate(null)));
            },
          ),
        ],
      ),
    );
    final list = CustomScrollView(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (!split && !_selecting) SliverToBoxAdapter(child: header),
        if (_draft)
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.all(9),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: .14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                '新建备忘录',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        if (count == 0 && !_draft)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    query.isEmpty
                        ? CupertinoIcons.doc_text
                        : CupertinoIcons.search,
                    size: 42,
                    color: colors.onSurfaceVariant,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    query.isEmpty ? '暂无备忘录' : '没有匹配的备忘录',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 17,
                    ),
                  ),
                  if (query.isEmpty)
                    TextButton(onPressed: _create, child: const Text('写一条备忘录')),
                ],
              ),
            ),
          ),
        for (final entry in [
          if (pinned.isNotEmpty) MapEntry('已置顶', pinned),
          ...sections.entries,
        ]) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                split ? 9 : 20,
                20,
                split ? 5 : 8,
              ),
              child: Text(
                entry.key,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: split ? 12 : 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: split ? 8 : 20),
            sliver: SliverList.builder(
              itemCount: entry.value.length,
              itemBuilder: (context, index) {
                final memo = entry.value[index];
                final radius = split
                    ? BorderRadius.circular(10)
                    : BorderRadius.vertical(
                        top: index == 0
                            ? const Radius.circular(15)
                            : Radius.zero,
                        bottom: index == entry.value.length - 1
                            ? const Radius.circular(15)
                            : Radius.zero,
                      );
                final platform = Theme.of(context).platform;
                final swipe =
                    platform == TargetPlatform.iOS ||
                    platform == TargetPlatform.macOS;
                final row = _MemoRow(
                  memo: memo,
                  pinned: _pinned(memo),
                  folderName: _folder == null
                      ? widget.folders[_filed(memo)]
                      : null,
                  compact: split,
                  selected: !_selecting && memo.id == _activeId,
                  first: index == 0,
                  radius: radius,
                  showTime: entry.key == '今天' || entry.key == '昨天',
                  onTap: _selecting ? null : () => _open(memo),
                );
                Widget animateRow(Widget child) => _MemoTransition(
                  key: ValueKey((memo.id, _pinned(memo), _filed(memo))),
                  leaving: widget.departing.contains(memo.id),
                  child: child,
                );
                if (_selecting) {
                  final checked = _checked.containsKey(memo.id);
                  return animateRow(
                    Semantics(
                      checked: checked,
                      child: InkWell(
                        borderRadius: radius,
                        onTap: _working
                            ? null
                            : () => setState(() {
                                if (checked) {
                                  _checked.remove(memo.id);
                                } else {
                                  _checked[memo.id] = memo;
                                }
                              }),
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Icon(
                                checked
                                    ? CupertinoIcons.check_mark_circled_solid
                                    : CupertinoIcons.circle,
                                size: 21,
                                color: checked
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                            Expanded(child: row),
                          ],
                        ),
                      ),
                    ),
                  );
                }
                Future<void> remove() async {
                  if (await confirmDelete(context) && mounted) {
                    if (memo.id == _activeId &&
                        _editorKey.currentState != null) {
                      await _editorKey.currentState!.deleteConfirmed();
                    } else {
                      widget.onDelete(memo);
                    }
                  }
                }

                Future<void> menu(Offset position) async {
                  final action = await showMemoActions(
                    context,
                    position,
                    pinned: _pinned(memo),
                  );
                  if (!context.mounted) return;
                  switch (action) {
                    case MemoAction.delete:
                      await remove();
                    case MemoAction.copy:
                      await copyMemo(
                        context,
                        memo.content,
                        memo.images,
                        widget.copyImage,
                      );
                    case MemoAction.pin:
                      widget.pin(memo, !_pinned(memo));
                    case MemoAction.move:
                      final dest = await chooseFolder(
                        context,
                        widget.folders,
                        _filed(memo),
                      );
                      if (mounted && dest != null) widget.move(memo, dest);
                    case null:
                      return;
                  }
                }

                Widget child = GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onSecondaryTapUp: (d) => menu(d.globalPosition),
                  onLongPressStart: platform == TargetPlatform.iOS
                      ? (d) => menu(d.globalPosition)
                      : null,
                  child: row,
                );
                if (wide && platform != TargetPlatform.iOS) {
                  child = Draggable<Memo>(
                    data: memo,
                    allowedButtonsFilter: (buttons) => buttons == 1,
                    dragAnchorStrategy: pointerDragAnchorStrategy,
                    feedback: Transform.translate(
                      offset: const Offset(10, 8),
                      child: Material(
                        color: colors.surface,
                        shadowColor: Colors.black38,
                        elevation: 8,
                        borderRadius: BorderRadius.circular(12),
                        child: SizedBox(
                          width: 210,
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Icon(
                                  CupertinoIcons.doc_text,
                                  size: 17,
                                  color: colors.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    memo.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    childWhenDragging: Opacity(opacity: .38, child: row),
                    child: child,
                  );
                }
                return animateRow(
                  swipe
                      ? SwipeDelete(
                          radius: radius,
                          onDelete: remove,
                          child: child,
                        )
                      : child,
                );
              },
            ),
          ),
        ],
        const SliverToBoxAdapter(child: SizedBox(height: 22)),
      ],
    );
    final panel = Column(
      children: [
        if (split)
          MacWindowDragArea(
            child: Padding(
              padding: EdgeInsets.only(top: glass ? 12 : 0),
              child: _selecting ? selectionHeader : header,
            ),
          )
        else if (_selecting)
          selectionHeader,
        Expanded(
          child: SafeArea(
            bottom: false,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 840),
                child: connected
                    ? RefreshIndicator(
                        onRefresh: widget.onRefresh!,
                        child: list,
                      )
                    : list,
              ),
            ),
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: _selecting
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      TextButton(
                        onPressed: _working || _checked.isEmpty
                            ? null
                            : () => _applySelection(move: true),
                        child: const Text('移动到…'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.error,
                        ),
                        onPressed: _working || _checked.isEmpty
                            ? null
                            : () => _applySelection(move: false),
                        child: const Text('删除'),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      if (split) choose,
                      if (!wide && !split)
                        TextButton.icon(
                          onPressed: () => _afterSave(widget.onTrash),
                          icon: const Icon(CupertinoIcons.trash, size: 19),
                          label: Text(
                            widget.trashCount == 0
                                ? '最近删除'
                                : '最近删除 ${widget.trashCount}',
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$count 条备忘录',
                                style: const TextStyle(fontSize: 13),
                              ),
                              if (connected &&
                                  (widget.pending > 0 ||
                                      widget.syncProblem != null))
                                Text(
                                  widget.syncProblem == null
                                      ? '待同步 ${widget.pending} 项'
                                      : '同步暂停，查看设置',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: colors.onSurfaceVariant,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (!wide &&
                          widget.onVault != null &&
                          (split || width >= 350))
                        IconButton(
                          tooltip: '密码库',
                          onPressed: () => _afterSave(widget.onVault!),
                          icon: Icon(
                            CupertinoIcons.lock_shield,
                            size: 21,
                            color: colors.primary,
                          ),
                        ),
                      if (!desktop) compose,
                    ],
                  ),
          ),
        ),
      ],
    );

    // The phone always pushes its editor, even in landscape. Keep desktop
    // splitters and window drag handlers out of the touch gesture path.
    Widget desktopBody() {
      final content = editing
          ? ExcludeFocus(
              excluding: _selecting,
              child: IgnorePointer(
                ignoring: _selecting,
                child: _MemoTransition(
                  key: ObjectKey(_editorKey),
                  child: Padding(
                    padding: EdgeInsets.only(top: editorInset),
                    child: widget.editor(
                      active,
                      _folder,
                      key: _editorKey,
                      onSaved: (saved) => setState(() {
                        _draft = false;
                        _activeId = saved.id;
                      }),
                      onClose: () => setState(() => _activate(null)),
                    ),
                  ),
                ),
              ),
            )
          : !split
          ? panel
          : Center(
              child: Text(
                query.isEmpty ? '未选择备忘录' : '未选择搜索结果',
                style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
              ),
            );
      return MacWindowDragArea(
        height: titleInset,
        child: Padding(
          padding: EdgeInsets.only(top: titleInset),
          child: MemoColumns(
            initial: widget.initialWidths,
            onSave: widget.saveWidths,
            sidebar: wide
                ? AbsorbPointer(absorbing: _working, child: sidebar)
                : null,
            list: split ? ColoredBox(color: bg, child: panel) : null,
            content: ColoredBox(
              color: bg,
              child: MacWindowDragArea(
                height: split ? editorInset + memoToolbarHeight : 0,
                child: content,
              ),
            ),
          ),
        ),
      );
    }

    return CallbackShortcuts(
      bindings: {
        if (_selecting && !_working) ...{
          const SingleActivator(LogicalKeyboardKey.keyA, meta: true): selectAll,
          const SingleActivator(LogicalKeyboardKey.keyA, control: true):
              selectAll,
        },
        if (widget.onRefresh != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyR, meta: true):
              widget.onRefresh!,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true):
              widget.onRefresh!,
        },
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): _create,
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): _create,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): _find,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): _find,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selecting) {
            if (!_working) setState(_exitSelection);
            return;
          }
          _search.unfocus();
          setState(_query.clear);
        },
      },
      child: Focus(
        focusNode: _listFocus,
        autofocus: true,
        child: Scaffold(
          key: _shell,
          drawerEnableOpenDragGesture: false,
          drawer: canDock ? null : Drawer(width: 260, child: sidebar),
          backgroundColor: glass ? Colors.transparent : bg,
          body: desktop ? desktopBody() : panel,
        ),
      ),
    );
  }
}

class _MemoTransition extends StatelessWidget {
  const _MemoTransition({super.key, required this.child, this.leaving = false});
  final bool leaving;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: leaving ? 0 : 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (context, value, child) {
        if (leaving) {
          return IgnorePointer(
            child: ClipRect(
              child: Align(
                heightFactor: value,
                alignment: Alignment.topCenter,
                child: Opacity(opacity: value, child: child),
              ),
            ),
          );
        }
        return Opacity(
          opacity: .45 + value * .55,
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 5),
            child: child,
          ),
        );
      },
    );
  }
}

class _MemoRow extends StatelessWidget {
  const _MemoRow({
    required this.memo,
    required this.compact,
    required this.selected,
    required this.pinned,
    required this.folderName,
    required this.first,
    required this.radius,
    required this.showTime,
    required this.onTap,
  });
  final Memo memo;
  final bool compact;
  final bool selected;
  final bool pinned;
  final String? folderName;
  final bool first;
  final BorderRadius radius;
  final bool showTime;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final date = DateTime.tryParse(memo.updatedAt)?.toLocal();
    final time = date == null
        ? ''
        : showTime
        ? memoTime(date)
        : '${date.month}月${date.day}日';
    final preview = memoPreview(memo.displayContent);
    final inset = compact ? 8.0 : 12.0;
    return Material(
      color: selected
          ? (colors.brightness == Brightness.dark
                ? const Color(0xff484029)
                : const Color(0xfffff2c9))
          : colors.brightness == Brightness.dark
          ? const Color(0xff19191b)
          : Colors.white,
      clipBehavior: Clip.antiAlias,
      borderRadius: radius,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.only(left: compact ? 12 : 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!first && !selected) const Divider(),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  inset,
                  compact ? 12 : 16,
                  inset,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (pinned)
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Icon(
                              CupertinoIcons.pin_fill,
                              size: compact ? 13 : 15,
                              color: colors.primary,
                            ),
                          ),
                        if (memo.conflict)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Text(
                              '冲突副本',
                              style: TextStyle(
                                fontSize: 13,
                                color: colors.primary,
                              ),
                            ),
                          ),
                        Expanded(
                          child: Text(
                            memo.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 14 : 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: compact ? 2 : 4),
                    Row(
                      children: [
                        if (time.isNotEmpty) ...[
                          Text(
                            time,
                            style: TextStyle(
                              fontSize: compact ? 11 : 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(width: 7),
                        ],
                        Expanded(
                          child: Text(
                            preview.isEmpty ? '无附加文本' : preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: compact ? 12 : 14,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (folderName != null)
                      Padding(
                        padding: EdgeInsets.only(top: compact ? 3 : 4),
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.folder,
                              size: compact ? 11 : 13,
                              color: colors.onSurfaceVariant,
                            ),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                memoFolderLabel(folderName!),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: compact ? 11 : 12,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
