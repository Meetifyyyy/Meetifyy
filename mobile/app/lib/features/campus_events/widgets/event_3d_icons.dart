import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// Glossy 3D tear-off calendar icon (`Event3DIcons.jsx` `Calendar3DIcon`).
class Calendar3DIcon extends StatelessWidget {
  const Calendar3DIcon({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _Calendar3DPainter(),
    );
  }
}

/// Glossy 3D clock face icon (`Clock3DIcon`).
class Clock3DIcon extends StatelessWidget {
  const Clock3DIcon({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _Clock3DPainter(),
    );
  }
}

/// Glossy 3D venue pin icon (`Venue3DIcon`).
class Venue3DIcon extends StatelessWidget {
  const Venue3DIcon({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _Venue3DPainter(),
    );
  }
}

/// Glossy 3D organizer portrait silhouette icon (`Organizer3DIcon`).
class Organizer3DIcon extends StatelessWidget {
  const Organizer3DIcon({super.key, this.size = 28});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _Organizer3DPainter(),
    );
  }
}

class _Calendar3DPainter extends CustomPainter {
  const _Calendar3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32.0, size.height / 32.0);

    // Card base.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(3, 5, 26, 24),
        const Radius.circular(6),
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(3, 5),
          const Offset(29, 29),
          const [Color(0xFFFFFFFF), Color(0xFFE2E8F0)],
        ),
    );
    // Crimson top header strip.
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Rect.fromLTWH(3, 5, 26, 8.5),
        topLeft: const Radius.circular(6),
        topRight: const Radius.circular(6),
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(3, 5),
          const Offset(29, 13.5),
          const [Color(0xFFE11D48), Color(0xFF9F1239)],
        ),
    );
    // Silver rings.
    final ringPaint = Paint()..color = const Color(0xFF94A3B8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(9, 2.5, 3, 5),
        const Radius.circular(1.5),
      ),
      ringPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(20, 2.5, 3, 5),
        const Radius.circular(1.5),
      ),
      ringPaint,
    );
    // Calendar date tiles.
    final dotPaint = Paint()..color = const Color(0xFF94A3B8);
    for (final y in const <double>[17.0, 22.5]) {
      for (final x in const <double>[8.0, 14.5, 21.0]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, 3.2, 3.2),
            const Radius.circular(0.9),
          ),
          (x == 14.5 && y == 17.0)
              ? (Paint()..color = const Color(0xFF8F0C13))
              : dotPaint,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Calendar3DPainter oldDelegate) => false;
}

class _Clock3DPainter extends CustomPainter {
  const _Clock3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32.0, size.height / 32.0);

    canvas.drawCircle(
      const Offset(16, 16),
      13,
      Paint()
        ..shader = ui.Gradient.radial(
          const Offset(12, 10),
          16,
          const [Color(0xFF60A5FA), Color(0xFF2563EB)],
        ),
    );
    canvas.drawCircle(
      const Offset(16, 16),
      10,
      Paint()..color = const Color(0xFFF8FAFC),
    );
    final handPaint = Paint()
      ..color = const Color(0xFF1E293B)
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(16, 16), const Offset(16, 10), handPaint);
    canvas.drawLine(const Offset(16, 16), const Offset(20.5, 18.5), handPaint);
    canvas.drawCircle(
      const Offset(16, 16),
      1.8,
      Paint()..color = const Color(0xFF2563EB),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Clock3DPainter oldDelegate) => false;
}

class _Venue3DPainter extends CustomPainter {
  const _Venue3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32.0, size.height / 32.0);

    // Shadow oval.
    canvas.drawOval(
      const Rect.fromLTWH(9, 26, 14, 3.2),
      Paint()..color = const Color.fromRGBO(15, 23, 42, 0.16),
    );
    // Pin body.
    final pinPath = Path()
      ..moveTo(16, 27.5)
      ..cubicTo(16, 27.5, 25, 19.2, 25, 12.5)
      ..arcToPoint(
        const Offset(7, 12.5),
        radius: const Radius.circular(9),
        clockwise: false,
      )
      ..cubicTo(7, 19.2, 16, 27.5, 16, 27.5)
      ..close();
    canvas.drawPath(
      pinPath,
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(7, 3.5),
          const Offset(25, 27.5),
          const [Color(0xFFFB7185), Color(0xFFE11D48), Color(0xFF9F1239)],
          const [0.0, 0.55, 1.0],
        ),
    );
    canvas.drawCircle(
      const Offset(16, 12.5),
      4,
      Paint()..color = const Color(0xFFFFFFFF),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Venue3DPainter oldDelegate) => false;
}

class _Organizer3DPainter extends CustomPainter {
  const _Organizer3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 32.0, size.height / 32.0);

    final badgePaint = Paint()
      ..shader = ui.Gradient.linear(
        const Offset(4, 4),
        const Offset(28, 28),
        const [Color(0xFFA78BFA), Color(0xFF7C3AED)],
      );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(4, 4, 24, 24),
        const Radius.circular(8),
      ),
      badgePaint,
    );
    final whitePaint = Paint()..color = const Color(0xFFFFFFFF);
    canvas.drawCircle(const Offset(16, 12.5), 4.2, whitePaint);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Rect.fromLTWH(8.5, 18.2, 15, 6.2),
        topLeft: const Radius.circular(7),
        topRight: const Radius.circular(7),
        bottomLeft: const Radius.circular(3),
        bottomRight: const Radius.circular(3),
      ),
      whitePaint,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Organizer3DPainter oldDelegate) => false;
}
