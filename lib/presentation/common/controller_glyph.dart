import 'package:material_ui/material_ui.dart';

/// A game controller in outline: a rounded body, a cross on the left and two
/// buttons on the right. Drawn rather than taken from Material's icons, whose
/// controllers are filled shapes that turn to a blot at badge size; this one
/// keeps its lines apart down to 11px.
///
/// Drawn on a 24 grid, as an icon is, and scaled to [size].
class ControllerGlyph extends StatelessWidget {
  final double size;
  final Color color;

  const ControllerGlyph({super.key, required this.size, required this.color});

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _ControllerPainter(color)),
  );
}

class _ControllerPainter extends CustomPainter {
  final Color color;

  const _ControllerPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 24;
    canvas.scale(unit);
    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas
      ..drawRRect(RRect.fromLTRBR(2, 7, 22, 18, const Radius.circular(5)), line)
      // The cross.
      ..drawLine(const Offset(7, 11), const Offset(7, 14), line)
      ..drawLine(const Offset(5.5, 12.5), const Offset(8.5, 12.5), line);
    // The buttons, each a dot the width of a line.
    final dot = Paint()..color = color;
    canvas
      ..drawCircle(const Offset(15.5, 12), 1, dot)
      ..drawCircle(const Offset(18, 14), 1, dot);
  }

  @override
  bool shouldRepaint(_ControllerPainter old) => old.color != color;
}
