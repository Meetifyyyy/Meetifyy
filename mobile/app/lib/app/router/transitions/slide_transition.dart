import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The slide effect (shared/lib/navigation/slideTransition.js +
/// SlidePageEffect.java), with `s` = how far the top page covers the screen:
///
/// - the top page's left edge is at `width × (1 − s)`;
/// - its two left corners are rounded by `20 × min(1, (1 − s) / 0.25)` while
///   the edge is on screen, settling square over the last quarter;
/// - a 16 px shadow lies left of that edge, fading in over the first 30 %;
/// - the page beneath drifts left by `0.3 × width × s` under a black wash of
///   `dim × s` (0.14 light / 0.32 dark).
///
/// Offsets are snapped to device pixels, as the native effect rounds them.
abstract final class SlideGeometry {
  /// SlidePageEffect.CORNER_SETTLE_SPAN
  static const double cornerSettleSpan = 0.25;

  /// SlidePageEffect.SHADOW_FADE_SPAN
  static const double shadowFadeSpan = 0.3;

  static double cornerRadius(double s) => Motion.pageCornerRadius * math.min(1.0, (1 - s) / cornerSettleSpan);

  static double shadowAlpha(double s, {required bool dark}) =>
      (dark ? Motion.slideShadowAlphaDark : Motion.slideShadowAlphaLight) * math.min(1.0, s / shadowFadeSpan);

  static double dimAlpha(double s, {required bool dark}) =>
      (dark ? Motion.slideDimDark : Motion.slideDimLight) * s;

  static double snap(double value, double devicePixelRatio) =>
      (value * devicePixelRatio).roundToDouble() / devicePixelRatio;
}

/// The page sliding in (opening) or out (closing).
class SlideTop extends StatelessWidget {
  const SlideTop({super.key, required this.progress, required this.child});

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = context.meetifyy.isDark;
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) {
        final s = progress.value;
        if (s >= 1) return child!;
        final width = MediaQuery.sizeOf(context).width;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final edge = SlideGeometry.snap(width * (1 - s), dpr);
        final radius = edge > 0 && edge < width ? SlideGeometry.cornerRadius(s) : 0.0;
        final shadow = SlideGeometry.shadowAlpha(s, dark: dark);
        return Transform.translate(
          offset: Offset(edge, 0),
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.passthrough,
            children: [
              if (shadow > 0 && edge > 0)
                Positioned(
                  left: -Motion.slideShadowWidth,
                  top: 0,
                  bottom: 0,
                  width: Motion.slideShadowWidth,
                  child: IgnorePointer(child: CustomPaint(painter: _EdgeShadowPainter(shadow))),
                ),
              if (radius > 0)
                ClipRRect(
                  borderRadius: BorderRadius.horizontal(left: Radius.circular(radius)),
                  child: child,
                )
              else
                child!,
            ],
          ),
        );
      },
    );
  }
}

/// The page beneath a sliding page: drifts and dims.
class SlideUnder extends StatelessWidget {
  const SlideUnder({super.key, required this.progress, required this.child});

  final Animation<double> progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = context.meetifyy.isDark;
    return AnimatedBuilder(
      animation: progress,
      child: child,
      builder: (context, child) {
        final s = progress.value;
        if (s <= 0) return child!;
        final width = MediaQuery.sizeOf(context).width;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final dx = -SlideGeometry.snap(Motion.slideParallax * width * s, dpr);
        final dim = SlideGeometry.dimAlpha(s, dark: dark);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              child!,
              if (dim > 0)
                Positioned.fill(
                  child: IgnorePointer(child: ColoredBox(color: Color.fromRGBO(0, 0, 0, dim))),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// The 16 px shadow to the left of the sliding page's edge: transparent →
/// black through stops 0 / 0.45 / 0.8 / 1 (alphas 0, 0x14, 0x52, 0xFF), all
/// scaled by the shadow's alpha (SlidePageEffect's shader with `setAlpha`).
class _EdgeShadowPainter extends CustomPainter {
  _EdgeShadowPainter(this.alpha);

  final double alpha;

  static const _stops = [0.0, 0.45, 0.8, 1.0];
  static const _alphas = [0x00, 0x14, 0x52, 0xFF];

  @override
  void paint(Canvas canvas, Size size) {
    final colors = [for (final a in _alphas) Color.fromARGB((a * alpha).round(), 0, 0, 0)];
    final paint = Paint()
      ..shader = LinearGradient(colors: colors, stops: _stops).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, paint);
  }

  @override
  bool shouldRepaint(_EdgeShadowPainter old) => old.alpha != alpha;
}
