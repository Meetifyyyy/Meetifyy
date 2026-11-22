import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../tokens/motion.dart';

/// How a page arrived and leaves (shared/lib/navigation/pageTransition.js):
/// the same effect plays on open and on close.
enum PageEffect {
  /// No motion: tab switches, deep links, plain navigations.
  none,

  /// The default: slides in from the right over the page beneath.
  slide,

  /// Posts, profiles and rows opened "from where they are": the page left
  /// behind grows and dissolves; on close the page shrinks and dissolves.
  centre,
}

/// Whether the motion currently running on a page is its opening or its
/// closing. Latched for a whole run: a back pressed mid-open retraces the
/// opening rather than switching to the closing look (as the native
/// `reverse()` does).
enum PageMotion { settled, opening, closing }

/// Gives a page's content its route's transition (provided by the app's
/// router): [progress] is how far the page covers the screen (0–1, already
/// on its curve), [motion] whether that is an opening or a closing.
class PageTransitionScope extends InheritedWidget {
  const PageTransitionScope({
    super.key,
    required this.effect,
    required this.progress,
    required this.motion,
    required super.child,
  });

  final PageEffect effect;
  final Animation<double> progress;
  final ValueListenable<PageMotion> motion;

  static PageTransitionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageTransitionScope>();

  @override
  bool updateShouldNotify(PageTransitionScope oldWidget) =>
      effect != oldWidget.effect || progress != oldWidget.progress || motion != oldWidget.motion;
}

/// CentrePageEffect.java `dissolve`: 1 → 0 along a smoothstep that ends at
/// [end] of the motion.
double centreDissolve(double progress, double end) {
  final t = math.max(0.0, math.min(1.0, progress / end));
  return 1 - t * t * (3 - 2 * t);
}

/// Marks content that leaves faster than its page when the page closes with
/// the centre effect (`PAGE_FADE_EARLY`, e.g. a post's action buttons): it is
/// gone by 0.35 of the motion while the page dissolves by 0.85.
///
/// The page itself is already at its own opacity, so this applies the ratio
/// that brings the content to the early curve on screen. Unlike the native
/// effect, which faded the element's whole rectangle (page background
/// included), only the element fades; the page behind it follows the page.
class FadeEarly extends StatelessWidget {
  const FadeEarly({super.key, required this.child});

  /// The fraction of a centre close by which marked content is gone
  /// (centreTransition.js `earlyFadeEnd`).
  static const double earlyFadeEnd = 0.35;

  /// The fraction by which the closing page is gone (`Motion.centreFadeEnd`).
  static const double pageFadeEnd = Motion.centreFadeEnd;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = PageTransitionScope.maybeOf(context);
    if (scope == null || scope.effect != PageEffect.centre) return child;
    return ValueListenableBuilder<PageMotion>(
      valueListenable: scope.motion,
      builder: (context, motion, child) {
        if (motion != PageMotion.closing) return child!;
        return AnimatedBuilder(
          animation: scope.progress,
          builder: (context, child) {
            final closed = 1 - scope.progress.value;
            final page = centreDissolve(closed, pageFadeEnd);
            final early = centreDissolve(closed, earlyFadeEnd);
            final ratio = page <= 0 ? 0.0 : math.min(1.0, early / page);
            return Opacity(opacity: ratio, child: child);
          },
          child: child,
        );
      },
      child: child,
    );
  }
}
