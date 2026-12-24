import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../domain/memo.dart';
import 'memo_actions.dart';
import 'memo_columns.dart';

typedef EditFolder = Future<void> Function(String? id, String? name);
typedef FileMemo = void Function(Memo memo, String folderId);

// Older clients can create a folder named just like the vault. Its contents
// are still ordinary, syncable notes. Keep the actual folder name unchanged.
String memoFolderLabel(String name) =>
    name.trim() == '密码库' ? '普通文件夹 · 密码库' : name;

Future<String?> chooseFolder(
  BuildContext context,
  Map<String, String> folders,
  String? current,
) => showDialog<String>(
  context: context,
  builder: (context) => SimpleDialog(
    title: const Text(
      '移动到文件夹',
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
    ),
    backgroundColor: Theme.of(context).colorScheme.surface,
    surfaceTintColor: Colors.transparent,
    children: [
      for (final entry in {'': '未分类', ...folders}.entries)
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, entry.key),
          child: Row(
            children: [
              const Icon(CupertinoIcons.folder, size: 19),
              const SizedBox(width: 10),
              Expanded(child: Text(memoFolderLabel(entry.value))),
              if (entry.key == current)
                const Icon(CupertinoIcons.check_mark, size: 17),
            ],
          ),
        ),
    ],
  ),
);

class MemoSidebar extends StatelessWidget {
  const MemoSidebar({
    super.key,
    required this.folders,
    required this.counts,
    required this.selected,
    required this.select,
    required this.edit,
    required this.move,
    this.glass = false,
    required this.onHide,
    required this.trashCount,
    required this.onTrash,
    required this.onSettings,
    required this.syncProblem,
    this.onHistory,
    required this.onVault,
  });
  final Map<String, String> folders;
  final Map<String, int> counts;
  final String? selected;
  final ValueChanged<String?> select;
  final EditFolder edit;
  final FileMemo move;
  final bool glass;
  final VoidCallback onHide;
  final int trashCount;
  final VoidCallback onTrash;
  final VoidCallback onSettings;
  final bool syncProblem;
  final VoidCallback? onHistory;
  final VoidCallback? onVault;

  Future<void> _edit(BuildContext context, [String? id]) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(
        initial: folders[id],
        taken: {
          for (final f in folders.entries)
            if (f.key != id) f.value.toLowerCase(),
        },
      ),
    );
    if (value != null && context.mounted) await edit(id, value);
  }

  Future<void> _manage(BuildContext context, String id, Offset point) async {
    final result = await showFolderActions(context, point);
    if (!context.mounted) return;
    if (result == FolderAction.rename) return _edit(context, id);
    if (result == FolderAction.remove) {
      final yes = await showCupertinoDialog<bool>(
        context: context,
        builder: (ctx) => CupertinoAlertDialog(
          title: const Text('移除文件夹？'),
          content: const Text('其中的备忘录会保留在“未分类”中。'),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('移除'),
            ),
          ],
        ),
      );
      if (yes == true && context.mounted) await edit(id, null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final desktop =
        Theme.of(context).platform == TargetPlatform.macOS ||
        Theme.of(context).platform == TargetPlatform.windows;
    Widget row(
      String? id,
      String name,
      IconData icon, {
      VoidCallback? action,
      Color? iconColor,
    }) {
      final active = action == null && id == selected;
      final personal = id != null && id.isNotEmpty;
      final labelColor = active
          ? (dark ? Colors.white : const Color(0xff3b2b03))
          : colors.onSurface;
      return DragTarget<Memo>(
        onWillAcceptWithDetails: (_) => id != null && action == null,
        onAcceptWithDetails: (d) => move(d.data, id!),
        builder: (ctx, candidates, _) {
          final hovering = candidates.isNotEmpty;
          return _FolderHover(
            key: ValueKey(id ?? name),
            builder: (over) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Material(
                color: hovering
                    ? const Color(0xffffcb46)
                    : active
                    ? (dark ? const Color(0xff50452b) : const Color(0xffffe6a0))
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(9),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: action ?? () => select(id),
                  onSecondaryTapUp: personal
                      ? (event) => _manage(context, id, event.globalPosition)
                      : null,
                  child: Container(
                    constraints: BoxConstraints(minHeight: desktop ? 34 : 44),
                    padding: const EdgeInsets.only(left: 11, right: 8),
                    child: Row(
                      children: [
                        Icon(
                          icon,
                          size: desktop ? 16 : 18,
                          color: hovering
                              ? Colors.black
                              : active
                              ? labelColor
                              : iconColor ?? colors.onSurfaceVariant,
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Text(
                            name,
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: desktop ? 13 : 15,
                              fontWeight: active
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: hovering ? Colors.black : labelColor,
                            ),
                          ),
                        ),
                        if (personal && (!desktop || over))
                          Builder(
                            builder: (anchor) => IconButton(
                              icon: const Icon(
                                CupertinoIcons.ellipsis,
                                size: 16,
                              ),
                              tooltip: '管理$name',
                              padding: EdgeInsets.zero,
                              visualDensity: VisualDensity.compact,
                              constraints: const BoxConstraints.tightFor(
                                width: 28,
                                height: 34,
                              ),
                              onPressed: () {
                                final box =
                                    anchor.findRenderObject()! as RenderBox;
                                _manage(
                                  context,
                                  id,
                                  box.localToGlobal(Offset(0, box.size.height)),
                                );
                              },
                            ),
                          ),
                        const SizedBox(width: 9),
                        if (action == null)
                          Text(
                            '${counts[id ?? '*'] ?? 0}',
                            style: TextStyle(
                              fontSize: 12,
                              color: hovering
                                  ? Colors.black
                                  : labelColor.withValues(alpha: .66),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    }

    final platform = Theme.of(context).platform;
    final mac = platform == TargetPlatform.macOS;
    final tint = dark ? const Color(0xff242426) : const Color(0xfff2f2f4);
    return Material(
      color: platform == TargetPlatform.windows
          ? colors.surface
          : tint.withValues(alpha: glass ? .48 : 1),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MacWindowDragArea(
              child: Padding(
                // Keep controls below the standard macOS window buttons.
                padding: EdgeInsets.fromLTRB(9, mac ? 24 : 0, 9, 0),
                child: SizedBox(
                  height: memoToolbarHeight,
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: '隐藏边栏',
                        onPressed: onHide,
                        icon: Icon(
                          CupertinoIcons.sidebar_left,
                          size: desktop ? 18 : 22,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      Expanded(
                        child: IgnorePointer(
                          child: Text(
                            '文件夹',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: desktop ? 14 : 17,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '新建文件夹',
                        onPressed: () => _edit(context),
                        icon: Icon(
                          CupertinoIcons.folder_badge_plus,
                          size: desktop ? 19 : 22,
                          color: colors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(11, 4, 11, 12),
                children: [
                  row(null, '全部备忘录', CupertinoIcons.tray_full),
                  row('', '未分类', CupertinoIcons.folder),
                  for (final f in folders.entries)
                    row(f.key, memoFolderLabel(f.value), CupertinoIcons.folder),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 10, horizontal: 9),
                    child: Divider(),
                  ),
                  if (onHistory != null)
                    row(null, '剪贴板历史', CupertinoIcons.clock, action: onHistory),
                  if (onVault != null)
                    row(
                      null,
                      '密码库',
                      CupertinoIcons.lock_shield,
                      action: onVault,
                    ),
                  row(
                    null,
                    trashCount == 0 ? '最近删除' : '最近删除 $trashCount',
                    CupertinoIcons.trash,
                    action: onTrash,
                  ),
                ],
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Divider(),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(11, 6, 11, 8),
              child: Tooltip(
                message: '账户与同步',
                excludeFromSemantics: true,
                child: row(
                  null,
                  '账户与同步',
                  syncProblem
                      ? CupertinoIcons.exclamationmark_circle
                      : CupertinoIcons.person_crop_circle,
                  action: onSettings,
                  iconColor: syncProblem ? colors.error : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderHover extends StatefulWidget {
  const _FolderHover({super.key, required this.builder});
  final Widget Function(bool) builder;

  @override
  State<_FolderHover> createState() => _FolderHoverState();
}

class _FolderHoverState extends State<_FolderHover> {
  bool _over = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: widget.builder(_over),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial, required this.taken});
  final String? initial;
  final Set<String> taken;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late String value = widget.initial ?? '';
  @override
  Widget build(BuildContext context) {
    final name = value.trim();
    final taken =
        widget.taken.contains(name.toLowerCase()) ||
        {'全部备忘录', '未分类', '最近删除'}.contains(name);
    final valid = name.isNotEmpty && !taken && name.runes.length <= 60;
    void submit() {
      if (valid) Navigator.pop(context, name);
    }

    return AlertDialog(
      backgroundColor: Theme.of(context).colorScheme.surface,
      surfaceTintColor: Colors.transparent,
      title: Text(
        widget.initial == null ? '新建文件夹' : '重命名文件夹',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: SizedBox(
        width: 280,
        child: TextFormField(
          initialValue: value,
          autofocus: true,
          onChanged: (s) => setState(() => value = s),
          onFieldSubmitted: (_) => submit(),
          decoration: InputDecoration(
            hintText: '文件夹名称',
            filled: true,
            fillColor: Theme.of(context).scaffoldBackgroundColor,
            border: OutlineInputBorder(
              borderSide: BorderSide.none,
              borderRadius: BorderRadius.circular(9),
            ),
            errorText: taken
                ? '已存在同名文件夹'
                : name.runes.length > 60
                ? '名称过长'
                : null,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: valid ? submit : null,
          child: Text(widget.initial == null ? '创建' : '保存'),
        ),
      ],
    );
  }
}
