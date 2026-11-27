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
/// router): [progress] is how far the page covers the screen on its spatial
/// curve (`0–1`), [linear] is the raw linear controller fraction (`0–1`,
/// defaulting to [progress]), and [motion] whether that is an opening or a
/// closing.
class PageTransitionScope extends InheritedWidget {
  const PageTransitionScope({
    super.key,
    required this.effect,
    required this.progress,
    Animation<double>? linear,
    required this.motion,
    required super.child,
  }) : linear = linear ?? progress;

  final PageEffect effect;
  final Animation<double> progress;

  /// Raw linear route progress (`0 → 1` on open, `1 → 0` on close).
  final Animation<double> linear;
  final ValueListenable<PageMotion> motion;

  static PageTransitionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageTransitionScope>();

  @override
  bool updateShouldNotify(PageTransitionScope oldWidget) =>
      effect != oldWidget.effect ||
      progress != oldWidget.progress ||
      linear != oldWidget.linear ||
      motion != oldWidget.motion;
}

/// CentrePageEffect.java `dissolve`: 1 → 0 along a smoothstep that ends at
/// [end] of the motion.
double centreDissolve(double progress, double end) {
  final t = math.max(0.0, math.min(1.0, progress / end));
  return 1 - t * t * (3 - 2 * t);
}

/// Marks content that leaves faster than its page when the page closes with
/// the centre effect (`PAGE_FADE_EARLY`, e.g. a post's action buttons): it is
/// gone by 0.35 of the linear close motion while the page dissolves by
/// [pageFadeEnd].
///
/// Uses a structurally invariant [FadeTransition] driven directly on the
/// compositing layer (zero widget rebuilds, zero child remounting on
/// `settled → closing`, and zero `OpacityLayer` while opacity is `1.0`).
class FadeEarly extends StatefulWidget {
  const FadeEarly({super.key, required this.child});

  /// The fraction of a centre close by which marked content is gone
  /// (centreTransition.js `earlyFadeEnd`).
  static const double earlyFadeEnd = 0.35;

  /// The fraction by which the closing page is gone (`Motion.centreFadeEnd`).
  static const double pageFadeEnd = Motion.centreFadeEnd;

  final Widget child;

  @override
  State<FadeEarly> createState() => _FadeEarlyState();
}

class _FadeEarlyState extends State<FadeEarly> {
  _FadeEarlyOpacity? _opacity;
  PageTransitionScope? _scope;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = PageTransitionScope.maybeOf(context);
    final activeScope = scope != null && scope.effect == PageEffect.centre ? scope : null;
    if (activeScope?.motion != _scope?.motion || activeScope?.linear != _scope?.linear) {
      _opacity?.dispose();
      _scope = activeScope;
      _opacity = activeScope == null
          ? null
          : _FadeEarlyOpacity(motion: activeScope.motion, linear: activeScope.linear);
    }
  }

  @override
  void dispose() {
    _opacity?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity;
    if (opacity == null) return widget.child;
    return FadeTransition(opacity: opacity, child: widget.child);
  }
}

class _FadeEarlyOpacity extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  _FadeEarlyOpacity({required this.motion, required this.linear}) {
    motion.addListener(_onMotionChanged);
    _syncLinearSubscription();
  }

  final ValueListenable<PageMotion> motion;
  final Animation<double> linear;
  bool _listeningLinear = false;

  void _syncLinearSubscription() {
    final want = motion.value == PageMotion.closing;
    if (want == _listeningLinear) return;
    _listeningLinear = want;
    if (want) {
      linear.addListener(_onTick);
    } else {
      linear.removeListener(_onTick);
    }
  }

  void _onMotionChanged() {
    _syncLinearSubscription();
    notifyListeners();
  }

  void _onTick() => notifyListeners();

  @override
  double get value {
    if (motion.value != PageMotion.closing) return 1.0;
    final closed = (1.0 - linear.value).clamp(0.0, 1.0);
    final page = centreDissolve(closed, FadeEarly.pageFadeEnd);
    final early = centreDissolve(closed, FadeEarly.earlyFadeEnd);
    return page <= 0 ? 0.0 : math.min(1.0, early / page);
  }

  @override
  AnimationStatus get status {
    final v = value;
    if (v >= 1.0) return AnimationStatus.completed;
    if (v <= 0.0) return AnimationStatus.dismissed;
    return AnimationStatus.reverse;
  }

  @override
  void dispose() {
    motion.removeListener(_onMotionChanged);
    if (_listeningLinear) {
      linear.removeListener(_onTick);
      _listeningLinear = false;
    }
    clearListeners();
    clearStatusListeners();
    super.dispose();
  }
}
