import 'package:material_ui/material_ui.dart';

import 'device.dart';

/// Harbor illustration for the first connection and online hosts.
class DeviceSeascape extends StatelessWidget {
  const DeviceSeascape({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _HarborPainter(Theme.of(context).brightness == Brightness.dark),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

/// Platform-themed cover art for offline device cards, matching the main library aesthetic.
class DevicePlatformCover extends StatelessWidget {
  const DevicePlatformCover({required this.os, super.key});

  final DeviceOs os;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        painter: _PlatformCoverPainter(
          os,
          Theme.of(context).brightness == Brightness.dark,
        ),
        child: const SizedBox.expand(),
      ),
    ),
  );
}

class _PlatformCoverPainter extends CustomPainter {
  const _PlatformCoverPainter(this.os, this.dark);

  final DeviceOs os;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.scale(size.width / 300, size.height / 160);
    switch (os) {
      case DeviceOs.windows:
        _paintWindows(canvas);
      case DeviceOs.macos:
        _paintMacOs(canvas);
      case DeviceOs.linux:
        _paintLinux(canvas);
      case DeviceOs.android:
        _paintAndroid(canvas);
      case DeviceOs.unknown:
        _paintGeneric(canvas);
    }
    if (dark) {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 300, 160),
        Paint()..color = const Color(0x5c0a1a33),
      );
    }
    canvas.restore();
  }

  void _paintGradient(Canvas canvas, List<Color> colors, Alignment begin, Alignment end) {
    final paint = Paint()
      ..shader = LinearGradient(
        begin: begin,
        end: end,
        colors: colors,
      ).createShader(const Rect.fromLTWH(0, 0, 300, 160));
    canvas.drawRect(const Rect.fromLTWH(0, 0, 300, 160), paint);
  }

  void _paintWindows(Canvas canvas) {
    _paintGradient(
      canvas,
      const [Color(0xff5ec6f2), Color(0xff4295e8), Color(0xff2c63cf)],
      Alignment.bottomLeft,
      Alignment.topRight,
    );
    // Subtle diagonal light rays.
    final ray = Paint()..color = const Color(0x18ffffff);
    canvas.drawPath(
      Path()
        ..moveTo(95, 0)
        ..lineTo(205, 0)
        ..lineTo(270, 160)
        ..lineTo(145, 160)
        ..close(),
      ray,
    );
    // Perspective four-pane Windows emblem on the right side.
    final pane = Paint()..color = const Color(0x46ffffff);
    canvas.drawPath(
      Path()
        ..moveTo(165, 42)
        ..lineTo(204, 36)
        ..lineTo(204, 76)
        ..lineTo(165, 76)
        ..close(),
      pane,
    );
    canvas.drawPath(
      Path()
        ..moveTo(210, 35)
        ..lineTo(256, 28)
        ..lineTo(256, 76)
        ..lineTo(210, 76)
        ..close(),
      pane,
    );
    canvas.drawPath(
      Path()
        ..moveTo(165, 82)
        ..lineTo(204, 82)
        ..lineTo(204, 122)
        ..lineTo(165, 116)
        ..close(),
      pane,
    );
    canvas.drawPath(
      Path()
        ..moveTo(210, 82)
        ..lineTo(256, 82)
        ..lineTo(256, 130)
        ..lineTo(210, 123)
        ..close(),
      pane,
    );
  }

  void _paintMacOs(Canvas canvas) {
    // Crisp alpine lake and mountain scene.
    _paintGradient(
      canvas,
      const [Color(0xffb8dbe8), Color(0xffdceef3)],
      Alignment.topCenter,
      Alignment.bottomCenter,
    );
    final brush = Paint();
    canvas.drawPath(
      Path()
        ..moveTo(0, 88)
        ..lineTo(62, 52)
        ..lineTo(128, 72)
        ..lineTo(198, 42)
        ..lineTo(260, 68)
        ..lineTo(300, 56)
        ..lineTo(300, 102)
        ..lineTo(0, 102)
        ..close(),
      brush..color = const Color(0xff84aeb9),
    );
    canvas.drawPath(
      Path()
        ..moveTo(0, 96)
        ..lineTo(48, 74)
        ..lineTo(106, 88)
        ..lineTo(175, 62)
        ..lineTo(240, 84)
        ..lineTo(300, 72)
        ..lineTo(300, 102)
        ..lineTo(0, 102)
        ..close(),
      brush..color = const Color(0xff527d87),
    );
    // Lake water.
    final water = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xff92c6ce), Color(0xff4c91a3)],
      ).createShader(const Rect.fromLTWH(0, 96, 300, 64));
    canvas.drawRect(const Rect.fromLTWH(0, 96, 300, 64), water);
    // Smooth lakeside stones.
    canvas.drawOval(
      const Rect.fromLTWH(56, 108, 44, 24),
      brush..color = const Color(0xffcad4cf),
    );
    canvas.drawOval(
      const Rect.fromLTWH(130, 118, 56, 28),
      brush..color = const Color(0xffaab9b5),
    );
    canvas.drawOval(
      const Rect.fromLTWH(196, 106, 34, 18),
      brush..color = const Color(0xffd7dfd9),
    );
  }

  void _paintLinux(Canvas canvas) {
    _paintGradient(
      canvas,
      const [Color(0xff233447), Color(0xff2c5d6f), Color(0xff4ca3a0)],
      Alignment.topLeft,
      Alignment.bottomRight,
    );
    final brush = Paint();
    canvas.drawPath(
      Path()
        ..moveTo(0, 125)
        ..lineTo(75, 82)
        ..lineTo(148, 108)
        ..lineTo(222, 66)
        ..lineTo(300, 98)
        ..lineTo(300, 160)
        ..lineTo(0, 160)
        ..close(),
      brush..color = const Color(0x4012202b),
    );
    // Terminal prompt badge.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(168, 42, 86, 62),
        const Radius.circular(10),
      ),
      brush..color = const Color(0x45ffffff),
    );
    final linePaint = Paint()
      ..color = const Color(0xbbffffff)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    canvas.drawPath(
      Path()
        ..moveTo(186, 62)
        ..lineTo(198, 72)
        ..lineTo(186, 82),
      linePaint,
    );
    canvas.drawLine(const Offset(206, 82), const Offset(228, 82), linePaint);
  }

  void _paintAndroid(Canvas canvas) {
    _paintGradient(
      canvas,
      const [Color(0xff3e6496), Color(0xff679de0), Color(0xff92c8f7)],
      Alignment.topLeft,
      Alignment.bottomRight,
    );
    final brush = Paint();
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(106, 18, 88, 124),
        const Radius.circular(14),
      ),
      brush..color = const Color(0x5018294a),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(113, 25, 74, 110),
        const Radius.circular(9),
      ),
      brush..color = const Color(0x70ffffff),
    );
  }

  void _paintGeneric(Canvas canvas) {
    _paintGradient(
      canvas,
      const [Color(0xff53cce1), Color(0xff4d9cdb), Color(0xff455fb0)],
      Alignment.bottomLeft,
      Alignment.topRight,
    );
    final brush = Paint()
      ..color = const Color(0x55ffffff)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(160, 42, 88, 58),
        const Radius.circular(8),
      ),
      brush,
    );
    canvas.drawLine(const Offset(204, 100), const Offset(204, 118), brush);
    canvas.drawLine(const Offset(182, 118), const Offset(226, 118), brush);
  }

  @override
  bool shouldRepaint(_PlatformCoverPainter oldDelegate) =>
      oldDelegate.os != os || oldDelegate.dark != dark;
}

class _HarborPainter extends CustomPainter {
  const _HarborPainter(this.dark);

  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // Stretch the terrain to fill the panel, but keep the lighthouse upright.
    canvas.save();
    canvas.scale(size.width / 600, size.height / 320);
    final brush = Paint();
    void polygon(int color, List<double> xy) {
      final path = Path()..moveTo(xy[0], xy[1]);
      for (var i = 2; i < xy.length; i += 2) {
        path.lineTo(xy[i], xy[i + 1]);
      }
      canvas.drawPath(path..close(), brush..color = Color(color));
    }

    void box(int color, double x, double y, double w, double h) {
      canvas.drawRect(Rect.fromLTWH(x, y, w, h), brush..color = Color(color));
    }

    void gradient(Rect area, List<Color> colors) {
      brush.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: colors,
      ).createShader(area);
      canvas.drawRect(area, brush..color = const Color(0xffffffff));
      brush.shader = null;
    }

    gradient(const Rect.fromLTWH(0, 0, 600, 207), const [
      Color(0xff96d7e7),
      Color(0xffd2ecee),
      Color(0xffeef8f3),
    ]);
    // Long wisps leave negative space around the lantern and the mountains.
    polygon(0xf0ffffff, const [113, 32, 130, 16, 137, 0, 148, 0, 134, 17]);
    polygon(0xeaffffff, const [184, 55, 233, 34, 291, 0, 308, 0, 247, 35]);
    polygon(0xddffffff, const [319, 55, 347, 39, 382, 26, 371, 37]);
    polygon(0xccffffff, const [341, 89, 376, 76, 411, 76, 447, 61, 430, 77]);
    polygon(0xeaffffff, const [482, 54, 525, 40, 557, 22, 543, 36, 519, 43]);
    polygon(0xd8ffffff, const [558, 91, 600, 77, 600, 86]);
    polygon(0xc4ffffff, const [94, 156, 126, 151, 144, 142, 167, 151, 184, 153]);
    polygon(0xff9cc7c7, const [
      0,
      188,
      47,
      170,
      76,
      173,
      116,
      150,
      162,
      170,
      205,
      152,
      236,
      151,
      304,
      111,
      344,
      143,
      380,
      139,
      445,
      171,
      600,
      180,
      600,
      207,
      0,
      207,
    ]);
    polygon(0xffc4ddda, const [239, 151, 304, 111, 276, 144, 258, 145]);
    polygon(0xff53abad, const [
      140,
      199,
      213,
      177,
      270,
      178,
      325,
      151,
      357,
      154,
      419,
      109,
      464,
      154,
      530,
      178,
      600,
      173,
      600,
      207,
      140,
      207,
    ]);
    polygon(0xff238e98, const [
      342,
      168,
      419,
      109,
      396,
      140,
      400,
      147,
      372,
      157,
    ]);
    polygon(0xff44989d, const [
      0,
      198,
      63,
      190,
      91,
      177,
      126,
      183,
      147,
      194,
      209,
      200,
      252,
      193,
      319,
      195,
      372,
      176,
      411,
      181,
      458,
      161,
      492,
      175,
      540,
      177,
      600,
      155,
      600,
      207,
      0,
      207,
    ]);
    gradient(const Rect.fromLTWH(0, 201, 600, 119), const [
      Color(0xffb6e3e2),
      Color(0xff69bdc9),
      Color(0xff378aa1),
    ]);
    polygon(0xffd5ece2, const [
      0,
      204,
      156,
      202,
      220,
      207,
      134,
      206,
      93,
      209,
      0,
      207,
    ]);
    polygon(0xff8dc6c3, const [
      224,
      213,
      370,
      202,
      523,
      202,
      443,
      208,
      361,
      208,
      296,
      215,
    ]);
    polygon(0x3976b9c2, const [112, 204, 186, 204, 360, 275, 219, 262]);
    polygon(0x50dcf7ef, const [260, 268, 414, 204, 477, 203, 343, 277]);
    polygon(0xc1e6f5ed, const [
      0, 264, 53, 257, 160, 247, 278, 247, 359, 241,
      313, 250, 171, 254, 63, 264, 0, 276,
    ]);
    polygon(0x9cdbefec, const [0, 295, 119, 276, 209, 272, 181, 278, 108, 283, 0, 308]);
    for (var i = 0; i < 38; i++) {
      final x = ((i * 137 + 17) % 599).toDouble();
      final y = (212 + (i * 29) % 92).toDouble();
      final length = (7 + (i * 13) % 42).toDouble();
      polygon(0x9ad5eee5, [
        x,
        y,
        x + length,
        y - 1,
        x + length * .75,
        y + 1,
        x + 2,
        y + 1,
      ]);
    }
    // A cutter in the bay, with a broken reflection under the hull.
    polygon(0xff457982, const [66, 244, 107, 244, 100, 250, 73, 249]);
    box(0xff526d72, 90, 197, 1.6, 48);
    polygon(0xffee5573, const [88, 183, 87, 241, 71, 241]);
    polygon(0xfffff9e8, const [88, 189, 89, 241, 105, 241]);
    polygon(0x9875a6a7, const [72, 253, 103, 252, 98, 254, 78, 255]);
    // The headland is built from three overlapping planes of rock.
    polygon(0xff82b3a7, const [
      204,
      320,
      274,
      293,
      327,
      285,
      366,
      268,
      428,
      261,
      457,
      244,
      512,
      228,
      600,
      224,
      600,
      320,
    ]);
    polygon(0xff518e8b, const [
      212,
      320,
      317,
      300,
      346,
      286,
      407,
      279,
      433,
      265,
      477,
      263,
      508,
      244,
      600,
      236,
      600,
      320,
    ]);
    polygon(0xff315f69, const [
      313,
      320,
      390,
      300,
      443,
      293,
      464,
      281,
      503,
      277,
      554,
      251,
      600,
      248,
      600,
      320,
    ]);
    polygon(0xff93b8a9, const [355, 290, 392, 275, 427, 273, 411, 279]);
    polygon(0xffb0c3ac, const [
      452,
      251,
      481,
      235,
      545,
      226,
      583,
      229,
      535,
      234,
      512,
      243,
    ]);
    if (dark) {
      gradient(const Rect.fromLTWH(0, 0, 600, 320), const [
        Color(0xf0061638),
        Color(0xa6123764),
        Color(0xb3061431),
      ]);
      brush.color = const Color(0xcce1f3ff);
      for (var i = 0; i < 32; i++) {
        final x = ((i * 167 + 13) % 600).toDouble();
        final y = ((i * 59 + 7) % 105).toDouble();
        canvas.drawCircle(Offset(x, y), i.isEven ? .8 : 1.3, brush);
      }
    }
    // Paint the lantern and tower above the outer edge of the headland.
    canvas.save();
    canvas.translate(490, 231);
    canvas.scale((size.height * 600 / (size.width * 320)).clamp(.45, 1.2), 1.04);
    canvas.translate(-518, -231);
    if (dark) {
      const glow = Rect.fromLTWH(456, 4, 124, 124);
      brush.shader = const RadialGradient(
        colors: [Color(0xd0ffdb88), Color(0x00ffdb88)],
      ).createShader(glow);
      canvas.drawRect(glow, brush);
      brush.shader = null;
      box(0xffffecac, 503, 57, 30, 19);
    } else {
      gradient(const Rect.fromLTWH(503, 57, 30, 19), const [
        Color(0xfff7fbf4),
        Color(0xff9cc3c5),
      ]);
    }
    polygon(0xfffcf2e8, const [505, 76, 531, 76, 547, 231, 489, 231]);
    polygon(0xfff2637c, const [504, 81, 532, 81, 535, 111, 501, 111]);
    polygon(0xffef5876, const [500, 128, 537, 128, 540, 158, 497, 158]);
    polygon(0xffe94e70, const [495, 176, 542, 176, 545, 208, 492, 208]);
    polygon(0x28506d78, const [523, 76, 531, 76, 547, 231, 529, 231]);
    box(0xffcad8d6, 504, 60, 2, 15);
    box(0xffbad1d0, 519, 60, 1.5, 15);
    box(0xffb8c9c8, 530, 60, 2, 15);
    polygon(0xffef6a82, const [500, 59, 518, 45, 536, 59]);
    box(0xffde5c72, 500, 58, 36, 3);
    polygon(0xffc4d0ce, const [488, 227, 548, 227, 552, 234, 484, 234]);
    polygon(0xffd94465, const [488, 232, 549, 232, 552, 237, 484, 237]);
    canvas.restore();
    for (final (x, y) in const [(343.0, 82.0), (358.0, 76.0), (372.0, 79.0)]) {
      final bird = Path()
        ..moveTo(x - 5, y - 2)
        ..quadraticBezierTo(x - 1, y - 2, x, y + 1)
        ..quadraticBezierTo(x + 2, y - 3, x + 6, y - 4)
        ..quadraticBezierTo(x + 2, y - 1, x, y + 3)
        ..close();
      canvas.drawPath(bird, brush..color = const Color(0xff517f8a));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HarborPainter oldDelegate) => oldDelegate.dark != dark;
}
