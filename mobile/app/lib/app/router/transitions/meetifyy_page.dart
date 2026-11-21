import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import 'centre_transition.dart';
import 'slide_transition.dart';

/// What a push carries in `GoRouterState.extra`: the motion to open (and
/// later close) with, and optional data for the page (the web's
/// `navigate(to, { state })`).
@immutable
class PageOpen {
  const PageOpen({this.effect = PageEffect.slide, this.data});

  final PageEffect effect;
  final Object? data;

  static PageEffect effectOf(Object? extra) => extra is PageOpen ? extra.effect : PageEffect.none;
  static Object? dataOf(Object? extra) => extra is PageOpen ? extra.data : null;
}

/// Opening pages the way the web's `usePageTransition().open` does.
extension OpenPage on BuildContext {
  /// Pushes [location] with [effect]; the page closes with the same effect
  /// from its back button or Android back. Completes when it is popped.
  Future<T?> openPage<T extends Object?>(String location, {PageEffect effect = PageEffect.slide, Object? data}) =>
      GoRouter.of(this).push<T>(location, extra: PageOpen(effect: effect, data: data));
}

/// A page with one of the app's transitions (mobile/docs/01-inventory/
/// interactions-and-motion.md). The effect is chosen by the navigation, not
/// the route (`PageOpen`); a plain `go` or a deep link opens with none.
class MeetifyyPage<T> extends Page<T> {
  const MeetifyyPage({required this.effect, required this.child, super.key, super.name, super.arguments});

  /// The page for a go_router state: its key, and the effect its push asked for.
  factory MeetifyyPage.of(GoRouterState state, Widget child) => MeetifyyPage(
        key: state.pageKey,
        name: state.name ?? state.path,
        arguments: PageOpen.dataOf(state.extra),
        effect: PageOpen.effectOf(state.extra),
        child: child,
      );

  final PageEffect effect;
  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => _MeetifyyPageRoute<T>(
        this,
        reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      );
}

class _MeetifyyPageRoute<T> extends PageRoute<T> {
  _MeetifyyPageRoute(MeetifyyPage<T> page, {required this.reduceMotion}) : super(settings: page);

  final bool reduceMotion;
  MeetifyyPage<T> get _page => settings as MeetifyyPage<T>;
  PageEffect get _effect => _page.effect;

  /// How far this page covers the screen, on its curve: the opening curve
  /// forwards, the closing one reversed, latched for a whole run so a reversal
  /// mid-motion retraces the path (CurvedAnimation's own latch).
  late final CurvedAnimation _progress;

  /// Whether the run in progress opened or is closing the page (latched the
  /// same way), for the effects whose look differs by direction.
  final ValueNotifier<PageMotion> _motion = ValueNotifier(PageMotion.settled);

  @override
  void install() {
    super.install();
    final raw = controller ?? animation!;
    final (curve, reverse) = switch (_effect) {
      PageEffect.centre => (Motion.centreOpenCurve, Motion.centreCloseCurve.flipped),
      PageEffect.slide || PageEffect.none => (Motion.slideCurve, Motion.slideCurve.flipped),
    };
    _progress = CurvedAnimation(parent: raw, curve: curve, reverseCurve: reverse);
    raw.addStatusListener(_latchMotion);
  }

  @override
  set offstage(bool value) {
    // MeetifyyPage transitions never use Flutter Hero flights. Ignoring
    // HeroController's Frame-0 offstage probe prevents ModalRoute from setting
    // _animationProxy to kAlwaysCompleteAnimation (1.0) on Frame 0 (which
    // otherwise slams SlideUnder/CentreUnder on the visible route beneath to
    // s = 1.0 with full black dim for one frame while hiding the incoming
    // page offstage, causing a 1-frame flicker).
  }

  void _latchMotion(AnimationStatus status) {
    _motion.value = switch (status) {
      AnimationStatus.dismissed || AnimationStatus.completed => PageMotion.settled,
      AnimationStatus.forward => _motion.value == PageMotion.settled ? PageMotion.opening : _motion.value,
      AnimationStatus.reverse => _motion.value == PageMotion.settled ? PageMotion.closing : _motion.value,
    };
  }

  @override
  void dispose() {
    (controller ?? animation)?.removeStatusListener(_latchMotion);
    _progress.dispose();
    _motion.dispose();
    super.dispose();
  }

  @override
  Duration get transitionDuration {
    if (reduceMotion) return Duration.zero;
    return switch (_effect) {
      PageEffect.none => Duration.zero,
      PageEffect.slide => Motion.slideOpen,
      PageEffect.centre => Motion.centreOpen,
    };
  }

  @override
  Duration get reverseTransitionDuration {
    if (reduceMotion) return Duration.zero;
    return switch (_effect) {
      PageEffect.none => Duration.zero,
      PageEffect.slide => Motion.slideClose,
      PageEffect.centre => Motion.centreClose,
    };
  }

  @override
  bool get maintainState => true;

  @override
  bool get opaque => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return PageTransitionScope(
      effect: _effect,
      progress: _progress,
      motion: _motion,
      child: _page.child,
    );
  }

  /// This page's own motion. The page beneath moves through
  /// [delegatedTransition], so the secondary animation is not used here.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return switch (_effect) {
      PageEffect.none => child,
      PageEffect.slide => SlideTop(progress: _progress, child: child),
      PageEffect.centre => CentreTop(progress: _progress, motion: _motion, child: child),
    };
  }

  /// The page beneath, while this one opens or closes over it. A closure per
  /// route instance: the framework applies a received transition only when it
  /// differs from the lower route's own, and two slide pages must still hand
  /// the motion down.
  @override
  late final DelegatedTransitionBuilder? delegatedTransition = switch (_effect) {
    PageEffect.none => null,
    PageEffect.slide => (context, animation, secondaryAnimation, allowSnapshotting, child) =>
        SlideUnder(progress: _progress, child: child ?? const SizedBox.shrink()),
    PageEffect.centre => (context, animation, secondaryAnimation, allowSnapshotting, child) =>
        CentreUnder(progress: _progress, motion: _motion, child: child ?? const SizedBox.shrink()),
  };

  @override
  String get debugLabel => '${super.debugLabel}(${_effect.name})';
}
