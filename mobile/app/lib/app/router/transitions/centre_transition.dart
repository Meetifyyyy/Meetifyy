import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The centre effect (shared/lib/navigation/centreTransition.js +
/// CentrePageEffect.java). With `p` = progress of the run:
///
/// - **opening**: the page left behind grows to 1.1× about the screen centre
///   and dissolves along a smoothstep ending at 0.85, revealing the new page,
///   which does not move;
/// - **closing**: the page closes by shrinking to 0.9× and dissolving the
///   same way, its corners rounding to 20 px over the first quarter, over the
///   live page beneath.
///
/// Native draws the old page's picture over the new page; here the new page
/// is above in the stack. Both pages are opaque, so "old at alpha a over new"
/// and "new at alpha 1 − a over old" give the same pixels.
abstract final class CentreGeometry {
  /// centreTransition.js open `pictureScale`
  static const double openScale = 1.1;

  /// centreTransition.js close `pictureScale`
  static const double closeScale = 0.9;

  /// CentrePageEffect.CORNER_SPAN
  static const double cornerSpan = 0.25;

  /// The old page's alpha while a page opens over it.
  static double openingPictureAlpha(double p) => centreDissolve(p, Motion.centreFadeEnd);

  static double openingPictureScale(double p) => 1 + (openScale - 1) * p;

  static double closingAlpha(double p) => centreDissolve(p, Motion.centreFadeEnd);

  static double closingScale(double p) => 1 + (closeScale - 1) * p;

  /// On-screen corner radius of the closing page.
  static double closingRadius(double p) => Motion.pageCornerRadius * math.min(1.0, p / cornerSpan);
}

/// The page opening or closing with the centre effect.
class CentreTop extends StatefulWidget {
  const CentreTop({super.key, required this.progress, required this.motion, required this.child});

  /// How far the page covers the screen (1 = fully open), on its curve.
  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  @override
  State<CentreTop> createState() => _CentreTopState();
}

class _CentreTopState extends State<CentreTop> {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'centre_top_child');

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.progress, widget.motion]),
      child: KeyedSubtree(
        key: _childKey,
        child: RepaintBoundary(child: widget.child),
      ),
      builder: (context, child) {
        final s = widget.progress.value;
        switch (widget.motion.value) {
          case PageMotion.settled:
            return child!;
          case PageMotion.opening:
            // The new page shows through the dissolving old one.
            final opacity = 1 - CentreGeometry.openingPictureAlpha(s);
            return Opacity(opacity: opacity.clamp(0.0, 1.0), child: child);
          case PageMotion.closing:
            final p = 1 - s;
            final scale = CentreGeometry.closingScale(p);
            final radius = CentreGeometry.closingRadius(p) / scale;
            return Opacity(
              opacity: CentreGeometry.closingAlpha(p).clamp(0.0, 1.0),
              child: Transform.scale(
                scale: scale,
                child: ClipRRect(borderRadius: BorderRadius.circular(radius), child: child),
              ),
            );
        }
      },
    );
  }
}

/// The page beneath: grows while a page opens over it; still while one closes.
class CentreUnder extends StatefulWidget {
  const CentreUnder({super.key, required this.progress, required this.motion, required this.child});

  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;
  final Widget child;

  @override
  State<CentreUnder> createState() => _CentreUnderState();
}

class _CentreUnderState extends State<CentreUnder> {
  final GlobalKey _childKey = GlobalKey(debugLabel: 'centre_under_child');

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.progress, widget.motion]),
      child: KeyedSubtree(
        key: _childKey,
        child: RepaintBoundary(child: widget.child),
      ),
      builder: (context, child) {
        if (widget.motion.value != PageMotion.opening) return child!;
        return Transform.scale(scale: CentreGeometry.openingPictureScale(widget.progress.value), child: child);
      },
    );
  }
}
