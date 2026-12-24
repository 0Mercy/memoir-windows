import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../memos/presentation/memo_actions.dart' show showCopyNotice;
import '../../memos/presentation/memo_columns.dart' show MacWindowDragArea;
import '../application/clipboard_history.dart';
import '../domain/clip.dart' show ClipEntry;
import 'desktop_options.dart';

enum _Filter { all, text, images }

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, required this.history, required this.restore});
  final ClipboardHistory history;
  final Future<void> Function(ClipEntry entry) restore;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  final _thumbnails = _ThumbnailQueue();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  _Filter _filter = _Filter.all;
  final _text = <String, Future<String?>>{};
  final _matches = <String>{};
  int _revision = 0;
  bool _searching = false;
  ClipboardHistory get history => widget.history;
  String get _query => _search.text.trim().toLowerCase();

  @override
  void initState() {
    super.initState();
    history.addListener(_changed);
  }

  @override
  void dispose() {
    history.removeListener(_changed);
    _revision++;
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _changed() {
    final ids = history.entries.map((e) => e.id).toSet();
    _text.removeWhere((id, _) => !ids.contains(id));
    if (ids.isEmpty) {
      _search.clear();
      _filter = _Filter.all;
    }
    _find();
  }

  Future<String?> _readText(ClipEntry e) => _text.putIfAbsent(e.id, () async {
    try {
      return (await history.read(e)).data as String;
    } catch (_) {
      return null;
    }
  });

  // Decrypt text lazily, and only while this page is open. A search never
  // loads full-size images, touches notes or creates a plaintext search index.
  Future<void> _find({bool reset = false}) async {
    final ticket = ++_revision;
    if (reset && _scroll.hasClients) _scroll.jumpTo(0);
    final query = _query;
    setState(() {
      _matches.clear();
      _searching = query.isNotEmpty;
    });
    if (query.isEmpty) return;
    for (final e in history.entries) {
      if (e.image) continue;
      final text = await _readText(e);
      if (ticket != _revision) return;
      if (text?.toLowerCase().contains(query) == true) _matches.add(e.id);
    }
    setState(() => _searching = false);
  }

  Future<void> _copy(ClipEntry entry) async {
    try {
      await widget.restore(entry);
      if (mounted) showCopyNotice(context);
    } catch (_) {
      if (mounted) showCopyNotice(context, error: '无法复制，请重试');
    }
  }

  Future<void> _clear() async {
    final ok = await showCupertinoDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (context) => CupertinoAlertDialog(
        title: const Text('清空剪贴板历史？'),
        content: const Text('删除这台电脑保存的所有记录。此操作无法撤销，不影响其他设备或当前系统剪贴板。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, true),
            isDestructiveAction: true,
            child: const Text('全部清空'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await history.clear();
  }

  Future<void> _preview(ClipEntry entry) async {
    try {
      final item = await history.read(entry);
      if (!mounted) return;
      final image = item.isImage ? MemoryImage(item.bytes) : null;
      final copy = await showDialog<bool>(
        context: context,
        builder: (context) => Dialog(
          insetPadding: const EdgeInsets.all(24),
          clipBehavior: Clip.antiAlias,
          backgroundColor: Theme.of(context).colorScheme.surface,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780, maxHeight: 650),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      const CloseButton(),
                      Expanded(
                        child: Text(
                          _detail(entry),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context, true),
                        icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
                        label: const Text('复制'),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: image == null
                        ? SingleChildScrollView(
                            child: SizedBox(
                              width: double.infinity,
                              child: SelectableText(item.data as String),
                            ),
                          )
                        : InteractiveViewer(
                            maxScale: 6,
                            child: Image(
                              image: image,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Text('无法显示图片'),
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await image?.evict();
      if (copy == true && mounted) await _copy(entry);
    } catch (_) {
      if (mounted) showCopyNotice(context, error: '无法读取这条记录');
    }
  }

  String _detail(ClipEntry entry) {
    final date = entry.time;
    final day = DateUtils.isSameDay(date, DateTime.now())
        ? '今天'
        : '${date.month}月${date.day}日';
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${entry.remote ? '其他设备' : '本机'} · $day ${pad(date.hour)}:${pad(date.minute)}';
  }

  Widget _row(ClipEntry entry, ColorScheme colors) {
    final detail = Text(
      _detail(entry),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
    );
    return InkWell(
      key: ValueKey(entry.id),
      onTap: () => _preview(entry),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 12, 0, 12),
        child: Row(
          children: [
            SizedBox(
              width: entry.image ? _tileSize.width : 46,
              height: entry.image ? _tileSize.height : 46,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: ColoredBox(
                  color: colors.primary.withValues(alpha: .08),
                  child: entry.image
                      ? _Thumbnail(history, entry, _thumbnails, _scroll)
                      : Icon(
                          CupertinoIcons.text_alignleft,
                          size: 21,
                          color: colors.primary,
                        ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.image)
                    const Text(
                      '图片',
                      style: TextStyle(fontWeight: FontWeight.w500),
                    )
                  else
                    FutureBuilder<String?>(
                      future: _readText(entry),
                      builder: (context, snapshot) {
                        final line = snapshot.data?.trim();
                        return Text(
                          line == null
                              ? (snapshot.connectionState ==
                                        ConnectionState.done
                                    ? '无法读取内容'
                                    : '…')
                              : line.isEmpty
                              ? '空白文字'
                              : String.fromCharCodes(line.runes.take(240)),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15, height: 1.35),
                        );
                      },
                    ),
                  const SizedBox(height: 4),
                  detail,
                ],
              ),
            ),
            IconButton(
              tooltip: '复制',
              color: colors.primary,
              onPressed: () => _copy(entry),
              icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
            ),
            IconButton(
              tooltip: '删除',
              color: colors.onSurfaceVariant,
              onPressed: () => history.remove(entry.id),
              icon: const Icon(CupertinoIcons.trash, size: 17),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(ColorScheme colors) {
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    return MacWindowDragArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(10, mac ? 26 : 0, 12, 0),
        child: SizedBox(
          height: 54,
          child: Row(
            children: [
              SizedBox(
                width: 68,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    tooltip: '返回备忘录',
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      CupertinoIcons.chevron_back,
                      color: colors.primary,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: IgnorePointer(
                  child: Text(
                    '剪贴板历史',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).appBarTheme.titleTextStyle,
                  ),
                ),
              ),
              SizedBox(
                width: 68,
                child: TextButton(
                  onPressed: history.entries.isEmpty ? null : _clear,
                  child: const Text('清空'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filters() {
    final filters = CupertinoSlidingSegmentedControl<_Filter>(
      groupValue: _filter,
      children: const {
        _Filter.all: Text('全部'),
        _Filter.text: Text('文字'),
        _Filter.images: Text('图片'),
      },
      onValueChanged: (value) {
        if (value == null) return;
        _filter = value;
        _search.clear();
        _find(reset: true);
      },
    );
    final search = CupertinoSearchTextField(
      controller: _search,
      placeholder: '搜索文字',
      style: Theme.of(context).textTheme.bodyMedium,
      placeholderStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      onChanged: (_) {
        _filter = _Filter.all;
        _find(reset: true);
      },
    );
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: LayoutBuilder(
          builder: (_, box) {
            if (box.maxWidth < 500 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [search, const SizedBox(height: 10), filters],
              );
            }
            return Row(
              children: [
                Expanded(child: search),
                const SizedBox(width: 16),
                filters,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _empty(ColorScheme colors, bool searching) {
    final message = switch ((
      _searching,
      searching,
      history.enabled,
      history.entries.isEmpty,
    )) {
      (true, _, _, _) => '正在搜索…',
      (_, true, _, _) => '未找到相关文字',
      (_, _, false, true) => '尚未开启记录',
      _ => '暂无记录',
    };
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            searching ? CupertinoIcons.search : CupertinoIcons.doc_on_clipboard,
            size: 42,
            color: colors.onSurfaceVariant,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          if (!searching && history.enabled && history.entries.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                '新复制或收到的文字和图片会显示在这里',
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final searching = _query.isNotEmpty;
    final entries = history.entries.where((entry) {
      if (searching) return _matches.contains(entry.id);
      return _filter == _Filter.all ||
          entry.image == (_filter == _Filter.images);
    }).toList();
    final list = CustomScrollView(
      controller: _scroll,
      slivers: [
        if (!history.enabled) SliverToBoxAdapter(child: HistoryTile(history)),
        if (history.entries.isNotEmpty) PinnedHeaderSliver(child: _filters()),
        if (entries.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: _empty(colors, searching),
          )
        else
          SliverList.separated(
            itemCount: entries.length,
            findItemIndexCallback: (key) {
              final index = entries.indexWhere((e) => ValueKey(e.id) == key);
              return index < 0 ? null : index;
            },
            itemBuilder: (_, i) => _row(entries[i], colors),
            separatorBuilder: (_, _) => const Divider(indent: 68, height: 1),
          ),
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: colors.surface,
          body: SafeArea(
            child: Column(
              children: [
                _toolbar(colors),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: list,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// Decode a single visible thumbnail at a time. Neither full-resolution images
// nor their encrypted/decrypted source buffers are retained in ImageCache.
class _ThumbnailQueue {
  Future<void> _next = Future.value();
  void schedule(Future<void> Function() task) {
    _next = _next.then((_) => task());
  }
}

const _tileSize = Size(80, 52);

class _Thumbnail extends StatefulWidget {
  const _Thumbnail(this.history, this.entry, this.queue, this.scroll);
  final ClipboardHistory history;
  final ClipEntry entry;
  final _ThumbnailQueue queue;
  final ScrollController scroll;
  @override
  State<_Thumbnail> createState() => _ThumbnailState();
}

class _ThumbnailState extends State<_Thumbnail> {
  Timer? _delay;
  OverlayEntry? _overlay;

  @override
  void initState() {
    super.initState();
    widget.scroll.addListener(_hide);
  }

  void _hide() {
    _delay?.cancel();
    _delay = null;
    _overlay?.remove();
    _overlay?.dispose();
    _overlay = null;
  }

  void _show() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    final overlay = Overlay.of(context);
    final box = context.findRenderObject() as RenderBox;
    final root = overlay.context.findRenderObject() as RenderBox;
    final anchor = box.localToGlobal(
      Offset(box.size.width, box.size.height / 2),
      ancestor: root,
    );
    final left = anchor.dx + 12;
    final width = (root.size.width - left - 16).clamp(0.0, 540.0);
    final height = (root.size.height - 32).clamp(0.0, 380.0);
    if (width < 120 || height < 100) return;
    final top = (anchor.dy - height / 2).clamp(
      16.0,
      root.size.height - height - 16,
    );
    final preview = _ClipImage(
      widget.history,
      widget.entry,
      Size(width - 16, height - 16),
    );
    _overlay = OverlayEntry(
      builder: (_) => Positioned(
        left: left,
        top: top,
        width: width,
        height: height,
        child: IgnorePointer(
          child: Align(alignment: Alignment.centerLeft, child: preview),
        ),
      ),
    );
    overlay.insert(_overlay!);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.sizeOf(context);
    _hide();
  }

  @override
  void dispose() {
    widget.scroll.removeListener(_hide);
    _hide();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (event) {
      if (event.kind != ui.PointerDeviceKind.mouse) return;
      _hide();
      _delay = Timer(const Duration(milliseconds: 320), _show);
    },
    onExit: (_) => _hide(),
    child: Listener(
      onPointerDown: (_) => _hide(),
      child: _ClipImage(
        widget.history,
        widget.entry,
        _tileSize,
        queue: widget.queue,
      ),
    ),
  );
}

class _ClipImage extends StatefulWidget {
  const _ClipImage(this.history, this.entry, this.bounds, {this.queue});
  final ClipboardHistory history;
  final ClipEntry entry;
  final Size bounds;
  final _ThumbnailQueue? queue;
  @override
  State<_ClipImage> createState() => _ClipImageState();
}

class _ClipImageState extends State<_ClipImage> {
  ui.Image? _thumb;
  double _scale = 0;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scale = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 3.0);
    if (_scale == scale) return;
    _scale = scale;
    final queue = widget.queue;
    if (queue == null) {
      unawaited(_load(scale));
    } else {
      queue.schedule(() => _load(scale));
    }
  }

  Future<void> _load(double scale) async {
    bool current() => mounted && _scale == scale;
    if (!current()) return;
    try {
      final clip = await widget.history.read(widget.entry);
      if (!current()) return;
      // Sample the whole image for the actual display. A little oversampling
      // keeps thin strokes intact in list thumbnails without decoding originals.
      final target = widget.bounds * (scale * (widget.queue == null ? 1 : 1.5));
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(clip.bytes),
        getTargetSize: (w, h) {
          final size = applyBoxFit(
            BoxFit.scaleDown,
            Size(w.toDouble(), h.toDouble()),
            target,
          ).destination;
          return ui.TargetImageSize(
            width: size.width.ceil(),
            height: size.height.ceil(),
          );
        },
      );
      try {
        final image = (await codec.getNextFrame()).image;
        if (current()) {
          _thumb?.dispose();
          setState(() => _thumb = image);
        } else {
          image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      if (current()) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _thumb?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _thumb;
    if (image == null) {
      if (widget.queue == null) return const SizedBox.shrink();
      return Icon(
        _failed ? CupertinoIcons.exclamationmark_circle : CupertinoIcons.photo,
      );
    }
    final content = RawImage(
      image: image,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
    );
    if (widget.queue != null) return content;
    final size = applyBoxFit(
      BoxFit.scaleDown,
      Size(image.width.toDouble(), image.height.toDouble()),
      widget.bounds,
    ).destination;
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: colors.outlineVariant),
        boxShadow: const [
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 22,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: SizedBox.fromSize(size: size, child: content),
    );
  }
}
