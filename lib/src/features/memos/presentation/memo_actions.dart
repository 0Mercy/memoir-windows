import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import '../domain/memo_image.dart';

enum FolderAction { rename, remove }

enum MemoAction { copy, delete, pin, move }

Future<MemoAction?> showMemoActions(
  BuildContext context,
  Offset point, {
  bool canDelete = true,
  bool? pinned,
}) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return _showActions<MemoAction>(context, point, [
    if (pinned != null) ...[
      (
        MemoAction.pin,
        pinned ? (zh ? '取消置顶' : 'Unpin') : (zh ? '置顶' : 'Pin'),
        pinned ? CupertinoIcons.pin_slash : CupertinoIcons.pin,
      ),
      (MemoAction.move, zh ? '移动到…' : 'Move to…', CupertinoIcons.folder),
      null,
    ],
    (MemoAction.copy, zh ? '复制' : 'Copy', CupertinoIcons.doc_on_doc),
    if (canDelete) ...[
      null,
      (MemoAction.delete, zh ? '删除' : 'Delete', CupertinoIcons.trash),
    ],
  ], destructive: MemoAction.delete);
}

Future<FolderAction?> showFolderActions(BuildContext context, Offset point) {
  final zh = Localizations.localeOf(context).languageCode == 'zh';
  return _showActions<FolderAction>(context, point, [
    (FolderAction.rename, zh ? '重命名' : 'Rename', CupertinoIcons.pencil),
    null,
    (FolderAction.remove, zh ? '移除文件夹' : 'Remove Folder', CupertinoIcons.trash),
  ], destructive: FolderAction.remove);
}

Future<T?> _showActions<T extends Enum>(
  BuildContext context,
  Offset point,
  List<(T, String, IconData)?> entries, {
  required T destructive,
}) {
  final overlay =
      Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
  final at = overlay.globalToLocal(point);
  final scheme = Theme.of(context).colorScheme;
  final dark = scheme.brightness == Brightness.dark;
  final compact = switch (Theme.of(context).platform) {
    TargetPlatform.macOS || TargetPlatform.windows => true,
    _ => false,
  };
  PopupMenuItem<T> item(T action, String label, IconData icon) {
    final color = action == destructive
        ? CupertinoColors.systemRed.resolveFrom(context)
        : scheme.onSurface;
    return PopupMenuItem(
      value: action,
      height: compact ? 38 : 48,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: compact ? 14 : 16,
                fontWeight: FontWeight.w400,
                color: color,
              ),
            ),
          ),
          Icon(icon, size: compact ? 17 : 20, color: color),
        ],
      ),
    );
  }

  return showMenu<T>(
    context: context,
    position: RelativeRect.fromRect(at & Size.zero, Offset.zero & overlay.size),
    color: dark ? const Color(0xff2c2c2e) : Colors.white,
    surfaceTintColor: Colors.transparent,
    shadowColor: Colors.black.withValues(alpha: .28),
    elevation: 10,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      side: BorderSide(width: .5, color: scheme.outlineVariant),
      borderRadius: BorderRadius.circular(compact ? 13 : 17),
    ),
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
    constraints: BoxConstraints.tightFor(width: compact ? 176 : 206),
    items: [
      for (final entry in entries)
        if (entry == null)
          PopupMenuDivider(height: 1)
        else
          item(entry.$1, entry.$2, entry.$3),
    ],
  );
}

Future<void> copyMemo(
  BuildContext context,
  String content,
  Map<String, MemoImage> images,
  Future<void> Function(Uint8List) copyImage,
) async {
  try {
    final image = images[content.trim()];
    if (image != null) {
      await copyImage(await image.read());
    } else {
      await Clipboard.setData(
        ClipboardData(text: readableText(content, images)),
      );
    }
  } catch (_) {
    if (context.mounted) showCopyNotice(context, error: '无法访问剪贴板，请重试');
    return;
  }
  if (context.mounted) showCopyNotice(context);
}

// The preview is a dialog above the editor's Scaffold. Use the same overlay
// for both, without displacing a pending undo action in ScaffoldMessenger.
final _copyNotices = Expando<OverlayEntry>();

void showCopyNotice(BuildContext context, {String? error}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  _copyNotices[overlay]
    ?..remove()
    ..dispose();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _CopyNotice(
      error: error,
      onDismiss: () {
        if (_copyNotices[overlay] != entry) return;
        _copyNotices[overlay] = null;
        entry.remove();
        entry.dispose();
      },
    ),
  );
  _copyNotices[overlay] = entry;
  overlay.insert(entry);
}

class _CopyNotice extends StatefulWidget {
  const _CopyNotice({required this.error, required this.onDismiss});
  final String? error;
  final VoidCallback onDismiss;

  @override
  State<_CopyNotice> createState() => _CopyNoticeState();
}

class _CopyNoticeState extends State<_CopyNotice> {
  late final Timer _timer;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      Duration(milliseconds: widget.error == null ? 1200 : 2200),
      () => setState(() => _visible = false),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Positioned(
      bottom:
          MediaQuery.viewInsetsOf(context).bottom +
          MediaQuery.paddingOf(context).bottom +
          24,
      left: 12,
      right: 12,
      child: IgnorePointer(
        child: Center(
          child: AnimatedOpacity(
            opacity: _visible ? 1 : 0,
            duration: const Duration(milliseconds: 160),
            onEnd: widget.onDismiss,
            child: Material(
              color: Theme.of(context).popupMenuTheme.color ?? colors.surface,
              surfaceTintColor: Colors.transparent,
              elevation: 5,
              shadowColor: Colors.black.withValues(alpha: .2),
              shape: StadiumBorder(
                side: BorderSide(color: colors.outlineVariant, width: .5),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      widget.error == null
                          ? CupertinoIcons.check_mark
                          : CupertinoIcons.exclamationmark_circle,
                      size: 16,
                      color: widget.error == null
                          ? colors.onSurfaceVariant
                          : colors.error,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          widget.error ?? '已复制到剪贴板',
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: colors.onSurface, fontSize: 13),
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
    );
  }
}

Future<bool> confirmDelete(
  BuildContext context, {
  bool permanent = false,
  int count = 1,
}) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoAlertDialog(
        title: Text(
          permanent
              ? '永久删除这条备忘录？'
              : count > 1
              ? '删除这 $count 条备忘录？'
              : '删除这条备忘录？',
        ),
        content: Text(
          permanent ? '删除后无法恢复。此操作会同步到其他设备。' : '将移到“最近删除”，30 天内可以恢复。',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(context, true),
            child: Text(permanent ? '永久删除' : '确认删除'),
          ),
        ],
      ),
    ) ??
    false;

/// Reveal a separate button. Releasing a swipe never deletes by itself.
class SwipeDelete extends StatefulWidget {
  const SwipeDelete({
    super.key,
    required this.child,
    required this.onDelete,
    required this.radius,
  });
  final Widget child;
  final VoidCallback onDelete;
  final BorderRadius radius;
  @override
  State<SwipeDelete> createState() => _SwipeDeleteState();
}

class _SwipeDeleteState extends State<SwipeDelete>
    with SingleTickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 490,
    damping: 36,
  );
  late final _position = AnimationController(vsync: this, upperBound: 1.3);
  Timer? _settle;
  double _pull = 0;
  bool _dragging = false;

  @override
  void dispose() {
    _settle?.cancel();
    _position.dispose();
    super.dispose();
  }

  void _start() {
    _settle?.cancel();
    _position.stop();
    _pull = _position.value;
    _dragging = true;
  }

  // Track the pointer directly, then resist excess travel past the open stop.
  void _move(double delta) {
    if (delta < 0 && _pull > 1) {
      // Reverse immediately, even after a long swipe beyond the stop.
      _position.value = _position.value + delta;
      _pull = _position.value;
      return;
    }
    _pull = (_pull + delta).clamp(0.0, 4.0);
    final extra = _pull - 1;
    _position.value = extra <= 0 ? _pull : 1 + .3 * extra / (.6 + extra);
  }

  void _release(double velocity) {
    final projected = _position.value + velocity * .08;
    _snap(projected > .45, velocity);
  }

  void _snap(bool open, [double velocity = 0]) {
    _settle?.cancel();
    _dragging = false;
    final target = open ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context) || _position.value == target) {
      _position.value = target;
      return;
    }
    _position.animateWith(
      SpringSimulation(
        _spring,
        _position.value,
        target,
        velocity.clamp(-9.0, 9.0),
        snapToEnd: true,
      ),
    );
  }

  void _scroll(PointerSignalEvent event, double travel) {
    if (event is! PointerScrollEvent ||
        event.scrollDelta.dx.abs() <= event.scrollDelta.dy.abs()) {
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted) return;
      if (!_dragging) _start();
      _move(event.scrollDelta.dx / travel);
      _settle?.cancel();
      _settle = Timer(const Duration(milliseconds: 85), () => _release(0));
    });
  }

  @override
  Widget build(BuildContext context) {
    final mac = Theme.of(context).platform == TargetPlatform.macOS;
    final travel = mac ? 54.0 : 64.0;
    final diameter = mac ? 36.0 : 44.0;
    final action = CupertinoButton(
      key: const ValueKey('swipe-delete'),
      padding: EdgeInsets.zero,
      minimumSize: const Size.square(44),
      onPressed: () {
        _snap(false);
        widget.onDelete();
      },
      child: Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: CupertinoColors.systemRed.resolveFrom(context),
        ),
        alignment: Alignment.center,
        child: Icon(
          CupertinoIcons.trash,
          size: mac ? 18 : 21,
          color: Colors.white,
          semanticLabel: '删除',
        ),
      ),
    );
    return Listener(
      onPointerSignal: (event) => _scroll(event, travel),
      child: TapRegion(
        onTapOutside: (_) {
          if (_position.value > 0) _snap(false);
        },
        child: GestureDetector(
          dragStartBehavior: DragStartBehavior.down,
          supportedDevices: const {
            PointerDeviceKind.touch,
            PointerDeviceKind.trackpad,
          },
          onHorizontalDragStart: (_) => _start(),
          onHorizontalDragUpdate: (d) => _move(-d.delta.dx / travel),
          onHorizontalDragCancel: () {
            if (_dragging) _snap(false);
          },
          onHorizontalDragEnd: (d) =>
              _release(-(d.primaryVelocity ?? 0) / travel),
          child: ClipRRect(
            borderRadius: widget.radius,
            child: AnimatedBuilder(
              animation: _position,
              child: widget.child,
              builder: (context, child) {
                final amount = _position.value;
                if (amount == 0) return child!;
                final progress = amount.clamp(0.0, 1.0);
                final distance = amount * travel;
                return Stack(
                  children: [
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: travel,
                      child: Transform.translate(
                        offset: Offset((travel - distance) / 2, 0),
                        child: Transform.scale(
                          scale: Curves.easeOutQuad.transform(progress),
                          child: IgnorePointer(
                            ignoring: progress < .8,
                            child: action,
                          ),
                        ),
                      ),
                    ),
                    ShaderMask(
                      blendMode: BlendMode.dstIn,
                      shaderCallback: (rect) => LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: 1 - progress),
                          Colors.white,
                        ],
                        stops: [0, (16 / rect.width).clamp(0, 1)],
                      ).createShader(rect),
                      child: Transform.translate(
                        offset: Offset(-distance, 0),
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _snap(false),
                          child: AbsorbPointer(child: child),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
