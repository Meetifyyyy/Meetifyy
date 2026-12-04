import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Pure geometry for the centre-zoom page transition (opening into and closing
/// out of posts, profiles, communities, and detail rows).
///
/// Spatial scale is driven by curved progress (`s` on open `0 → 1`, `p = 1 - s`
/// on close `0 → 1`) while opacity, corner bloom and depth scrim are driven by
/// linear elapsed time (`t` on open `0 → 1`, `u = 1 - t` on close `0 → 1`).
/// Decoupling the two prevents steep ease-out curves from compressing fades
/// into 3–4 frames or snapping corners in a single frame:
///
/// - **opening**:
///   - the outgoing page beneath ([CentreUnder]) captures a single GPU texture
///     on Frame 0 (while [CentreTop] paints 0 pixels at `alpha == 0`) via
///     [SnapshotWidget] (`SnapshotMode.permissive`, `FilterQuality.low`) and
///     gently grows (`1.0 → 1.05` full-screen, `1.0 → 1.04` shared-nav) under a
///     subtle linear depth scrim (always `>= 1.0`, so no window edges peek);
///   - the incoming page ([CentreTop]) stays live inside a [RepaintBoundary] so
///     Frame-0 hydration and images never freeze, rising smoothly
///     (`0.95 → 1.0` full-screen, `0.96 → 1.0` shared-nav) while dissolving in
///     over linear `t ∈ [0.0, 0.50]` (~140 ms, ≤ 0.16 alpha/frame at 60 Hz),
///     dropping its `OpacityLayer` for the entire second half of the open.
/// - **closing**:
///   - the closing page ([CentreTop]) captures a single GPU texture on Frame 0
///     (while [CentreUnder] is 100% occluded and skipped), shrinking
///     (`1.0 → 0.93` full-screen, `1.0 → 0.95` shared-nav) with analytic
///     anti-aliased rounded corners (`0 → 20` over linear `u ∈ [0.0, 0.38]` in
///     full-screen mode; `0` in shared-nav mode so no card corners collide with
///     the flat stationary `BottomNav`) and dissolving over linear
///     `u ∈ [0.0, 0.72]` (~173 ms) in one textured draw call (zero stencil
///     passes, zero offscreen `saveLayer`s in full-screen mode);
///   - the revealed page beneath ([CentreUnder]) stays live inside a
///     [RepaintBoundary] so mutated state (likes, follows, deletions) is
///     immediately current as it settles (`1.04 → 1.0` / `1.03 → 1.0`).
abstract final class CentreGeometry {
  /// Full-screen incoming top page starting scale on open (`0.95 → 1.0`).
  static const double openEnterScale = 0.95;

  /// Shared-nav incoming content starting scale on open (`0.96 → 1.0`).
  static const double sharedOpenEnterScale = 0.96;

  /// Fraction of linear open time by which incoming page reaches full opacity.
  static const double openEnterFadeEnd = 0.50;

  /// Full-screen outgoing underlying page end scale on open (`1.0 → 1.05`).
  static const double openUnderScale = 1.05;

  /// Shared-nav outgoing underlying content end scale on open (`1.0 → 1.04`).
  static const double sharedOpenUnderScale = 1.04;

  /// Full-screen underlying page starting scale on close (`1.04 → 1.0`).
  static const double closeUnderScale = 1.04;

  /// Shared-nav underlying content starting scale on close (`1.03 → 1.0`).
  static const double sharedCloseUnderScale = 1.03;

  /// Full-screen closing top page end scale (`1.0 → 0.93`).
  static const double closeScale = 0.93;

  /// Shared-nav closing content end scale (`1.0 → 0.95`).
  static const double sharedCloseScale = 0.95;

  /// Fraction of linear close time over which corners bloom to full radius.
  static const double cornerSpan = 0.38;

  /// Fraction of linear open time over which the depth scrim builds to full.
  static const double openScrimEnd = 0.55;

  /// Fraction of linear close time over which the depth scrim clears.
  static const double closeScrimEnd = 0.80;

  /// Maximum depth scrim opacity over the underlying page while opening.
  static const double openScrimLight = 0.08;
  static const double openScrimDark = 0.22;

  /// Maximum depth scrim opacity over the underlying page while closing.
  static const double closeScrimLight = 0.06;
  static const double closeScrimDark = 0.18;

  static double openingEnterScale(double s, {bool sharedNav = false}) {
    final start = sharedNav ? sharedOpenEnterScale : openEnterScale;
    final t = s.clamp(0.0, 1.0);
    return start + (1.0 - start) * t;
  }

  /// Evaluates incoming fade on linear open fraction `t` (`0 → 1`).
  static double openingEnterAlpha(double t) =>
      (1.0 - centreDissolve(t.clamp(0.0, 1.0), openEnterFadeEnd)).clamp(0.0, 1.0);

  static double openingPictureScale(double s, {bool sharedNav = false}) {
    final end = sharedNav ? sharedOpenUnderScale : openUnderScale;
    return 1.0 + (end - 1.0) * s.clamp(0.0, 1.0);
  }

  /// Evaluates opening depth scrim on linear open fraction `t` (`0 → 1`).
  static double openingScrimAlpha(double t, {required bool dark}) {
    final f = (t.clamp(0.0, 1.0) / openScrimEnd).clamp(0.0, 1.0);
    return (dark ? openScrimDark : openScrimLight) * f;
  }

  /// Evaluates closing fade on linear close elapsed fraction `u = 1 - t` (`0 → 1`).
  static double closingAlpha(double u) =>
      centreDissolve(u.clamp(0.0, 1.0), Motion.centreFadeEnd);

  static double closingScale(double p, {bool sharedNav = false}) {
    final end = sharedNav ? sharedCloseScale : closeScale;
    return 1.0 + (end - 1.0) * p.clamp(0.0, 1.0);
  }

  /// Evaluates closing corner bloom on linear close elapsed fraction `u` (`0 → 1`).
  /// Returns `0` in [sharedNav] mode so shrunk content edges never collide with
  /// the flat stationary `BottomNav`.
  static double closingRadius(double u, {bool sharedNav = false}) {
    if (sharedNav) return 0;
    final r = (u.clamp(0.0, 1.0) / cornerSpan).clamp(0.0, 1.0);
    // Smooth quadratic ease-out bloom from 0 → Motion.pageCornerRadius.
    final eased = 1.0 - (1.0 - r) * (1.0 - r);
    return Motion.pageCornerRadius * eased;
  }

  static double closingUnderScale(double p, {bool sharedNav = false}) {
    final start = sharedNav ? sharedCloseUnderScale : closeUnderScale;
    return 1.0 + (start - 1.0) * (1.0 - p.clamp(0.0, 1.0));
  }

  /// Evaluates closing depth scrim on linear close elapsed fraction `u` (`0 → 1`).
  static double closingUnderScrimAlpha(double u, {required bool dark}) {
    final remain = 1.0 - (u.clamp(0.0, 1.0) / closeScrimEnd).clamp(0.0, 1.0);
    return (dark ? closeScrimDark : closeScrimLight) * remain;
  }
}

/// Paired chrome coordination owned by a centre-transitioning route.
///
/// A page with a visible `BottomNav` places [CentreContent] around its body
/// (leaving `BottomNav` outside). Pinning `BottomNav` only makes visual sense
/// when **both** participating routes currently display a visible `BottomNav`
/// ([sharedNav] == true):
/// - `Nav ↔ Nav` (both visible): [CentreContent] hosts scale/scrim while the
///   two aligned `BottomNav`s cross-fade cleanly in place (D-106).
/// - `Nav ↔ No-Nav`, `No-Nav ↔ Nav`, `No-Nav ↔ No-Nav`, or scrolled-hidden nav:
///   [sharedNav] is `false`, so route-level [CentreTop] / [CentreUnder] move
///   each whole page cleanly with zero detached nav bars and zero offscreen
///   `OpacityLayer` (`saveLayer`) on close.
///
/// Once a transition begins painting, [latchIfNeeded] locks [sharedNav] for the
/// remainder of the run so mid-flight chrome changes cannot cause a visual jump.
class CentreNavPair extends ChangeNotifier {
  int _topNavs = 0;
  int _underNavs = 0;
  bool? _latchedSharedNav;
  bool _disposed = false;

  bool get _liveSharedNav => _topNavs > 0 && _underNavs > 0;

  /// Whether both participating routes have a visible `BottomNav`.
  bool get sharedNav => _latchedSharedNav ?? _liveSharedNav;

  /// Locks [sharedNav] on the first active frame of a transition.
  void latchIfNeeded(PageMotion motion) {
    if (_disposed) return;
    if (motion == PageMotion.settled) {
      resetLatch();
      return;
    }
    _latchedSharedNav ??= _liveSharedNav;
  }

  /// Releases the transition latch once the route settles.
  void resetLatch() {
    if (_disposed || _latchedSharedNav == null) return;
    final before = sharedNav;
    _latchedSharedNav = null;
    if (sharedNav != before) notifyListeners();
  }

  void _claimTop() {
    if (_disposed) return;
    final before = sharedNav;
    _topNavs += 1;
    if (sharedNav != before) notifyListeners();
  }

  void _releaseTop() {
    if (_disposed || _topNavs == 0) return;
    final before = sharedNav;
    _topNavs -= 1;
    if (sharedNav != before) notifyListeners();
  }

  void _claimUnder() {
    if (_disposed) return;
    final before = sharedNav;
    _underNavs += 1;
    if (sharedNav != before) notifyListeners();
  }

  void _releaseUnder() {
    if (_disposed || _underNavs == 0) return;
    final before = sharedNav;
    _underNavs -= 1;
    if (sharedNav != before) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// A route's own paired chrome coordinator, for the [CentreContent] in its page.
class CentreTopClaimScope extends InheritedWidget {
  const CentreTopClaimScope({super.key, required this.pair, required super.child});

  final CentreNavPair pair;

  static CentreNavPair? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CentreTopClaimScope>()?.pair;

  @override
  bool updateShouldNotify(CentreTopClaimScope oldWidget) => oldWidget.pair != pair;
}

/// A centre page opening or closing over this one: its motion and paired chrome
/// coordinator, for the [CentreContent] in the page beneath.
class CentreUnderScope extends InheritedWidget {
  const CentreUnderScope({
    super.key,
    required this.progress,
    required this.linear,
    required this.motion,
    required this.pair,
    required super.child,
  });

  final Animation<double> progress;
  final Animation<double> linear;
  final ValueListenable<PageMotion> motion;
  final CentreNavPair pair;

  static CentreUnderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CentreUnderScope>();

  @override
  bool updateShouldNotify(CentreUnderScope oldWidget) =>
      oldWidget.progress != progress ||
      oldWidget.linear != linear ||
      oldWidget.motion != motion ||
      oldWidget.pair != pair;
}

/// Never moves: the motion of a page with no centre transition running.
final ValueNotifier<PageMotion> _settledMotion = ValueNotifier(PageMotion.settled);

/// The part of a `NavChrome` page that moves independently of its fixed
/// `BottomNav` when **both** participating routes display a visible `BottomNav`
/// ([CentreNavPair.sharedNav]).
///
/// The widget tree shape never changes whether a transition runs or not, so
/// content keeps its state; when idle or when [CentreNavPair.sharedNav] is
/// `false`, both inner layers paint straight through at zero cost.
class CentreContent extends StatefulWidget {
  const CentreContent({
    super.key,
    required this.child,
    this.navVisible = true,
    this.navVisibleListenable,
    this.isNavVisible,
    this.bottomClearance = 0,
  });

  /// Whether this page's `BottomNav` is currently visible on screen (not hidden
  /// by route config or scroll auto-hide).
  final bool navVisible;

  /// Optional listenable + predicate for live chrome auto-hide updates so
  /// `NavChrome` can sync `CentreNavPair` claims on scroll without calling
  /// `setState()`.
  final Listenable? navVisibleListenable;
  final bool Function()? isNavVisible;

  /// Height of the fixed `BottomNav` strip at the bottom of the screen. During
  /// a shared-nav close, the closing content snapshot crops this bottom strip
  /// so it fades directly via `drawImageRect` without bleeding behind the
  /// fading `BottomNav` — eliminating the full-screen `OpacityLayer` FBO.
  final double bottomClearance;
  final Widget child;

  @override
  State<CentreContent> createState() => _CentreContentState();
}

class _CentreContentState extends State<CentreContent> {
  CentreNavPair? _topPair;
  CentreNavPair? _underPair;
  bool _claimedTop = false;
  bool _claimedUnder = false;
  ValueListenable<PageMotion>? _ownMotion;

  bool get _navVisible => widget.isNavVisible?.call() ?? widget.navVisible;

  @override
  void initState() {
    super.initState();
    widget.navVisibleListenable?.addListener(_syncClaims);
  }

  void _syncClaims() {
    final visible = _navVisible;
    final wantTop = visible && _topPair != null;
    if (wantTop != _claimedTop) {
      if (wantTop) {
        _topPair!._claimTop();
      } else {
        _topPair?._releaseTop();
      }
      _claimedTop = wantTop;
    }

    final wantUnder = visible && _underPair != null;
    if (wantUnder != _claimedUnder) {
      if (wantUnder) {
        _underPair!._claimUnder();
      } else {
        _underPair?._releaseUnder();
      }
      _claimedUnder = wantUnder;
    }
  }

  void _onOwnMotionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextTop = CentreTopClaimScope.maybeOf(context);
    if (nextTop != _topPair) {
      if (_claimedTop) {
        _topPair?._releaseTop();
        _claimedTop = false;
      }
      _topPair = nextTop;
    }
    final nextUnder = CentreUnderScope.maybeOf(context)?.pair;
    if (nextUnder != _underPair) {
      if (_claimedUnder) {
        _underPair?._releaseUnder();
        _claimedUnder = false;
      }
      _underPair = nextUnder;
    }
    final own = PageTransitionScope.maybeOf(context);
    final nextMotion = own != null && own.effect == PageEffect.centre ? own.motion : null;
    if (nextMotion != _ownMotion) {
      _ownMotion?.removeListener(_onOwnMotionChanged);
      _ownMotion = nextMotion;
      nextMotion?.addListener(_onOwnMotionChanged);
    }
    _syncClaims();
  }

  @override
  void didUpdateWidget(CentreContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.navVisibleListenable, widget.navVisibleListenable)) {
      oldWidget.navVisibleListenable?.removeListener(_syncClaims);
      widget.navVisibleListenable?.addListener(_syncClaims);
    }
    if (oldWidget.navVisible != widget.navVisible ||
        oldWidget.isNavVisible != widget.isNavVisible) {
      _syncClaims();
    }
  }

  @override
  void dispose() {
    widget.navVisibleListenable?.removeListener(_syncClaims);
    _ownMotion?.removeListener(_onOwnMotionChanged);
    if (_claimedTop) _topPair?._releaseTop();
    if (_claimedUnder) _underPair?._releaseUnder();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final own = PageTransitionScope.maybeOf(context);
    final topOn = own != null && own.effect == PageEffect.centre && _topPair != null;
    final under = CentreUnderScope.maybeOf(context);
    // Stacked double-Back protection (A → B → C): while B itself is closing,
    // suppress C's residual CentreUnder zoom/scrim inside B so B's closing
    // snapshot never bakes a grey scrim or 1.02x zoom from C.
    final suppressInnerUnder = topOn && own.motion.value == PageMotion.closing;
    return CentreTop(
      progress: topOn ? own.progress : kAlwaysCompleteAnimation,
      linear: topOn ? own.linear : kAlwaysCompleteAnimation,
      motion: topOn ? own.motion : _settledMotion,
      pair: topOn ? _topPair : null,
      hostWhenShared: true,
      fade: false,
      bottomClearance: widget.bottomClearance,
      child: CentreUnder(
        progress: (!suppressInnerUnder && under != null) ? under.progress : kAlwaysDismissedAnimation,
        linear: (!suppressInnerUnder && under != null) ? under.linear : kAlwaysDismissedAnimation,
        motion: (!suppressInnerUnder && under != null) ? under.motion : _settledMotion,
        pair: (!suppressInnerUnder && under != null) ? under.pair : null,
        hostWhenShared: true,
        provideScope: false,
        child: widget.child,
      ),
    );
  }
}

/// Fades ONLY the fixed `BottomNav` strip during a shared-nav centre close.
///
/// Paired with [CentreContent]'s direct snapshot alpha (and bottom crop), this
/// eliminates the full-screen 10.4 MB `OpacityLayer` (`saveLayer`) offscreen
/// FBO on every frame of closing a `Nav → Nav` route (e.g. Profile → Home).
/// At rest, during open (where route-level [CentreTop] fades the whole page),
/// and on non-shared-nav transitions, opacity is `1.0` (`FadeTransition` is a
/// complete no-op with zero `OpacityLayer`).
class CentreNavFade extends StatefulWidget {
  const CentreNavFade({super.key, required this.child});

  final Widget child;

  @override
  State<CentreNavFade> createState() => _CentreNavFadeState();
}

class _CentreNavFadeState extends State<CentreNavFade> {
  _SharedNavCloseOpacity? _opacity;
  PageTransitionScope? _scope;
  CentreNavPair? _pair;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = PageTransitionScope.maybeOf(context);
    final activeScope = scope != null && scope.effect == PageEffect.centre ? scope : null;
    final pair = CentreTopClaimScope.maybeOf(context);
    if (activeScope?.motion != _scope?.motion ||
        activeScope?.linear != _scope?.linear ||
        pair != _pair) {
      _opacity?.dispose();
      _scope = activeScope;
      _pair = pair;
      _opacity = (activeScope != null && pair != null)
          ? _SharedNavCloseOpacity(motion: activeScope.motion, linear: activeScope.linear, pair: pair)
          : null;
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

class _SharedNavCloseOpacity extends Animation<double>
    with AnimationEagerListenerMixin, AnimationLocalListenersMixin, AnimationLocalStatusListenersMixin {
  _SharedNavCloseOpacity({
    required this.motion,
    required this.linear,
    required this.pair,
  }) {
    motion.addListener(_onStateChanged);
    pair.addListener(_onStateChanged);
    _syncLinearSubscription();
  }

  final ValueListenable<PageMotion> motion;
  final Animation<double> linear;
  final CentreNavPair pair;
  bool _listeningLinear = false;

  void _syncLinearSubscription() {
    final want = motion.value == PageMotion.closing && pair.sharedNav;
    if (want == _listeningLinear) return;
    _listeningLinear = want;
    if (want) {
      linear.addListener(_onTick);
    } else {
      linear.removeListener(_onTick);
    }
  }

  void _onStateChanged() {
    _syncLinearSubscription();
    notifyListeners();
  }

  void _onTick() => notifyListeners();

  @override
  double get value {
    if (motion.value != PageMotion.closing || !pair.sharedNav) return 1.0;
    return CentreGeometry.closingAlpha(1.0 - linear.value.clamp(0.0, 1.0));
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
    motion.removeListener(_onStateChanged);
    pair.removeListener(_onStateChanged);
    if (_listeningLinear) {
      linear.removeListener(_onTick);
      _listeningLinear = false;
    }
    clearListeners();
    clearStatusListeners();
    super.dispose();
  }
}

/// The page opening or closing with the centre effect.
///
/// Uses a single invariant [SnapshotWidget] + [SnapshotPainter] around a
/// [RepaintBoundary] so there are zero per-frame widget rebuilds, zero
/// `GlobalKey` reparenting hitches, and O(1) child layer reuse during live
/// opening frames.
class CentreTop extends StatefulWidget {
  const CentreTop({
    super.key,
    required this.progress,
    Animation<double>? linear,
    required this.motion,
    required this.child,
    this.pair,
    this.hostWhenShared = false,
    this.fade = true,
    this.bottomClearance = 0,
  }) : linear = linear ?? progress;

  /// Spatial curve progress (`0 → 1`).
  final Animation<double> progress;

  /// Linear elapsed fraction (`0 → 1`), defaulting to [progress].
  final Animation<double> linear;

  final ValueListenable<PageMotion> motion;
  final Widget child;

  /// Paired chrome coordinator shared with the underlying route's [CentreUnder].
  final CentreNavPair? pair;

  /// False at route level (owns geometry when `!pair.sharedNav`, fades only
  /// on open when `pair.sharedNav`). True inside [CentreContent] (owns
  /// geometry when `pair.sharedNav`, paints straight through otherwise).
  final bool hostWhenShared;

  /// Whether this layer fades on open; [CentreContent]'s does not (the route's
  /// does on open, while [CentreContent] applies close alpha directly to its
  /// GPU snapshot to avoid a full-screen `OpacityLayer` on close).
  final bool fade;

  /// Height of the fixed `BottomNav` strip to crop from the bottom of a
  /// shared-nav closing snapshot.
  final double bottomClearance;

  @override
  State<CentreTop> createState() => _CentreTopState();
}

class _CentreTopState extends State<CentreTop> {
  final SnapshotController _snapshot = SnapshotController();
  late final _CentreTopPainter _painter;
  bool? _lastDark;
  bool _keyboardOpen = false;
  ValueListenable<double>? _kbListenable;

  void _onKeyboardChanged() {
    final kbOpen = (_kbListenable?.value ?? 0.0) > 0.0;
    if (kbOpen != _keyboardOpen) {
      _keyboardOpen = kbOpen;
      _syncSnapshotting();
    }
  }

  void _listen(CentreTop w) {
    w.motion.addListener(_syncSnapshotting);
    w.pair?.addListener(_syncSnapshotting);
  }

  void _unlisten(CentreTop w) {
    w.motion.removeListener(_syncSnapshotting);
    w.pair?.removeListener(_syncSnapshotting);
  }

  @override
  void initState() {
    super.initState();
    _painter = _CentreTopPainter(
      progress: widget.progress,
      linear: widget.linear,
      motion: widget.motion,
      pair: widget.pair,
      hostWhenShared: widget.hostWhenShared,
      fade: widget.fade,
      bottomClearance: widget.bottomClearance,
    );
    _listen(widget);
    _syncSnapshotting();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.meetifyy.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      _snapshot.clear();
    }
    _lastDark = isDark;
    // If the IME is currently open/animating down while closing, keep live
    // paint so keyboard-lifted docks (ReplyDock, ChatInputBar) track the
    // descending keyboard instead of freezing 300 px up in mid-air.
    // Subscribe directly to KeyboardInset.listenableOf so keyboard frames never
    // trigger StatefulElement.didChangeDependencies -> build() in the live app.
    final kbListenable = KeyboardInset.listenableOf(context);
    if (kbListenable != null) {
      if (!identical(kbListenable, _kbListenable)) {
        _kbListenable?.removeListener(_onKeyboardChanged);
        _kbListenable = kbListenable;
        kbListenable.addListener(_onKeyboardChanged);
      }
      final kbOpen = kbListenable.value > 0.0;
      if (kbOpen != _keyboardOpen) {
        _keyboardOpen = kbOpen;
        _syncSnapshotting();
      }
    } else {
      _kbListenable?.removeListener(_onKeyboardChanged);
      _kbListenable = null;
      final kbOpen = (MediaQuery.maybeViewInsetsOf(context)?.bottom ?? 0.0) > 0.0;
      if (kbOpen != _keyboardOpen) {
        _keyboardOpen = kbOpen;
        _syncSnapshotting();
      }
    }
  }

  @override
  void didUpdateWidget(CentreTop oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sourceChanged = oldWidget.progress != widget.progress ||
        oldWidget.linear != widget.linear ||
        oldWidget.motion != widget.motion;
    if (sourceChanged ||
        oldWidget.pair != widget.pair ||
        oldWidget.hostWhenShared != widget.hostWhenShared ||
        oldWidget.fade != widget.fade ||
        oldWidget.bottomClearance != widget.bottomClearance) {
      _unlisten(oldWidget);
      if (sourceChanged) _snapshot.clear();
      _painter.update(
        progress: widget.progress,
        linear: widget.linear,
        motion: widget.motion,
        pair: widget.pair,
        hostWhenShared: widget.hostWhenShared,
        fade: widget.fade,
        bottomClearance: widget.bottomClearance,
      );
      _listen(widget);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // Capture the closing snapshot on Frame 0 (when motion flips to closing
    // and linear is still 1.0, while CentreUnder beneath is 100% occluded) so
    // snapshot capture never collides with revealed-route rasterization on
    // Frame 1. Never snapshot while opening (keeps Frame-0 hydration and async
    // images live) or while the IME is actively open.
    final activeClose = widget.motion.value == PageMotion.closing && !_keyboardOpen;
    final want = activeClose && _painter.geometry;
    if (_snapshot.allowSnapshotting != want) {
      _snapshot.allowSnapshotting = want;
    }
  }

  @override
  void dispose() {
    _unlisten(widget);
    _kbListenable?.removeListener(_onKeyboardChanged);
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SnapshotWidget(
      controller: _snapshot,
      mode: SnapshotMode.permissive,
      painter: _painter,
      child: RepaintBoundary(child: widget.child),
    );
  }
}

/// The page beneath a centre-transitioning route.
///
/// Captures a single GPU texture on Frame 0 of Open (while [CentreTop] paints
/// 0 pixels at `alpha == 0`) so the outgoing feed scales as one quad with zero
/// Frame-1 collision; kept live inside a [RepaintBoundary] while closing so any
/// state changes made on the top route (likes, follows, deletions) appear
/// immediately.
class CentreUnder extends StatefulWidget {
  const CentreUnder({
    super.key,
    required this.progress,
    Animation<double>? linear,
    required this.motion,
    required this.child,
    this.pair,
    this.hostWhenShared = false,
    this.provideScope = true,
  }) : linear = linear ?? progress;

  final Animation<double> progress;
  final Animation<double> linear;

  final ValueListenable<PageMotion> motion;
  final Widget child;
  final CentreNavPair? pair;

  /// False at route level (owns geometry when `!pair.sharedNav`, silent pass-
  /// through when `pair.sharedNav`). True inside [CentreContent] (owns geometry
  /// only when `pair.sharedNav`, silent pass-through otherwise).
  final bool hostWhenShared;

  /// At route level (the default): offers the motion and [pair] to a
  /// [CentreContent] in the page beneath through [CentreUnderScope].
  final bool provideScope;

  @override
  State<CentreUnder> createState() => _CentreUnderState();
}

class _CentreUnderState extends State<CentreUnder> {
  final SnapshotController _snapshot = SnapshotController();
  late final _CentreUnderPainter _painter;
  bool? _lastDark;

  /// Fallback coordinator when [CentreUnder] is instantiated standalone in a
  /// test without a route-supplied [CentreNavPair].
  late final CentreNavPair? _ownedPair = (widget.provideScope && widget.pair == null) ? CentreNavPair() : null;

  CentreNavPair? get _effectivePair => widget.pair ?? _ownedPair;

  bool _listeningLinearForClose = false;

  void _listen(CentreUnder w, CentreNavPair? pair) {
    w.motion.addListener(_syncSnapshotting);
    pair?.addListener(_syncSnapshotting);
  }

  void _unlisten(CentreUnder w, CentreNavPair? pair) {
    w.motion.removeListener(_syncSnapshotting);
    pair?.removeListener(_syncSnapshotting);
    if (_listeningLinearForClose) {
      w.linear.removeListener(_syncSnapshotting);
      _listeningLinearForClose = false;
    }
  }

  void _syncCloseLinearWatch(bool want) {
    if (want == _listeningLinearForClose) return;
    _listeningLinearForClose = want;
    if (want) {
      widget.linear.addListener(_syncSnapshotting);
    } else {
      widget.linear.removeListener(_syncSnapshotting);
    }
  }

  @override
  void initState() {
    super.initState();
    final pair = _effectivePair;
    _painter = _CentreUnderPainter(
      progress: widget.progress,
      linear: widget.linear,
      motion: widget.motion,
      pair: pair,
      hostWhenShared: widget.hostWhenShared,
    );
    _listen(widget, pair);
    _syncSnapshotting();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isDark = context.meetifyy.isDark;
    if (_lastDark != null && _lastDark != isDark) {
      _snapshot.clear();
    }
    _lastDark = isDark;
    _painter.dark = isDark;
  }

  @override
  void didUpdateWidget(CentreUnder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldPair = oldWidget.pair ?? _ownedPair;
    final nextPair = _effectivePair;
    final sourceChanged = oldWidget.progress != widget.progress ||
        oldWidget.linear != widget.linear ||
        oldWidget.motion != widget.motion;
    if (sourceChanged || oldPair != nextPair || oldWidget.hostWhenShared != widget.hostWhenShared) {
      _unlisten(oldWidget, oldPair);
      if (sourceChanged) _snapshot.clear();
      _painter.update(
        progress: widget.progress,
        linear: widget.linear,
        motion: widget.motion,
        pair: nextPair,
        hostWhenShared: widget.hostWhenShared,
      );
      _listen(widget, nextPair);
      _syncSnapshotting();
    }
  }

  void _syncSnapshotting() {
    // - Open: capture the outgoing page on Frame 0 (while CentreTop paints 0
    //   pixels at alpha == 0).
    // - Close: keep false on Frame 0 (linear >= 0.999) while CentreTop captures
    //   its closing snapshot and this route is 100% occluded; flip true on
    //   Frame 1 (after mutated Riverpod state has already built) so every
    //   remaining close frame composites 2 GPU textures instead of re-rasterizing
    //   a heavy feed live on Impeller every frame.
    final m = widget.motion.value;
    final geo = _painter.geometry;
    final activeOpen = m == PageMotion.opening;
    final waitingCloseFrame1 = m == PageMotion.closing && geo && widget.linear.value >= 0.999;
    _syncCloseLinearWatch(waitingCloseFrame1);
    final activeClose = m == PageMotion.closing && widget.linear.value < 0.999;
    final want = (activeOpen || activeClose) && geo;
    if (_snapshot.allowSnapshotting != want) {
      _snapshot.allowSnapshotting = want;
    }
  }

  @override
  void dispose() {
    _unlisten(widget, _effectivePair);
    _ownedPair?.dispose();
    _painter.dispose();
    _snapshot.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.meetifyy.isDark;
    _painter.dark = isDark;
    final pair = _effectivePair;
    final child = widget.provideScope && pair != null
        ? CentreUnderScope(
            progress: widget.progress,
            linear: widget.linear,
            motion: widget.motion,
            pair: pair,
            child: widget.child,
          )
        : widget.child;
    return SnapshotWidget(
      controller: _snapshot,
      mode: SnapshotMode.permissive,
      painter: _painter,
      child: RepaintBoundary(child: child),
    );
  }
}

class _CentreTopPainter extends SnapshotPainter {
  _CentreTopPainter({
    required this.progress,
    required this.linear,
    required this.motion,
    required this.pair,
    required this.hostWhenShared,
    required this.fade,
    required this.bottomClearance,
  }) {
    _attachStaticListeners();
    _syncFrameListeners();
  }

  Animation<double> progress;
  Animation<double> linear;
  ValueListenable<PageMotion> motion;
  CentreNavPair? pair;
  bool hostWhenShared;
  bool fade;
  double bottomClearance;

  bool _listeningFrames = false;
  int _lastFadeOnlyAlpha = -1;

  bool get _shared => pair?.sharedNav ?? false;

  /// Whether this layer applies scale/corners (vs fading only or passing through).
  bool get geometry => hostWhenShared ? _shared : !_shared;

  /// Whether this layer does any work at all during an active transition.
  /// On shared-nav close, route-level CentreTop stands completely aside so
  /// there is zero full-screen `OpacityLayer` FBO (CentreContent fades its
  /// own snapshot directly and CentreNavFade fades only the 64 px BottomNav).
  bool get _active =>
      geometry || (!hostWhenShared && fade && motion.value == PageMotion.opening);

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();
  final LayerHandle<ClipRRectLayer> _clipLayer = LayerHandle<ClipRRectLayer>();

  final Paint _imagePaint = Paint()..filterQuality = ui.FilterQuality.low;
  final Paint _shaderPaint = Paint();
  ui.Image? _shaderImage;
  Size? _shaderSize;
  ui.ImageShader? _cachedShader;

  void _attachStaticListeners() {
    motion.addListener(_onStateChanged);
    pair?.addListener(_onStateChanged);
  }

  void _detachStaticListeners() {
    motion.removeListener(_onStateChanged);
    pair?.removeListener(_onStateChanged);
  }

  void _syncFrameListeners() {
    final want = motion.value != PageMotion.settled && _active;
    if (want == _listeningFrames) return;
    _listeningFrames = want;
    if (want) {
      progress.addListener(_onFrameTick);
      if (!identical(linear, progress)) linear.addListener(_onFrameTick);
    } else {
      progress.removeListener(_onFrameTick);
      if (!identical(linear, progress)) linear.removeListener(_onFrameTick);
    }
  }

  void _onStateChanged() {
    _lastFadeOnlyAlpha = -1;
    _syncFrameListeners();
    notifyListeners();
  }

  void _onFrameTick() {
    if (!geometry) {
      // Fade-only route wrapper (sharedNav == true): skip redundant repaints
      // once integer alpha saturates (last 50% of open / last 28% of close).
      final alpha = _computeFadeAlpha(motion.value, linear.value.clamp(0.0, 1.0));
      if (alpha == _lastFadeOnlyAlpha) return;
      _lastFadeOnlyAlpha = alpha;
    }
    notifyListeners();
  }

  void update({
    required Animation<double> progress,
    required Animation<double> linear,
    required ValueListenable<PageMotion> motion,
    required CentreNavPair? pair,
    required bool hostWhenShared,
    required bool fade,
    required double bottomClearance,
  }) {
    if (_listeningFrames) {
      this.progress.removeListener(_onFrameTick);
      if (!identical(this.linear, this.progress)) this.linear.removeListener(_onFrameTick);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    this.progress = progress;
    this.linear = linear;
    this.motion = motion;
    this.pair = pair;
    this.hostWhenShared = hostWhenShared;
    this.fade = fade;
    this.bottomClearance = bottomClearance;
    _lastFadeOnlyAlpha = -1;
    _attachStaticListeners();
    _syncFrameListeners();
    notifyListeners();
  }

  int _computeFadeAlpha(PageMotion currentMotion, double t) {
    final a = currentMotion == PageMotion.opening
        ? CentreGeometry.openingEnterAlpha(t)
        : CentreGeometry.closingAlpha(1.0 - t);
    return (a * 255).round().clamp(0, 255);
  }

  void _disposeShader() {
    _cachedShader?.dispose();
    _cachedShader = null;
    _shaderImage = null;
    _shaderSize = null;
  }

  ui.ImageShader _shaderFor(ui.Image image, Size size) {
    final existing = _cachedShader;
    if (existing != null && identical(_shaderImage, image) && _shaderSize == size) {
      return existing;
    }
    _disposeShader();
    final matrix = Matrix4.diagonal3Values(
      size.width / image.width,
      size.height / image.height,
      1.0,
    );
    final shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      matrix.storage,
      filterQuality: ui.FilterQuality.low,
    );
    _cachedShader = shader;
    _shaderImage = image;
    _shaderSize = size;
    return shader;
  }

  void _releaseLayers() {
    _transformLayer.layer = null;
    _opacityLayer.layer = null;
    _clipLayer.layer = null;
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final currentMotion = motion.value;
    pair?.latchIfNeeded(currentMotion);
    if (currentMotion == PageMotion.settled || !_active) {
      _releaseLayers();
      painter(context, offset);
      return;
    }

    final s = progress.value.clamp(0.0, 1.0);
    final t = linear.value.clamp(0.0, 1.0);
    if (!geometry) {
      // Shared-nav fade-only route wrapper: fades content and aligned BottomNav
      // together so content never shows through the translucent bar.
      _transformLayer.layer = null;
      _clipLayer.layer = null;
      final alpha = _computeFadeAlpha(currentMotion, t);
      _lastFadeOnlyAlpha = alpha;
      if (alpha == 0) {
        _opacityLayer.layer = null;
        return;
      }
      if (alpha == 255) {
        _opacityLayer.layer = null;
        painter(context, offset);
        return;
      }
      _opacityLayer.layer = context.pushOpacity(offset, alpha, painter, oldLayer: _opacityLayer.layer);
      return;
    }

    final sharedNav = hostWhenShared;
    if (currentMotion == PageMotion.opening) {
      final alpha = fade ? (CentreGeometry.openingEnterAlpha(t) * 255).round().clamp(0, 255) : 255;
      if (alpha == 0) {
        _releaseLayers();
        return;
      }
      final scale = CentreGeometry.openingEnterScale(s, sharedNav: sharedNav);
      _clipLayer.layer = null;
      if ((scale - 1.0).abs() < 1e-4 && alpha == 255) {
        _releaseLayers();
        painter(context, offset);
        return;
      }
      _setCenteredScale(_transform, scale, size);
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        (context, offset) {
          if (alpha < 255) {
            _opacityLayer.layer = context.pushOpacity(
              offset,
              alpha,
              painter,
              oldLayer: _opacityLayer.layer,
            );
          } else {
            _opacityLayer.layer = null;
            painter(context, offset);
          }
        },
        oldLayer: _transformLayer.layer,
      );
      return;
    }

    // Permissive live fallback when closing cannot snapshot (e.g. PlatformView
    // or keyboard actively open). Both full-screen and shared-nav geometry
    // layers apply closingAlpha directly (route-level stands aside on close).
    final p = 1.0 - s;
    final u = 1.0 - t;
    final alpha = (CentreGeometry.closingAlpha(u) * 255).round().clamp(0, 255);
    if (alpha == 0) {
      _releaseLayers();
      return;
    }
    final scale = CentreGeometry.closingScale(p, sharedNav: sharedNav);
    final radius = CentreGeometry.closingRadius(u, sharedNav: sharedNav) / scale;
    _setCenteredScale(_transform, scale, size);
    void moved(PaintingContext context, Offset offset) {
      _transformLayer.layer = context.pushTransform(
        true,
        offset,
        _transform,
        (context, offset) {
          if (radius > 0.5) {
            final bounds = offset & size;
            _clipLayer.layer = context.pushClipRRect(
              true,
              offset,
              bounds,
              RRect.fromRectAndRadius(bounds, Radius.circular(radius)),
              painter,
              oldLayer: _clipLayer.layer,
            );
          } else {
            _clipLayer.layer = null;
            painter(context, offset);
          }
        },
        oldLayer: _transformLayer.layer,
      );
    }

    if (alpha == 255) {
      _opacityLayer.layer = null;
      moved(context, offset);
    } else {
      _opacityLayer.layer = context.pushOpacity(offset, alpha, moved, oldLayer: _opacityLayer.layer);
    }
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final p = 1.0 - progress.value.clamp(0.0, 1.0);
    final u = 1.0 - linear.value.clamp(0.0, 1.0);
    // Apply closingAlpha directly to the GPU quad in BOTH full-screen and
    // shared-nav modes: zero full-screen OpacityLayer offscreen FBO on close!
    final alpha = CentreGeometry.closingAlpha(u);
    if (alpha <= 0.002 || size.isEmpty) return;
    final sharedNav = hostWhenShared;
    final scale = CentreGeometry.closingScale(p, sharedNav: sharedNav);
    final radius = CentreGeometry.closingRadius(u, sharedNav: sharedNav);
    final canvas = context.canvas;

    if (sharedNav && bottomClearance > 0) {
      // Crop the fixed BottomNav strip from the closing content texture so it
      // shrinks cleanly above BottomNav without bleeding through CentreNavFade.
      final visH = math.max(0.0, size.height - bottomClearance);
      if (visH <= 0.5) return;
      final srcH = image.height * (visH / size.height);
      final src = Rect.fromLTWH(0, 0, image.width.toDouble(), srcH);
      final dstW = size.width * scale;
      final dstH = visH * scale;
      final dst = Rect.fromLTWH(
        offset.dx + (size.width - dstW) * 0.5,
        offset.dy + (visH - dstH) * 0.5,
        dstW,
        dstH,
      );
      _imagePaint.color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0));
      canvas.drawImageRect(image, src, dst, _imagePaint);
      return;
    }

    final dstW = size.width * scale;
    final dstH = size.height * scale;
    final dstLeft = offset.dx + (size.width - dstW) * 0.5;
    final dstTop = offset.dy + (size.height - dstH) * 0.5;

    if (radius > 0.5) {
      // Single analytic anti-aliased drawRRect via cached ImageShader (zero
      // stencil clip pass on Impeller GLES/Vulkan).
      final shader = _shaderFor(image, size);
      _shaderPaint
        ..shader = shader
        ..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0));
      canvas
        ..save()
        ..translate(dstLeft, dstTop)
        ..scale(scale, scale)
        ..drawRRect(
          RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius / scale)),
          _shaderPaint,
        )
        ..restore();
      return;
    }

    final src = Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble());
    final dst = Rect.fromLTWH(dstLeft, dstTop, dstW, dstH);
    _imagePaint.color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0));
    canvas.drawImageRect(image, src, dst, _imagePaint);
  }

  @override
  bool shouldRepaint(covariant _CentreTopPainter oldDelegate) => false;

  @override
  void dispose() {
    if (_listeningFrames) {
      progress.removeListener(_onFrameTick);
      if (!identical(linear, progress)) linear.removeListener(_onFrameTick);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    _disposeShader();
    _releaseLayers();
    super.dispose();
  }
}

class _CentreUnderPainter extends SnapshotPainter {
  _CentreUnderPainter({
    required this.progress,
    required this.linear,
    required this.motion,
    required this.pair,
    required this.hostWhenShared,
    bool initialDark = false,
  }) : _dark = initialDark {
    _attachStaticListeners();
    _syncFrameListeners();
  }

  Animation<double> progress;
  Animation<double> linear;
  ValueListenable<PageMotion> motion;
  CentreNavPair? pair;
  bool hostWhenShared;
  bool _dark;
  bool _listeningFrames = false;

  bool get dark => _dark;
  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    notifyListeners();
  }

  bool get _shared => pair?.sharedNav ?? false;

  /// Whether this layer applies scale and depth scrim.
  bool get geometry => hostWhenShared ? _shared : !_shared;

  final Matrix4 _transform = Matrix4.identity();
  final LayerHandle<TransformLayer> _transformLayer = LayerHandle<TransformLayer>();
  final LayerHandle<ClipRectLayer> _clipLayer = LayerHandle<ClipRectLayer>();
  final Paint _imagePaint = Paint()..filterQuality = ui.FilterQuality.low;
  final Paint _scrimPaint = Paint();

  void _attachStaticListeners() {
    motion.addListener(_onStateChanged);
    pair?.addListener(_onStateChanged);
  }

  void _detachStaticListeners() {
    motion.removeListener(_onStateChanged);
    pair?.removeListener(_onStateChanged);
  }

  void _syncFrameListeners() {
    // Detach per-frame listeners whenever settled or hosted elsewhere so
    // passive route/content layers trigger zero unnecessary repaints.
    final want = motion.value != PageMotion.settled && geometry;
    if (want == _listeningFrames) return;
    _listeningFrames = want;
    if (want) {
      progress.addListener(notifyListeners);
      if (!identical(linear, progress)) linear.addListener(notifyListeners);
    } else {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
    }
  }

  void _onStateChanged() {
    _syncFrameListeners();
    notifyListeners();
  }

  void update({
    required Animation<double> progress,
    required Animation<double> linear,
    required ValueListenable<PageMotion> motion,
    required CentreNavPair? pair,
    required bool hostWhenShared,
  }) {
    if (_listeningFrames) {
      this.progress.removeListener(notifyListeners);
      if (!identical(this.linear, this.progress)) this.linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    this.progress = progress;
    this.linear = linear;
    this.motion = motion;
    this.pair = pair;
    this.hostWhenShared = hostWhenShared;
    _attachStaticListeners();
    _syncFrameListeners();
    notifyListeners();
  }

  void _releaseLayers() {
    _transformLayer.layer = null;
    _clipLayer.layer = null;
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) {
    final currentMotion = motion.value;
    pair?.latchIfNeeded(currentMotion);
    if (currentMotion == PageMotion.settled || !geometry) {
      _releaseLayers();
      painter(context, offset);
      return;
    }

    final s = progress.value.clamp(0.0, 1.0);
    final t = linear.value.clamp(0.0, 1.0);
    // Frame 0 of close: CentreTop is 100% opaque on top, so skip painting the
    // live route beneath while CentreTop captures its closing snapshot.
    if (currentMotion == PageMotion.closing && t >= 0.999) {
      _releaseLayers();
      return;
    }

    final sharedNav = hostWhenShared;
    final double scale;
    final double scrim;
    if (currentMotion == PageMotion.opening) {
      scale = CentreGeometry.openingPictureScale(s, sharedNav: sharedNav);
      scrim = CentreGeometry.openingScrimAlpha(t, dark: _dark);
    } else {
      final p = 1.0 - s;
      final u = 1.0 - t;
      scale = CentreGeometry.closingUnderScale(p, sharedNav: sharedNav);
      scrim = CentreGeometry.closingUnderScrimAlpha(u, dark: _dark);
    }

    if ((scale - 1.0).abs() < 1e-4) {
      _releaseLayers();
      painter(context, offset);
    } else {
      _setCenteredScale(_transform, scale, size);
      final bounds = offset & size;
      _clipLayer.layer = context.pushClipRect(
        true,
        offset,
        bounds,
        (context, offset) {
          _transformLayer.layer = context.pushTransform(
            true,
            offset,
            _transform,
            painter,
            oldLayer: _transformLayer.layer,
          );
        },
        oldLayer: _clipLayer.layer,
      );
    }

    if (scrim > 0.002) {
      _scrimPaint.color = Color.fromRGBO(0, 0, 0, scrim);
      context.canvas.drawRect(offset & size, _scrimPaint);
    }
  }

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    if (size.isEmpty) return;
    final currentMotion = motion.value;
    final s = progress.value.clamp(0.0, 1.0);
    final t = linear.value.clamp(0.0, 1.0);
    final double scale;
    final double scrim;
    if (currentMotion == PageMotion.closing) {
      final p = 1.0 - s;
      final u = 1.0 - t;
      scale = CentreGeometry.closingUnderScale(p, sharedNav: hostWhenShared);
      scrim = CentreGeometry.closingUnderScrimAlpha(u, dark: _dark);
    } else {
      scale = CentreGeometry.openingPictureScale(s, sharedNav: hostWhenShared);
      scrim = CentreGeometry.openingScrimAlpha(t, dark: _dark);
    }
    // Crop the source rect to the visible 1/scale center window so the scaled
    // texture fits `offset & size` exactly with zero overflow and zero clip pass.
    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final srcW = imgW / scale;
    final srcH = imgH / scale;
    final src = Rect.fromLTWH((imgW - srcW) * 0.5, (imgH - srcH) * 0.5, srcW, srcH);
    final dst = offset & size;
    _imagePaint.color = const Color(0xFFFFFFFF);
    final canvas = context.canvas;
    canvas.drawImageRect(image, src, dst, _imagePaint);
    if (scrim > 0.002) {
      _scrimPaint.color = Color.fromRGBO(0, 0, 0, scrim);
      canvas.drawRect(dst, _scrimPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _CentreUnderPainter oldDelegate) => false;

  @override
  void dispose() {
    if (_listeningFrames) {
      progress.removeListener(notifyListeners);
      if (!identical(linear, progress)) linear.removeListener(notifyListeners);
      _listeningFrames = false;
    }
    _detachStaticListeners();
    _releaseLayers();
    super.dispose();
  }
}

void _setCenteredScale(Matrix4 out, double scale, Size size) {
  out.setIdentity();
  if ((scale - 1.0).abs() < 1e-6) return;
  final dx = (size.width - size.width * scale) * 0.5;
  final dy = (size.height - size.height * scale) * 0.5;
  out
    ..translateByDouble(dx, dy, 0, 1)
    ..scaleByDouble(scale, scale, 1, 1);
}
