import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import '../domain/memo_image.dart';

class InlineImage extends StatefulWidget {
  const InlineImage({
    super.key,
    required this.image,
    required this.onLoaded,
    required this.onOpen,
    required this.onSelect,
    required this.selected,
    required this.onCopy,
  });
  final MemoImage image;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<Uint8List> onCopy;
  final ValueChanged<Uint8List> onLoaded, onOpen;
  @override
  State<InlineImage> createState() => _InlineImageState();
}

class _InlineImageState extends State<InlineImage> {
  late Future<Uint8List>? data = _read();

  Future<Uint8List>? _read() {
    final image = widget.image;
    if (!image.available) return null;
    return image.read().then((bytes) {
      if (mounted && widget.image.id == image.id) widget.onLoaded(bytes);
      return bytes;
    });
  }

  @override
  void didUpdateWidget(InlineImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image.id != widget.image.id ||
        oldWidget.image.available != widget.image.available) {
      data = _read();
    }
  }

  Future<void> _menu(Offset point, Uint8List bytes) async {
    widget.onSelect();
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final local = overlay.globalToLocal(point);
    final copy = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        local & Size.zero,
        Offset.zero & overlay.size,
      ),
      clipBehavior: Clip.antiAlias,
      items: [
        PopupMenuItem(
          value: true,
          height: 38,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(CupertinoIcons.doc_on_doc, size: 16),
              const SizedBox(width: 10),
              Text(_copyLabel(context)),
            ],
          ),
        ),
      ],
    );
    if (copy == true && mounted) widget.onCopy(bytes);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: data,
    builder: (context, snapshot) {
      if (data == null) return const Text('图片待同步');
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() {
            data = _read();
          }),
          child: const Text('图片读取失败，点按重试'),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      }
      final bytes = snapshot.requireData;
      return GestureDetector(
        onTap: () => widget.onOpen(bytes),
        onSecondaryTapUp: (event) => _menu(event.globalPosition, bytes),
        onLongPressStart: (event) => _menu(event.globalPosition, bytes),
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: widget.selected
                ? Border.all(
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: .78),
                    width: 2,
                  )
                : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
              child: Image(
                image: ResizeImage(
                  MemoryImage(bytes),
                  width: 840,
                  height: 520,
                  policy: ResizeImagePolicy.fit,
                ),
                fit: BoxFit.contain,
                semanticLabel: '查看图片',
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, _, _) => const Text('图片无法显示'),
              ),
            ),
          ),
        ),
      );
    },
  );
}

String _copyLabel(BuildContext context) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? '复制图片'
    : 'Copy Image';

Widget _copyButton(BuildContext context, VoidCallback copy) => IconButton(
  tooltip: _copyLabel(context),
  icon: const Icon(CupertinoIcons.doc_on_doc),
  onPressed: copy,
);

Future<bool?> viewNoteImage(
  BuildContext context,
  Uint8List bytes,
  VoidCallback copy,
) {
  final platform = Theme.of(context).platform;
  if (platform == TargetPlatform.macOS || platform == TargetPlatform.windows) {
    return showDialog<bool>(
      context: context,
      requestFocus: true,
      barrierColor: Colors.black.withValues(alpha: 0.42),
      builder: (_) => _DesktopPreview(bytes, copy),
    );
  }
  final reduceMotion = MediaQuery.disableAnimationsOf(context);
  return Navigator.of(context).push<bool>(
    PageRouteBuilder<bool>(
      fullscreenDialog: true,
      transitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      reverseTransitionDuration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 120),
      transitionsBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
        child: child,
      ),
      pageBuilder: (context, _, _) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          leading: const CloseButton(),
          actions: [_copyButton(context, copy), _removeButton(context)],
        ),
        body: InteractiveViewer(
          maxScale: 6,
          child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
        ),
      ),
    ),
  );
}

Widget _removeButton(BuildContext context) => IconButton(
  tooltip: '移除图片',
  icon: const Icon(CupertinoIcons.trash),
  onPressed: () async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从备忘录中移除这张图片？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              '移除',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (remove == true && context.mounted) {
      Navigator.pop(context, true);
    }
  },
);

class _DesktopPreview extends StatefulWidget {
  const _DesktopPreview(this.bytes, this.copy);
  final VoidCallback copy;
  final Uint8List bytes;
  @override
  State<_DesktopPreview> createState() => _DesktopPreviewState();
}

class _DesktopPreviewState extends State<_DesktopPreview> {
  final _transform = TransformationController();

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  void _close() {
    if (ModalRoute.isCurrentOf(context) == true) Navigator.pop(context);
  }

  void _zoom(Offset center) {
    if (_transform.value.getMaxScaleOnAxis() > 1.01) {
      _transform.value = Matrix4.identity();
    } else {
      _transform.value = Matrix4.identity()
        ..translateByDouble(-center.dx, -center.dy, 0, 1)
        ..scaleByDouble(2, 2, 1, 1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        SingleActivator(
          LogicalKeyboardKey.keyC,
          meta: Theme.of(context).platform == TargetPlatform.macOS,
          control: Theme.of(context).platform == TargetPlatform.windows,
        ): widget.copy,
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _close,
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, box) {
            final center = box.biggest.center(Offset.zero);
            return Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: InteractiveViewer(
                    transformationController: _transform,
                    maxScale: 6,
                    trackpadScrollCausesScale: true,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: box.maxWidth * .88,
                          maxHeight: box.maxHeight * .80,
                        ),
                        child: ValueListenableBuilder(
                          valueListenable: _transform,
                          builder: (context, matrix, child) => MouseRegion(
                            cursor: matrix.getMaxScaleOnAxis() > 1.01
                                ? SystemMouseCursors.zoomOut
                                : SystemMouseCursors.zoomIn,
                            child: child,
                          ),
                          child: GestureDetector(
                            onTap: () => _zoom(center),
                            child: Material(
                              elevation: 10,
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(10),
                              clipBehavior: Clip.antiAlias,
                              child: Image.memory(
                                widget.bytes,
                                fit: BoxFit.contain,
                                semanticLabel: '图片预览',
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  right: 16,
                  child: Material(
                    color: colors.surface.withValues(alpha: .96),
                    shape: const StadiumBorder(),
                    elevation: 3,
                    child: IconButtonTheme(
                      data: IconButtonThemeData(
                        style: IconButton.styleFrom(
                          iconSize: 18,
                          foregroundColor: colors.onSurface,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _copyButton(context, widget.copy),
                          _removeButton(context),
                          const SizedBox(
                            height: 16,
                            child: VerticalDivider(width: 1),
                          ),
                          IconButton(
                            tooltip: '关闭预览 (Esc)',
                            onPressed: _close,
                            icon: const Icon(CupertinoIcons.xmark),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
