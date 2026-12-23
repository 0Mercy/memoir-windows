import 'dart:async';
import 'dart:ui' show AppExitResponse, BoxHeightStyle, BoxWidthStyle;
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../domain/memo.dart';
import '../domain/memo_image.dart';
import 'inline_image.dart';
import 'memo_actions.dart';
import 'memo_columns.dart';
import 'memo_sidebar.dart';
import 'memo_home_page.dart' show memoTime;

class MemoEditorPage extends StatefulWidget {
  const MemoEditorPage({
    super.key,
    required this.memo,
    required this.save,
    required this.importImage,
    required this.copyImage,
    required this.delete,
    this.initialOffset,
    this.initialScroll = 0,
    required this.remember,
    this.updates,
    this.onSaved,
    this.onClose,
    this.onRefresh,
    this.getFolders,
    this.getPlacement,
    this.organize,
  });
  final int? initialOffset;
  final double initialScroll;
  final void Function(String id, int offset, double scroll) remember;
  final VoidCallback? onClose;
  final ValueChanged<Memo>? onSaved;
  final Memo? memo;
  final Map<String, String> Function()? getFolders;
  final Placement? Function(String id)? getPlacement;
  final Future<void> Function(String id, String? folder, bool? pinned)?
  organize;
  final Stream<List<Memo>>? updates;
  final Future<void> Function()? onRefresh;
  final Future<Memo> Function(
    Memo? previous,
    String content,
    Map<String, MemoImage> images,
  )
  save;
  final Future<MemoImage?> Function(bool paste) importImage;
  final Future<void> Function(Uint8List bytes) copyImage;
  final Future<void> Function(Memo previous) delete;

  @override
  State<MemoEditorPage> createState() => MemoEditorPageState();
}

class MemoEditorPageState extends State<MemoEditorPage> {
  late final _controller = _NoteController(
    widget.memo,
    _preview,
    (bytes) => _copyImage(bytes),
  );
  late Memo? _current = widget.memo;
  late final _created = DateTime.now();
  final _scroll = ScrollController();
  Timer? _positionTimer;
  Timer? _timer;

  void _remember() {
    _positionTimer?.cancel();
    final note = _current;
    if (!mounted || note == null || _changed || _wasComposing) return;
    widget.remember(
      note.id,
      _controller.selection.extentOffset.clamp(0, _controller.text.length),
      _scroll.hasClients
          ? _scroll.offset.clamp(0.0, _scroll.position.maxScrollExtent)
          : 0,
    );
  }

  void _queuePosition() {
    _positionTimer?.cancel();
    _positionTimer = Timer(const Duration(milliseconds: 180), _remember);
  }

  StreamSubscription<List<Memo>>? _updates;

  bool get canReplace =>
      !_busy && !_changed && _writing == null && !_wasComposing;
  Future<bool> saveBeforeSwitch() async {
    if (_busy || _wasComposing) return false;
    return await _flush() && canReplace;
  }

  @override
  void didUpdateWidget(MemoEditorPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.memo;
    if (widget.onClose != null &&
        next != null &&
        next != oldWidget.memo &&
        next.id == _current?.id &&
        canReplace &&
        _needsRefresh(next)) {
      _apply(next);
    }
  }

  void _receive(List<Memo> memos) {
    final current = _current;
    if (!mounted ||
        current == null ||
        _busy ||
        _changed ||
        _writing != null ||
        _wasComposing ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final newer = memos.where((m) => m.id == current.id).firstOrNull;
    if (newer == null) {
      unawaited(_finish());
      return;
    }
    if (!_needsRefresh(newer)) return;
    _apply(newer);
  }

  bool _needsRefresh(Memo next) =>
      !_current!.sameText(next) ||
      next.images.entries.any(
        (e) =>
            e.value.available && _controller.images[e.key]?.available != true,
      );

  void _apply(Memo newer) {
    final offset = _controller.selection.extentOffset.clamp(
      0,
      newer.content.length,
    );
    setState(() {
      _current = newer;
      _controller.images
        ..clear()
        ..addAll(newer.images);
      _controller.refreshImages();
      _controller.value = TextEditingValue(
        text: newer.content,
        selection: TextSelection.collapsed(offset: offset),
      );
    });
  }

  Future<void> _refresh() async {
    if (_busy || _wasComposing) return;
    if (await _flush() && mounted) await widget.onRefresh?.call();
  }

  Future<bool>? _writing;
  bool _busy = false;
  bool _failed = false;
  bool _wasComposing = false;
  late final AppLifecycleListener _lifecycle;
  bool get _changed => _current == null
      ? _controller.text.trim().isNotEmpty
      : _current!.content != _controller.text;

  @override
  void initState() {
    super.initState();
    final offset = widget.initialOffset;
    if (offset != null) {
      var caret = offset.clamp(0, _controller.text.length);
      if (caret > 0 &&
          caret < _controller.text.length &&
          (_controller.text.codeUnitAt(caret) & 0xfc00) == 0xdc00) {
        caret--;
      }
      _controller.selection = TextSelection.collapsed(offset: caret);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      if (widget.initialScroll > 0) {
        _scroll.jumpTo(
          widget.initialScroll.clamp(0.0, _scroll.position.maxScrollExtent),
        );
      }
      _remember();
    });
    _scroll.addListener(_queuePosition);
    _controller.addListener(_compositionChanged);
    _updates = widget.updates?.listen(_receive);
    _lifecycle = AppLifecycleListener(
      onInactive: () {
        _remember();
        unawaited(_autosave());
      },
      onExitRequested: () async =>
          await _flush() ? AppExitResponse.exit : AppExitResponse.cancel,
    );
  }

  @override
  void dispose() {
    unawaited(_updates?.cancel());
    _timer?.cancel();
    _positionTimer?.cancel();
    _scroll.dispose();
    _lifecycle.dispose();
    _controller.dispose();
    super.dispose();
  }

  // An input method can finish composing without changing the text. In that
  // case onChanged does not fire again after an autosave was deferred.
  void _compositionChanged() {
    final range = _controller.value.composing;
    final composing = range.isValid && !range.isCollapsed;
    if (_wasComposing && !composing && !_busy && _changed) {
      _scheduleSave();
    }
    _wasComposing = composing;
    if (!composing && !_changed) _queuePosition();
  }

  void _edit(String value) {
    // Only standalone editors need to refresh PopScope as the text changes.
    if (_failed || widget.onClose == null) setState(() => _failed = false);
    _scheduleSave();
  }

  void _scheduleSave() {
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 750), _autosave);
  }

  Future<void> _autosave() async {
    if (_busy || !mounted) return;
    final composition = _controller.value.composing;
    if (composition.isValid && !composition.isCollapsed) return;
    await _flush();
  }

  Future<bool> _flush() async {
    _timer?.cancel();
    while (mounted && (_writing != null || _changed)) {
      final write = _writing ??= _writeOnce().whenComplete(
        () => _writing = null,
      );
      if (!await write) return false;
    }
    _remember();
    return true;
  }

  Future<bool> _writeOnce() async {
    try {
      final old = _current;
      final saved = await widget.save(
        old,
        _controller.text,
        Map.of(_controller.images),
      );
      if (mounted) {
        setState(() {
          _current = saved;
          _failed = false;
        });
        widget.onSaved?.call(saved);
        if (saved.conflict && saved.id != old?.id) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('原文已在其他设备更新，本次编辑另存为副本')));
        }
      }
      return true;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
      return false;
    }
  }

  Future<void> deleteConfirmed() => _finish(deleting: true);
  Future<void> _finish({bool deleting = false}) async {
    if (_busy) return;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      if (!await _flush()) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      if (deleting && _current != null) await widget.delete(_current!);
      if (!mounted) return;
      if (widget.onClose != null) {
        widget.onClose!();
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error is StateError ? '内容已更新，请重新打开再删除' : '删除失败，请重试'),
        ),
      );
    }
  }

  bool _importing = false;
  Future<void> _insert(bool paste, {VoidCallback? fallback}) async {
    if (_busy || _wasComposing || _importing) return;
    final before = _controller.value;
    final noteId = _current?.id;
    _importing = true;
    try {
      final image = await widget.importImage(paste);
      if (!mounted ||
          _busy ||
          _wasComposing ||
          before.text != _controller.text ||
          (noteId != null && noteId != _current?.id)) {
        return;
      }
      if (image == null) {
        if (!paste) return;
        if (fallback != null) {
          fallback();
          return;
        }
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('剪贴板里没有图片')));
        return;
      }
      final range = before.selection.isValid
          ? before.selection
          : TextSelection.collapsed(offset: before.text.length);
      final marker = _controller.attach(image);
      final leading = range.start > 0 && before.text[range.start - 1] != '\n'
          ? '\n'
          : '';
      final trailing =
          range.end < before.text.length && before.text[range.end] == '\n'
          ? ''
          : '\n';
      final insert = '$leading$marker$trailing';
      _replace(
        range.start,
        range.end,
        insert,
        range.start + leading.length + 2,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无法读取图片，请尝试较小的图片或其他格式')));
      }
    } finally {
      _importing = false;
    }
  }

  void _replace(int start, int end, String value, int caret) {
    _controller.value = TextEditingValue(
      text: _controller.text.replaceRange(start, end, value),
      selection: TextSelection.collapsed(offset: caret),
    );
    _edit(_controller.text);
    unawaited(_autosave());
  }

  Future<void> _copyImage(Uint8List bytes) async {
    await _copy(() => widget.copyImage(bytes));
  }

  Future<void> _copy(Future<void> Function() write, {bool cut = false}) async {
    final before = _controller.value;
    try {
      await write();
      if (!mounted) return;
      if (cut && !_busy && before == _controller.value) {
        _replace(
          before.selection.start,
          before.selection.end,
          '',
          before.selection.start,
        );
      }
    } catch (_) {
      if (mounted) showCopyNotice(context, error: '复制失败，请重试');
      return;
    }
    if (mounted) showCopyNotice(context);
  }

  bool _copySelection(bool cut) {
    final range = _controller.selection;
    if (!range.isValid || range.isCollapsed || _controller.images.isEmpty) {
      return false;
    }
    final selected = range.textInside(_controller.text);
    final display = readableText(selected, _controller.images);
    if (display == selected) return false;
    final image = _controller.images[selected.trim()];
    if (cut && (_busy || _wasComposing)) return true;
    if (cut && image == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请单独剪切图片或文字，以免丢失图片。')));
      return true;
    }
    final copyImage = widget.copyImage;
    unawaited(
      _copy(() async {
        if (image != null) {
          await copyImage(await image.read());
        } else {
          await Clipboard.setData(ClipboardData(text: display));
        }
      }, cut: cut),
    );
    return true;
  }

  Future<void> _preview(int index, Uint8List bytes) async {
    final before = _controller.text;
    final remove = await viewNoteImage(context, bytes, () => _copyImage(bytes));
    if (!mounted || _busy || remove != true || before != _controller.text) {
      return;
    }
    final end = index + 1;
    _replace(
      index,
      end < before.length && before[end] == '\n' ? end + 1 : end,
      '',
      index,
    );
  }

  Future<void> _menu(BuildContext anchor) async {
    final box = anchor.findRenderObject()! as RenderBox;
    final placement = _current == null
        ? null
        : widget.getPlacement?.call(_current!.id);
    final action = await showMemoActions(
      context,
      box.localToGlobal(Offset(box.size.width, box.size.height + 3)),
      canDelete: _current != null || _changed,
      pinned: widget.organize != null && (_current != null || _changed)
          ? placement?.pinned ?? false
          : null,
    );
    if (!mounted) return;
    if (action == MemoAction.copy) {
      await copyMemo(
        context,
        _controller.text,
        _controller.images,
        widget.copyImage,
      );
    } else if (action == MemoAction.pin || action == MemoAction.move) {
      if (!await _flush() || !mounted || _current == null) return;
      if (action == MemoAction.pin) {
        await widget.organize!(
          _current!.id,
          null,
          !(placement?.pinned ?? false),
        );
      } else {
        final dest = await chooseFolder(
          context,
          widget.getFolders!(),
          placement?.folderId ?? '',
        );
        if (mounted && dest != null) {
          await widget.organize!(_current!.id, dest, null);
        }
      }
    } else if (action == MemoAction.delete &&
        await confirmDelete(context) &&
        mounted) {
      await _finish(deleting: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final date =
        DateTime.tryParse(_current?.updatedAt ?? '')?.toLocal() ?? _created;
    final colors = Theme.of(context).colorScheme;
    final accent = colors.primary;
    final size = MediaQuery.sizeOf(context);
    final embedded = widget.onClose != null;
    final split = embedded && size.width >= 560;
    final pinned =
        _current != null &&
        (widget.getPlacement?.call(_current!.id)?.pinned ?? false);
    final compact =
        size.width < 290 || MediaQuery.textScalerOf(context).scale(17) > 27;
    final showDate =
        !_failed &&
        size.height -
                MediaQuery.viewInsetsOf(context).bottom -
                MediaQuery.paddingOf(context).vertical >
            200;
    return CallbackShortcuts(
      bindings: {
        if (widget.onRefresh != null) ...{
          const SingleActivator(LogicalKeyboardKey.keyR, meta: true): _refresh,
          const SingleActivator(LogicalKeyboardKey.keyR, control: true):
              _refresh,
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _flush,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _flush,
        if (!split)
          const SingleActivator(LogicalKeyboardKey.escape): () => _finish(),
      },
      child: Focus(
        autofocus: !embedded,
        child: PopScope<bool>(
          canPop: embedded || !_busy && !_changed && _writing == null,
          onPopInvokedWithResult: (didPop, result) {
            if (!embedded && !didPop) _finish();
          },
          child: Scaffold(
            backgroundColor: colors.surface,
            appBar: AppBar(
              backgroundColor: colors.surface,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              automaticallyImplyLeading: false,
              toolbarHeight: split ? memoToolbarHeight : null,
              flexibleSpace: Theme.of(context).platform == TargetPlatform.macOS
                  ? const MacWindowDragArea()
                  : null,
              leadingWidth: compact ? 52 : 110,
              leading: split
                  ? null
                  : TextButton(
                      onPressed: _busy ? null : () => _finish(),
                      style: TextButton.styleFrom(
                        foregroundColor: accent,
                        padding: EdgeInsets.zero,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            CupertinoIcons.chevron_back,
                            size: 22,
                            semanticLabel: compact ? '返回备忘录' : null,
                          ),
                          if (!compact)
                            const Text('备忘录', style: TextStyle(fontSize: 17)),
                        ],
                      ),
                    ),
              actions: [
                PopupMenuButton<bool>(
                  tooltip: '添加图片',
                  position: PopupMenuPosition.under,
                  clipBehavior: Clip.antiAlias,
                  constraints: const BoxConstraints(
                    minWidth: 164,
                    maxWidth: 240,
                  ),
                  enabled: !_busy,
                  icon: Icon(
                    CupertinoIcons.photo,
                    size: split ? 19 : 23,
                    color: colors.onSurfaceVariant,
                  ),
                  onSelected: (paste) => _insert(paste),
                  itemBuilder: (_) => [
                    for (final paste in [false, true])
                      PopupMenuItem(
                        value: paste,
                        height: split ? 38 : 46,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                paste ? '粘贴图片' : '选择图片',
                                style: TextStyle(
                                  fontSize: split ? 14 : 16,
                                  color: colors.onSurface,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(
                              paste
                                  ? CupertinoIcons.doc_on_clipboard
                                  : CupertinoIcons.photo,
                              size: 18,
                              color: colors.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                if (split && _current != null) ...[
                  IconButton(
                    tooltip: pinned ? '取消置顶' : '置顶',
                    onPressed: _busy
                        ? null
                        : () async {
                            if (!await saveBeforeSwitch() || !mounted) return;
                            final id = _current!.id;
                            await widget.organize?.call(
                              id,
                              null,
                              !(widget.getPlacement?.call(id)?.pinned ?? false),
                            );
                          },
                    icon: Icon(
                      pinned ? CupertinoIcons.pin_fill : CupertinoIcons.pin,
                      size: 18,
                      color: pinned ? accent : colors.onSurfaceVariant,
                    ),
                  ),
                  IconButton(
                    tooltip: '删除备忘录',
                    onPressed: _busy
                        ? null
                        : () async {
                            if (await confirmDelete(context) && mounted) {
                              await _finish(deleting: true);
                            }
                          },
                    icon: Icon(
                      CupertinoIcons.trash,
                      size: 18,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
                Builder(
                  builder: (anchor) => IconButton(
                    tooltip: '更多操作',
                    onPressed: _busy ? null : () => _menu(anchor),
                    icon: Icon(
                      CupertinoIcons.ellipsis_circle,
                      color: colors.onSurfaceVariant,
                      size: split ? 18 : 23,
                    ),
                  ),
                ),
                if (split)
                  const SizedBox(width: 10)
                else
                  TextButton(
                    onPressed: _busy ? null : () => _finish(),
                    child: Text(
                      '完成',
                      style: TextStyle(
                        color: accent,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
            body: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: _EditorDragArea(
                    padding: EdgeInsets.symmetric(horizontal: split ? 30 : 22),
                    child: Column(
                      children: [
                        if (showDate)
                          Text(
                            '${date.year}年${date.month}月${date.day}日  ${memoTime(date)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        if (_failed)
                          TextButton(
                            onPressed: _busy ? null : _flush,
                            child: Text(
                              '未能保存，轻点重试',
                              style: TextStyle(color: colors.error),
                            ),
                          ),
                        if (showDate) const SizedBox(height: 14),
                        Expanded(
                          child: Actions(
                            actions: {
                              CopySelectionTextIntent: _ImageCopy(
                                _copySelection,
                              ),
                              PasteTextIntent: _ImagePaste(
                                (fallback) => _insert(true, fallback: fallback),
                              ),
                            },
                            child: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _controller,
                              builder: (context, value, child) {
                                final selection = value.selection;
                                final onlyImage =
                                    _controller.images.isNotEmpty &&
                                    selection.isValid &&
                                    !selection.isCollapsed &&
                                    _controller.images.containsKey(
                                      selection.textInside(value.text).trim(),
                                    );
                                return DefaultSelectionStyle.merge(
                                  selectionColor: onlyImage
                                      ? Colors.transparent
                                      : null,
                                  child: child!,
                                );
                              },
                              child: TextField(
                                contextMenuBuilder: (context, state) =>
                                    AdaptiveTextSelectionToolbar.buttonItems(
                                      anchors: state.contextMenuAnchors,
                                      buttonItems: [
                                        for (final item
                                            in state.contextMenuButtonItems)
                                          if (item.type ==
                                                  ContextMenuButtonType.copy ||
                                              item.type ==
                                                  ContextMenuButtonType.cut)
                                            ContextMenuButtonItem(
                                              type: item.type,
                                              label: item.label,
                                              onPressed: () {
                                                if (_copySelection(
                                                  item.type ==
                                                      ContextMenuButtonType.cut,
                                                )) {
                                                  state.hideToolbar();
                                                } else {
                                                  item.onPressed?.call();
                                                }
                                              },
                                            )
                                          else
                                            item,
                                        if (!state.widget.readOnly)
                                          ContextMenuButtonItem(
                                            label:
                                                Localizations.localeOf(
                                                      context,
                                                    ).languageCode ==
                                                    'zh'
                                                ? '粘贴图片'
                                                : 'Paste Image',
                                            onPressed: () {
                                              state.hideToolbar();
                                              _insert(true);
                                            },
                                          ),
                                      ],
                                    ),
                                scrollController: _scroll,
                                controller: _controller,
                                readOnly: _busy,
                                autofocus:
                                    widget.memo == null ||
                                    (split &&
                                        widget.initialOffset != null &&
                                        widget.initialOffset! > 0),
                                onChanged: _edit,
                                cursorColor: accent,
                                textAlignVertical: TextAlignVertical.top,
                                // Let the larger title define its own line metrics.
                                strutStyle: StrutStyle.disabled,
                                selectionHeightStyle: BoxHeightStyle.max,
                                selectionWidthStyle: BoxWidthStyle.tight,
                                maxLines: null,
                                expands: true,
                                style: const TextStyle(
                                  fontSize: 16,
                                  height: 1.55,
                                ),
                                decoration: const InputDecoration(
                                  isCollapsed: true,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  border: InputBorder.none,
                                  hintText: '开始书写…',
                                  filled: false,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// Flutter normally projects points below the text back onto the last row.
// Treat the whitespace below that row as the end of the document instead.
class _EditorDragArea extends StatefulWidget {
  const _EditorDragArea({required this.padding, required this.child});
  final EdgeInsets padding;
  final Widget child;
  @override
  State<_EditorDragArea> createState() => _EditorDragAreaState();
}

class _EditorDragAreaState extends State<_EditorDragArea> {
  EditableTextState? _editor;
  int? _pointer;
  int _anchor = 0;
  double _textBottom = 0;
  bool _extended = false;
  bool _margin = false;

  void _start(PointerDownEvent event) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton ||
        HardwareKeyboard.instance.isShiftPressed) {
      return;
    }
    EditableTextState? found;
    void find(Element child) {
      if (child is StatefulElement && child.state is EditableTextState) {
        found = child.state as EditableTextState;
      } else if (found == null) {
        child.visitChildren(find);
      }
    }

    context.visitChildElements(find);
    final editor = found;
    if (editor == null || editor.widget.readOnly) return;
    final render = editor.renderEditable;
    final local = render.globalToLocal(event.position);
    final value = editor.widget.controller.value;
    if (value.text.isEmpty ||
        !value.composing.isCollapsed ||
        local.dy < 0 ||
        local.dx > render.size.width) {
      return;
    }
    // The caret uses the body font even at the end of a title. Measure the
    // final visual line once, in scroll coordinates, using the highlight boxes.
    final end = TextPosition(offset: value.text.length);
    final line = render.getLineAtOffset(end);
    final boxes = render.getBoxesForSelection(line);
    final bottom = boxes.isEmpty
        ? render.getLocalRectForCaret(end).bottom
        : boxes.last.bottom;
    if (local.dy >= bottom) return;
    _textBottom = bottom + render.offset.pixels;
    _anchor = render.getPositionForPoint(event.position).offset;
    _editor = editor;
    _pointer = event.pointer;
    _margin = local.dx < 0;
    _extended = false;
  }

  void _move(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    final editor = _editor!;
    // Let the field process ordinary drag selection first.
    scheduleMicrotask(() {
      if (!mounted || !editor.mounted || _pointer != event.pointer) return;
      final render = editor.renderEditable;
      final value = editor.widget.controller.value;
      if (_anchor > value.text.length || !value.composing.isCollapsed) return;
      final below =
          render.globalToLocal(event.position).dy + render.offset.pixels >=
          _textBottom;
      if (!below && !_extended && !_margin) return;
      _extended = below;
      if (_margin && !render.hasFocus) editor.requestKeyboard();
      final selection = TextSelection(
        baseOffset: _anchor,
        extentOffset: below
            ? value.text.length
            : render.getPositionForPoint(event.position).offset,
      );
      if (selection != value.selection) {
        editor.userUpdateTextEditingValue(
          value.copyWith(selection: selection),
          SelectionChangedCause.drag,
        );
      }
    });
  }

  void _end(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _editor = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _start,
    onPointerMove: _move,
    onPointerUp: _end,
    onPointerCancel: _end,
    child: Padding(padding: widget.padding, child: widget.child),
  );
}

// Keep the title and body in one field so selection and paste work across lines.
class _NoteController extends TextEditingController {
  _NoteController(Memo? note, this.preview, this.copyImage)
    : images = {...?note?.images},
      super(text: note?.content ?? '');
  final Map<String, MemoImage> images;
  final void Function(int, Uint8List) preview;
  final ValueChanged<Uint8List> copyImage;
  void refreshImages() => notifyListeners();
  String attach(MemoImage image) {
    final first = image.id.hashCode % 6400;
    for (int i = 0; i < 6400; i++) {
      final key = String.fromCharCode(0xe000 + (first + i) % 6400);
      if (!images.containsKey(key) && !text.contains(key)) {
        images[key] = image;
        return key;
      }
    }
    throw StateError('图片数量已达上限');
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final range = value.composing;
    TextSpan part(int start, int end, [TextStyle? partStyle]) {
      if (!withComposing ||
          !value.isComposingRangeValid ||
          range.isCollapsed ||
          range.end <= start ||
          range.start >= end) {
        return TextSpan(text: text.substring(start, end), style: partStyle);
      }
      final from = range.start.clamp(start, end);
      final to = range.end.clamp(start, end);
      return TextSpan(
        style: partStyle,
        children: [
          if (start < from) TextSpan(text: text.substring(start, from)),
          TextSpan(
            text: text.substring(from, to),
            style: const TextStyle(decoration: TextDecoration.underline),
          ),
          if (to < end) TextSpan(text: text.substring(to, end)),
        ],
      );
    }

    final end = text.indexOf('\n');
    Iterable<InlineSpan> line(int start, int stop, [TextStyle? font]) sync* {
      int pos = start;
      if (images.isNotEmpty) {
        for (final m in MemoImage.marker.allMatches(text, start)) {
          if (m.start >= stop) break;
          final key = m[0]!;
          final image = images[key];
          if (image == null) continue;
          if (pos < m.start) yield part(pos, m.start, font);
          yield WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: InlineImage(
              image: image,
              selected:
                  selection.isValid &&
                  selection.start <= m.start &&
                  selection.end >= m.end,
              onSelect: () {
                if (m.end <= text.length && text[m.start] == key) {
                  selection = TextSelection(
                    baseOffset: m.start,
                    extentOffset: m.end,
                  );
                }
              },
              onCopy: copyImage,
              onLoaded: (bytes) {
                if (images[key]?.id == image.id) {
                  images[key] = MemoImage.data(image.id, bytes);
                }
              },
              onOpen: (bytes) => preview(m.start, bytes),
            ),
          );
          pos = m.end;
        }
      }
      if (pos < stop || start == stop) yield part(pos, stop, font);
    }

    return TextSpan(
      style: style,
      children: [
        ...line(
          0,
          end < 0 ? text.length : end,
          const TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.bold,
            height: 1.4,
          ),
        ),
        if (end >= 0) ...line(end, text.length),
      ],
    );
  }
}

class _ImagePaste extends Action<PasteTextIntent> {
  _ImagePaste(this.insert);
  final void Function(VoidCallback) insert;
  @override
  void invoke(PasteTextIntent intent) {
    final original = callingAction;
    insert(() => original?.invoke(intent));
  }
}

class _ImageCopy extends Action<CopySelectionTextIntent> {
  _ImageCopy(this.copy);
  final bool Function(bool cut) copy;
  @override
  void invoke(CopySelectionTextIntent intent) {
    if (!copy(intent.collapseSelection)) callingAction?.invoke(intent);
  }
}
