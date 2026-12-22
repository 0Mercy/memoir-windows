import 'dart:async';

import 'package:flutter/gestures.dart'
    show
        DragStartBehavior,
        PointerDeviceKind,
        PointerEnterEvent,
        PointerExitEvent,
        kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef ColumnWidths = ({double sidebar, double list});

const memoToolbarHeight = 48.0;

/// Behind the toolbar so its controls and the column dividers win hit testing.
class MacWindowDragArea extends StatelessWidget {
  const MacWindowDragArea({super.key, this.child, this.height});

  final Widget? child;
  final double? height;
  static const _window = MethodChannel('memoir/window');

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).platform != TargetPlatform.macOS) {
      return child ?? const SizedBox.shrink();
    }
    // Moving the window should leave the editor or search field focused.
    final background = TextFieldTapRegion(
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (event.kind != PointerDeviceKind.mouse ||
              event.buttons != kPrimaryMouseButton ||
              HardwareKeyboard.instance.isControlPressed) {
            return;
          }
          unawaited(
            _window.invokeMethod<void>(
              'startDrag',
              event.timeStamp.inMicroseconds,
            ),
          );
        },
      ),
    );
    if (child == null) return background;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          bottom: height == null ? 0 : null,
          height: height,
          child: background,
        ),
        child!,
      ],
    );
  }
}

class MemoColumns extends StatefulWidget {
  const MemoColumns({
    super.key,
    required this.initial,
    required this.onSave,
    required this.sidebar,
    required this.list,
    required this.content,
  });

  final ColumnWidths? initial;
  final Future<void> Function(ColumnWidths) onSave;
  final Widget? sidebar;
  final Widget? list;
  final Widget content;

  @override
  State<MemoColumns> createState() => _MemoColumnsState();
}

class _MemoColumnsState extends State<MemoColumns> {
  static const _minSidebar = 180.0;
  static const _minList = 210.0;
  static const _minEditor = 280.0;
  late ColumnWidths? _preferred = widget.initial;

  Future<void> _save() async {
    final widths = _preferred;
    if (widths == null) return;
    try {
      await widget.onSave(widths);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('未能保存栏宽，下次打开时可能恢复原布局')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.list == null) return widget.content;
    final width = MediaQuery.sizeOf(context).width;
    final docked = widget.sidebar != null;
    // Fit the window without overwriting the user's preferred widths.
    final preferredSide = _preferred?.sidebar ?? 206.0;
    final side = docked
        ? preferredSide.clamp(_minSidebar, width - _minList - _minEditor)
        : 0.0;
    final list = (_preferred?.list ?? (width * .27).clamp(242.0, 330.0)).clamp(
      _minList,
      width - side - _minEditor,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        Row(
          children: [
            if (docked) SizedBox(width: side, child: widget.sidebar),
            SizedBox(width: list, child: widget.list),
            Expanded(child: widget.content),
          ],
        ),
        if (docked)
          _Splitter(
            key: const ValueKey('sidebar-divider'),
            label: '调整文件夹栏宽度',
            x: side,
            onChange: (x) {
              final next = x.clamp(_minSidebar, width - _minList - _minEditor);
              if (next == side) return;
              // Keep the second divider still until the list hits its minimum.
              final middle = (side + list - next).clamp(
                _minList,
                width - next - _minEditor,
              );
              setState(() => _preferred = (sidebar: next, list: middle));
            },
            onEnd: _save,
          ),
        _Splitter(
          key: const ValueKey('list-divider'),
          label: '调整备忘录列表宽度',
          x: side + list,
          onChange: (x) {
            final next = (x - side).clamp(_minList, width - side - _minEditor);
            if (next == list) return;
            setState(() => _preferred = (sidebar: preferredSide, list: next));
          },
          onEnd: _save,
        ),
      ],
    );
  }
}

class _Splitter extends StatefulWidget {
  const _Splitter({
    super.key,
    required this.x,
    required this.label,
    required this.onChange,
    required this.onEnd,
  });

  final double x;
  final String label;
  final ValueChanged<double> onChange;
  final VoidCallback onEnd;

  @override
  State<_Splitter> createState() => _SplitterState();
}

class _SplitterState extends State<_Splitter> {
  bool _dragging = false;
  double _offset = 0;
  Timer? _hoverTimer;
  bool _hover = false;

  void _enter(PointerEnterEvent event) {
    _hoverTimer?.cancel();
    _hoverTimer = Timer(const Duration(milliseconds: 200), () {
      setState(() => _hover = true);
    });
  }

  void _exit(PointerExitEvent event) {
    _hoverTimer?.cancel();
    if (_hover) setState(() => _hover = false);
  }

  @override
  void dispose() {
    _hoverTimer?.cancel();
    super.dispose();
  }

  void _end() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    widget.onEnd();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final active = _hover || _dragging;
    return Positioned(
      left: widget.x - 5,
      width: 10,
      top: 0,
      bottom: 0,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        onEnter: _enter,
        onExit: _exit,
        child: Semantics(
          label: widget.label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragDown: (d) =>
                _offset = d.globalPosition.dx - widget.x,
            onHorizontalDragStart: (_) => setState(() => _dragging = true),
            onHorizontalDragUpdate: (d) =>
                widget.onChange(d.globalPosition.dx - _offset),
            onHorizontalDragEnd: (_) => _end(),
            onHorizontalDragCancel: _end,
            child: VerticalDivider(
              width: 10,
              thickness: active ? 2 : 1,
              color: active ? colors.primary : colors.outlineVariant,
            ),
          ),
        ),
      ),
    );
  }
}
