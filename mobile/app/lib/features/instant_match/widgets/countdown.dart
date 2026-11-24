import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Circular accept-window countdown halo (`CountdownHalo` in `Countdown.jsx`).
class CountdownHalo extends StatelessWidget {
  const CountdownHalo({
    super.key,
    required this.progress, // 1.0 -> 0.0
    required this.urgent,
    required this.waiting,
    required this.child,
    this.size = 132,
  });

  final double progress;
  final bool urgent;
  final bool waiting;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final ringColor = waiting
        ? const Color(0xFF34D399)
        : (urgent ? const Color(0xFFFB7185) : const Color(0xFFFDE047));
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _RingPainter(
                progress: progress.clamp(0.0, 1.0),
                color: ringColor,
                trackColor: const Color.fromRGBO(255, 255, 255, 0.22),
                strokeWidth: 4.5,
              ),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

/// Numeric seconds pill (`CountdownPill` in `Countdown.jsx`).
class CountdownPill extends StatelessWidget {
  const CountdownPill({
    super.key,
    required this.secondsLeft,
    required this.urgent,
  });

  final int secondsLeft;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: urgent
            ? const Color.fromRGBO(225, 29, 72, 0.14)
            : colors.bgSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: urgent ? const Color(0xFFFB7185) : colors.borderLight,
        ),
      ),
      child: Text(
        '${secondsLeft}s',
        style: MeetifyyFonts.interStyle(
          size: 12.5,
          weight: FontWeight.w700,
          color: urgent ? const Color(0xFFE11D48) : colors.textMain,
        ),
      ),
    );
  }
}

/// 24h depleting countdown ring drawn around the matched FAB.
class FabCountdownRing extends StatelessWidget {
  const FabCountdownRing({
    super.key,
    required this.progress,
    this.color = const Color(0xFF2563EB),
  });

  final double progress;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RingPainter(
        progress: progress.clamp(0.0, 1.0),
        color: color,
        trackColor: color.withValues(alpha: 0.20),
        strokeWidth: 3.0,
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.progress,
    required this.color,
    required this.trackColor,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final Color trackColor;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );
    if (progress > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.trackColor != trackColor ||
      old.strokeWidth != strokeWidth;
}
