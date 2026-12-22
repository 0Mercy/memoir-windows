import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import '../domain/memo_image.dart';

class InlineImage extends StatefulWidget {
  const InlineImage({
    super.key,
    required this.image,
    required this.onLoaded,
    required this.onOpen,
  });
  final MemoImage image;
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
      );
    },
  );
}

Future<bool?> viewNoteImage(BuildContext context, Uint8List bytes) =>
    Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            leading: const CloseButton(),
            actions: [
              IconButton(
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
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (remove == true && context.mounted) {
                    Navigator.pop(context, true);
                  }
                },
              ),
            ],
          ),
          body: InteractiveViewer(
            maxScale: 6,
            child: Center(child: Image.memory(bytes, fit: BoxFit.contain)),
          ),
        ),
      ),
    );
