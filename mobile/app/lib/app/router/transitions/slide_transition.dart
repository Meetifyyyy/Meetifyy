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
class SlideTop extends StatefulWidget {
  const SlideTop({super.key, required this.progress, required this.child});

  final Animation<double> progress;
  final Widget child;

  @override
  State<SlideTop> createState() => _SlideTopState();
}

class _SlideTopState extends State<SlideTop> {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'slide_top_child');

  @override
  Widget build(BuildContext context) {
    final dark = context.meetifyy.isDark;
    final width = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return AnimatedBuilder(
      animation: widget.progress,
      child: KeyedSubtree(
        key: _childKey,
        child: RepaintBoundary(child: widget.child),
      ),
      builder: (context, cachedChild) {
        final s = widget.progress.value;
        if (s >= 1) return cachedChild!;
        final edge = SlideGeometry.snap(width * (1 - s), dpr);
        final radius = SlideGeometry.cornerRadius(s);
        final clip = edge > 0 && edge < width && radius > 0;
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
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: shadow.clamp(0.0, 1.0),
                      child: const _StaticEdgeShadow(),
                    ),
                  ),
                ),
              ClipRRect(
                borderRadius: BorderRadius.horizontal(left: Radius.circular(clip ? radius : 0)),
                clipBehavior: clip ? Clip.antiAlias : Clip.none,
                child: cachedChild,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The page beneath a sliding page: drifts and dims.
class SlideUnder extends StatefulWidget {
  const SlideUnder({super.key, required this.progress, required this.child});

  final Animation<double> progress;
  final Widget child;

  @override
  State<SlideUnder> createState() => _SlideUnderState();
}

class _SlideUnderState extends State<SlideUnder> {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'slide_under_child');

  @override
  Widget build(BuildContext context) {
    final dark = context.meetifyy.isDark;
    final width = MediaQuery.sizeOf(context).width;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return AnimatedBuilder(
      animation: widget.progress,
      child: KeyedSubtree(
        key: _childKey,
        child: RepaintBoundary(child: widget.child),
      ),
      builder: (context, cachedChild) {
        final s = widget.progress.value.clamp(0.0, 1.0);
        final dx = s <= 0 ? 0.0 : -SlideGeometry.snap(Motion.slideParallax * width * s, dpr);
        final dim = s <= 0 ? 0.0 : SlideGeometry.dimAlpha(s, dark: dark);
        return Transform.translate(
          offset: Offset(dx, 0),
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              cachedChild!,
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

/// Static 16 px left-edge gradient modulated via [Opacity] so no per-frame
/// shader objects are allocated while sliding (`SlidePageEffect`).
class _StaticEdgeShadow extends StatelessWidget {
  const _StaticEdgeShadow();

  static const _stops = [0.0, 0.45, 0.8, 1.0];
  static const _colors = [
    Color(0x00000000),
    Color(0x14000000),
    Color(0x52000000),
    Color(0xFF000000),
  ];

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: _colors, stops: _stops),
      ),
    );
  }
}
