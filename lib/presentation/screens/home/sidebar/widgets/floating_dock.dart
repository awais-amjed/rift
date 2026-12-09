import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// The sidebar's list with the dock floating over its foot.
///
/// The dock used to take a strip of its own below the list, and the list was
/// cut off at the strip's top edge, a row sliced through above the dock. Now
/// the [body] runs the full height and the [dock] sits over it, and the
/// scroll views in the body pad their ends by [insetOf] so the last row can
/// still scroll clear of the dock.
class FloatingDock extends StatefulWidget {
  final Widget body;
  final Widget dock;

  const FloatingDock({super.key, required this.body, required this.dock});

  /// How much of the body's foot the dock covers; 0 outside one.
  static double insetOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_DockInset>()?.height ?? 0;

  @override
  State<FloatingDock> createState() => _FloatingDockState();
}

class _FloatingDockState extends State<FloatingDock> {
  double _height = 0;

  void _measured(Size size) {
    if (!mounted || size.height == _height) return;
    setState(() => _height = size.height);
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: _DockInset(height: _height, child: widget.body),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _SizeReport(onSize: _measured, child: widget.dock),
        ),
      ],
    );
  }
}

class _DockInset extends InheritedWidget {
  final double height;

  const _DockInset({required this.height, required super.child});

  @override
  bool updateShouldNotify(_DockInset old) => old.height != height;
}

/// Says its child's size after each layout that changes it, a frame later:
/// a size learnt in layout cannot rebuild the tree that is laying out.
class _SizeReport extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onSize;

  const _SizeReport({required this.onSize, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSizeReport(onSize);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReport render) =>
      render.onSize = onSize;
}

class _RenderSizeReport extends RenderProxyBox {
  ValueChanged<Size> onSize;
  Size? _last;

  _RenderSizeReport(this.onSize);

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final now = size;
    WidgetsBinding.instance.addPostFrameCallback((_) => onSize(now));
  }
}
