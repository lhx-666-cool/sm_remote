import 'package:material_ui/material_ui.dart';

/// Two connected displays for the empty device library.
class DeviceIllustration extends StatelessWidget {
  const DeviceIllustration({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size(148, 96),
    painter: _Displays(Theme.of(context).colorScheme),
  );
}

class _Displays extends CustomPainter {
  const _Displays(this.colors);

  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = colors.outline
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 2;
    final fill = Paint();
    void frame(Rect rect, Color color, {double radius = 5}) {
      final shape = RRect.fromRectAndRadius(rect, Radius.circular(radius));
      canvas.drawRRect(shape, fill..color = color);
      canvas.drawRRect(shape, ink);
    }

    frame(
      const Rect.fromLTRB(45, 60, 63, 79),
      colors.surfaceContainer,
      radius: 1,
    );
    canvas.drawLine(const Offset(32, 79), const Offset(76, 79), ink);
    frame(const Rect.fromLTRB(2, 6, 106, 68), colors.surface);
    canvas.drawLine(const Offset(2, 55), const Offset(106, 55), ink);
    canvas.drawCircle(
      const Offset(54, 61.5),
      1.6,
      fill..color = colors.outline,
    );
    frame(const Rect.fromLTRB(73, 41, 139, 84), colors.primaryContainer);
    frame(const Rect.fromLTRB(66, 83, 146, 89), colors.surface, radius: 3);

    ink
      ..color = colors.primary
      ..strokeWidth = 2.5;
    canvas.drawPath(
      Path()
        ..moveTo(39, 25)
        ..lineTo(68, 25)
        ..moveTo(62, 19)
        ..lineTo(68, 25)
        ..lineTo(62, 31)
        ..moveTo(68, 37)
        ..lineTo(39, 37)
        ..moveTo(45, 31)
        ..lineTo(39, 37)
        ..lineTo(45, 43),
      ink,
    );
    canvas.drawPath(
      Path()
        ..moveTo(98, 53)
        ..lineTo(115, 61)
        ..lineTo(107, 64)
        ..lineTo(105, 72)
        ..close(),
      fill..color = colors.primary,
    );
  }

  @override
  bool shouldRepaint(_Displays oldDelegate) => colors != oldDelegate.colors;
}
