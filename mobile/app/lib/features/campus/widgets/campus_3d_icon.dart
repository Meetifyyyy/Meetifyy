import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Glossy crimson + cream 3D campus portico icon (`Campus3DIcon.jsx`).
class Campus3DIcon extends StatelessWidget {
  const Campus3DIcon({super.key, this.size = 56});

  final double size;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: Size.square(size),
      painter: const _Campus3DPainter(),
    );
  }
}

class _Campus3DPainter extends CustomPainter {
  const _Campus3DPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 64.0;
    final sy = size.height / 64.0;
    canvas.save();
    canvas.scale(sx, sy);

    // Pediment shadow.
    canvas.drawPath(
      Path()
        ..moveTo(9, 25)
        ..lineTo(32, 10)
        ..lineTo(55, 25)
        ..lineTo(55, 29)
        ..lineTo(9, 29)
        ..close(),
      Paint()..color = const Color(0xFF4F050A),
    );

    // Roof crimson bevel.
    const roofRect = Rect.fromLTWH(8, 7, 48, 20);
    canvas.drawPath(
      Path()
        ..moveTo(32, 7)
        ..lineTo(56, 22)
        ..lineTo(56, 26)
        ..lineTo(8, 26)
        ..lineTo(8, 22)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          roofRect.topLeft,
          roofRect.bottomRight,
          const [Color(0xFFD92D36), Color(0xFF8F0C13), Color(0xFF5D070C)],
          const [0.0, 0.55, 1.0],
        ),
    );

    // Cream tympanum inlay.
    canvas.drawPath(
      Path()
        ..moveTo(32, 12.5)
        ..lineTo(48, 22.5)
        ..lineTo(16, 22.5)
        ..close(),
      Paint()..color = const Color(0xFFFDF2F2),
    );

    // Architrave beam.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(10, 26, 44, 5),
        const Radius.circular(2.5),
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(10, 26),
          const Offset(54, 31),
          const [Color(0xFFF3F4F6), Color(0xFFD1D5DB)],
        ),
    );

    // Three fluted white-marble columns.
    const cols = <double>[15.5, 29.0, 42.5];
    for (final x in cols) {
      final colRect = Rect.fromLTWH(x, 31, 6.0, 19.0);
      canvas.drawRRect(
        RRect.fromRectAndRadius(colRect, const Radius.circular(2)),
        Paint()
          ..shader = ui.Gradient.linear(
            colRect.centerLeft,
            colRect.centerRight,
            const [Color(0xFFFFFFFF), Color(0xFFE5E7EB), Color(0xFFCBD5E1)],
            const [0.0, 0.5, 1.0],
          ),
      );
    }

    // Crimson emblem medallion on pediment crest.
    canvas.drawCircle(
      const Offset(32, 18.8),
      2.6,
      Paint()..color = const Color(0xFF8F0C13),
    );

    // Two stepped base plinths.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(10, 50, 44, 4.5),
        const Radius.circular(2.2),
      ),
      Paint()..color = const Color(0xFFE2E8F0),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(6, 54, 52, 5.5),
        const Radius.circular(2.75),
      ),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(6, 54),
          const Offset(58, 59.5),
          const [Color(0xFF9F121A), Color(0xFF730A10)],
        ),
    );

    // Subtle specular gleam along left roof ridge.
    canvas.drawLine(
      const Offset(12, 20.5),
      const Offset(32, 8.2),
      Paint()
        ..color = rgba(255, 255, 255, 0.45)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _Campus3DPainter oldDelegate) => false;
}
