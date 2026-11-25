import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// A CSS `border: <width> dashed` around a rounded rectangle, drawn as
/// Chromium draws it, so it matches the Capacitor app pixel for pixel: the
/// width is floored to whole device pixels (at least one), and each dash is
/// three widths long with a two-width gap (measured on the I2208: a 1 px
/// border at 2.75x is 2 device px, dashes 6 px, gaps 4 px).
class CssDashedBorder extends CustomPainter {
  const CssDashedBorder({
    required this.color,
    required this.radius,
    required this.devicePixelRatio,
    this.width = 1,
  });

  final Color color;
  final double radius;
  final double devicePixelRatio;

  /// The CSS width, in logical pixels.
  final double width;

  /// The width actually drawn, in logical pixels.
  double get drawnWidth => math.max(1, (width * devicePixelRatio).floorToDouble()) / devicePixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = drawnWidth;
    final paint = Paint()
      ..color = color
      ..strokeWidth = stroke
      ..style = PaintingStyle.stroke;
    // The stroke sits inside the box, as a CSS border does.
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(math.max(0, radius - stroke / 2))));
    final dash = stroke * 3;
    final gap = stroke * 2;
    for (final metric in path.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += dash + gap) {
        canvas.drawPath(metric.extractPath(at, math.min(at + dash, metric.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(CssDashedBorder old) =>
      color != old.color || radius != old.radius || devicePixelRatio != old.devicePixelRatio || width != old.width;
}
