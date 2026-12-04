import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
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
///
/// This is the app's ONLY way to put a page on the stack: `push` on a router
/// or context is rejected by the workspace rules (conventions.dart), so the
/// guard below cannot be bypassed.
extension OpenPage on BuildContext {
  /// Pushes [location] with [effect]; the page closes with the same effect
  /// from its back button or Android back. Completes when it is popped, or at
  /// once with null when [location] is the page already on top (see
  /// [RouterOpenPage.openPage]).
  Future<T?> openPage<T extends Object?>(String location, {PageEffect effect = PageEffect.slide, Object? data}) =>
      GoRouter.of(this).openPage<T>(location, effect: effect, data: data);
}

/// The same for code that holds the router rather than a context.
extension RouterOpenPage on GoRouter {
  /// A page that opens the page it is already on would stack a copy, and Back
  /// would then have to be pressed once per copy (a profile linking to its own
  /// profile, a post to itself). It is the same screen, so nothing opens:
  /// completes with null. A different location (another id, another query)
  /// is a different screen and stacks as usual.
  Future<T?> openPage<T extends Object?>(String location, {PageEffect effect = PageEffect.slide, Object? data}) {
    if (isShowing(location)) return Future<T?>.value();
    return push<T>(location, extra: PageOpen(effect: effect, data: data));
  }

  /// Whether [location] is the page on top of the stack: same path and same
  /// query (the order of query parameters does not matter).
  bool isShowing(String location) => sameLocation(topUri, Uri.parse(location));

  /// The location of the page on top. `currentConfiguration.uri` stays at the
  /// location last reached by `go`: a pushed page keeps its own location inside
  /// its [ImperativeRouteMatch], so a push has to be looked for there.
  Uri get topUri {
    final list = routerDelegate.currentConfiguration;
    if (list.matches.isEmpty) return list.uri;
    final top = list.last;
    return top is ImperativeRouteMatch ? top.matches.uri : list.uri;
  }
}

/// Two locations name the same screen when path and query match; a trailing
/// slash, the fragment and the order of query parameters are not part of it.
bool sameLocation(Uri a, Uri b) {
  String path(Uri u) => u.path.length > 1 && u.path.endsWith('/') ? u.path.substring(0, u.path.length - 1) : u.path;
  String query(Uri u) {
    final keys = u.queryParametersAll.keys.toList()..sort();
    return [for (final k in keys) '$k=${(u.queryParametersAll[k]!.toList()..sort()).join(',')}'].join('&');
  }

  return path(a) == path(b) && query(a) == query(b);
}

/// A page with one of the app's transitions (mobile/docs/01-inventory/
/// interactions-and-motion.md). The effect is chosen by the navigation, not
/// the route (`PageOpen`); a plain `go` or a deep link opens with none.
class MeetifyyPage<T> extends Page<T> {
  const MeetifyyPage({required this.effect, required this.child, this.keep, super.key, super.name, super.arguments});

  /// The page for a go_router state: its key, and the effect its push asked for.
  factory MeetifyyPage.of(GoRouterState state, Widget child) => MeetifyyPage(
        key: state.pageKey,
        name: state.name ?? state.path,
        arguments: PageOpen.dataOf(state.extra),
        effect: PageOpen.effectOf(state.extra),
        keep: (state.uri, state.extra),
        child: child,
      );

  /// The page that holds the tabs. Its child carries go_router's live
  /// navigation state, so it is always the newest one.
  factory MeetifyyPage.shell(GoRouterState state, Widget child) => MeetifyyPage(
        key: state.pageKey,
        name: state.name ?? state.path,
        arguments: PageOpen.dataOf(state.extra),
        effect: PageOpen.effectOf(state.extra),
        child: child,
      );

  /// What [child] was built from. go_router builds every page on the stack
  /// again for every navigation; while this stays equal the route keeps the
  /// child it has, so the screens beneath are not rebuilt. Null never keeps.
  final Object? keep;

  final PageEffect effect;
  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => _MeetifyyPageRoute<T>(
        this,
        reduceMotion: MediaQuery.maybeDisableAnimationsOf(context) ?? false,
      );
}

/// The motion of a page nothing is moving.
final ValueNotifier<PageMotion> _still = ValueNotifier(PageMotion.settled);

class _MeetifyyPageRoute<T> extends PageRoute<T> with SteadyRoute<T> {
  _MeetifyyPageRoute(MeetifyyPage<T> page, {required this.reduceMotion}) : super(settings: page);

  final bool reduceMotion;
  MeetifyyPage<T> get _page => settings as MeetifyyPage<T>;
  PageEffect get _effect => _page.effect;

  /// How far this page covers the screen, on its spatial curve: the opening
  /// curve forwards, the closing one reversed, latched for a whole run so a
  /// reversal mid-motion retraces the path (CurvedAnimation's own latch).
  late final CurvedAnimation _progress;

  /// Raw linear route animation (`0 → 1` on open, `1 → 0` on close), passed
  /// alongside [_progress] so opacity, corner bloom and depth scrim evolve at
  /// steady visual velocity instead of collapsing into 3–4 frames on steep
  /// ease-out spatial curves.
  late final Animation<double> _linear;

  /// Whether the run in progress opened or is closing the page (latched the
  /// same way), for the effects whose look differs by direction.
  final ValueNotifier<PageMotion> _motion = ValueNotifier(PageMotion.settled);

  /// Paired chrome coordinator shared between this route's [CentreTop] and the
  /// underlying route's [CentreUnder]: pins `BottomNav` only when both routes
  /// currently display a visible `BottomNav`.
  final CentreNavPair _centrePair = CentreNavPair();

  /// Holds the Dart VM in latency-optimized mode during active transitions so
  /// Frame-0 route inflation does not trigger a mid-flight GC pause.
  PerformanceModeRequestHandle? _perfHandle;

  bool get _isReducedMotion {
    final navContext = navigator?.context;
    if (navContext != null && navContext.mounted) {
      return MediaQuery.maybeDisableAnimationsOf(navContext) ?? reduceMotion;
    }
    return reduceMotion;
  }

  @override
  void install() {
    super.install();
    final raw = controller ?? animation!;
    _linear = raw;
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

  void _syncPerfMode(PageMotion next) {
    if (next == PageMotion.settled) {
      final handle = _perfHandle;
      _perfHandle = null;
      if (handle != null) {
        // Release after the settled/disposal frame finishes presenting so any
        // deferred Dart GC runs quietly after the final frame is on screen.
        SchedulerBinding.instance.addPostFrameCallback((_) => handle.dispose());
      }
    } else if (_perfHandle == null && _effect != PageEffect.none) {
      _perfHandle = SchedulerBinding.instance.requestPerformanceMode(ui.DartPerformanceMode.latency);
    }
  }

  void _latchMotion(AnimationStatus status) {
    final next = switch (status) {
      AnimationStatus.dismissed || AnimationStatus.completed => PageMotion.settled,
      AnimationStatus.forward => _motion.value == PageMotion.settled ? PageMotion.opening : _motion.value,
      AnimationStatus.reverse => _motion.value == PageMotion.settled ? PageMotion.closing : _motion.value,
    };
    if (next == PageMotion.settled) _centrePair.resetLatch();
    _syncPerfMode(next);
    _motion.value = next;
  }

  @override
  void dispose() {
    (controller ?? animation)?.removeStatusListener(_latchMotion);
    _perfHandle?.dispose();
    _perfHandle = null;
    _progress.dispose();
    _motion.dispose();
    _centrePair.dispose();
    _idlePair.dispose();
    super.dispose();
  }

  @override
  bool didPop(T? result) {
    controller?.reverseDuration = reverseTransitionDuration;
    return super.didPop(result);
  }

  @override
  Duration get transitionDuration {
    if (_isReducedMotion) return Duration.zero;
    return switch (_effect) {
      PageEffect.none => Duration.zero,
      PageEffect.slide => Motion.slideOpen,
      PageEffect.centre => Motion.centreOpen,
    };
  }

  @override
  Duration get reverseTransitionDuration {
    if (_isReducedMotion) return Duration.zero;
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

  Object? _keep;
  Widget? _kept;

  Widget get _child {
    final page = _page;
    if (_kept == null || page.keep == null || page.keep != _keep) {
      _keep = page.keep;
      _kept = page.child;
    }
    return _kept!;
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return PageTransitionScope(
      effect: _effect,
      progress: _progress,
      linear: _linear,
      motion: _motion,
      child: CentreTopClaimScope(pair: _centrePair, child: _child),
    );
  }

  /// The page opening or closing over this one, if it moves this one.
  _MeetifyyPageRoute<dynamic>? _over;

  void _setOver(Route<dynamic>? next) =>
      _over = next is _MeetifyyPageRoute && next._effect != PageEffect.none ? next : null;

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    _setOver(nextRoute);
    super.didChangeNext(nextRoute);
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    _setOver(nextRoute);
    super.didPopNext(nextRoute);
  }

  final CentreNavPair _idlePair = CentreNavPair();
  Widget? _moving;
  Widget? _movingPage;
  _MeetifyyPageRoute<dynamic>? _movingOver;

  /// This page's own motion, and around it the motion of being beneath another.
  ///
  /// Both are always there, idle or not. The framework's own way for a page to
  /// move the one beneath (`delegatedTransition`) wraps that page while moving
  /// and unwraps it after. Each time the whole page is taken out of the tree
  /// and put back, and every widget in it that reads a theme, a size or a
  /// provider builds again: 40 to 90 ms on the first frame of every opening
  /// and the last of every closing.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final over = secondaryAnimation.isDismissed ? null : _over;
    // Called on every frame of a motion, and nothing here depends on the frame.
    final page = child is ListenableBuilder ? child.child : null;
    if (page != null && identical(page, _movingPage) && identical(over, _movingOver)) return _moving!;
    _movingPage = page;
    _movingOver = over;

    final own = switch (_effect) {
      PageEffect.none => child,
      PageEffect.slide => SlideTop(progress: _progress, linear: _linear, motion: _motion, child: child),
      PageEffect.centre => CentreTop(
          progress: _progress,
          linear: _linear,
          motion: _motion,
          pair: _centrePair,
          child: child,
        ),
    };
    final slide = over?._effect == PageEffect.slide ? over : null;
    final centre = over?._effect == PageEffect.centre ? over : null;
    return _moving = SlideUnder(
      progress: slide?._progress ?? kAlwaysDismissedAnimation,
      linear: slide?._linear ?? kAlwaysDismissedAnimation,
      motion: slide?._motion ?? _still,
      child: CentreUnder(
        progress: centre?._progress ?? kAlwaysDismissedAnimation,
        linear: centre?._linear ?? kAlwaysDismissedAnimation,
        motion: centre?._motion ?? _still,
        pair: centre?._centrePair ?? _idlePair,
        child: own,
      ),
    );
  }

  @override
  String get debugLabel => '${super.debugLabel}(${_effect.name})';
}
