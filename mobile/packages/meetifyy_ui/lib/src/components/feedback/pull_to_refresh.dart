import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../theme/theme_x.dart';
import '../sheet/sheet_drag_gesture.dart';

/// What a pull reveals above the screen (PullToRefresh.jsx `surface`).
enum PullSurface {
  /// The app background: screens of cards on it (Home, Notifications).
  canvas,

  /// The page's own surface colour: screens that are one opaque surface
  /// (Messages, Profile), so the pull does not open a band of canvas.
  sheet,
}

/// Where a pull is (usePullToRefresh `phase`).
enum PullPhase { idle, pulling, ready, refreshing }

/// The numbers of the installed app's pull-to-refresh
/// (platform/capacitor/pull-to-refresh).
abstract final class PullMetrics {
  /// Pulled distance at which releasing refreshes (`TRIGGER_DISTANCE`).
  static const double trigger = 72;

  /// The most the content moves, however far the finger goes (`MAX_PULL`).
  static const double maxPull = 120;

  /// The refreshing state is held at least this long (`MIN_REFRESH_MS`).
  static const minRefresh = Duration(milliseconds: 450);

  /// The ring's diameter: the one size every pull-to-refresh draws (Home's,
  /// owner 2026-11-26). Screens never choose their own; the workspace rule
  /// check (conventions.dart) rejects a `size:` on the ring or the pull.
  static const double ringSize = 30;

  /// The ring's slot: the ring centred in a square this big.
  static const double slotSize = 44;

  /// Movement before a touch is judged vertical or sideways (`AXIS_SLOP_PX`).
  static const double axisSlop = 8;

  /// Every part settles with one spring (`SPRING`), the indicator's opacity
  /// over 0.2 s linear.
  static const settle = Duration(milliseconds: 320);
  static const settleCurve = Cubic(0.22, 1, 0.36, 1);
  static const fade = Duration(milliseconds: 200);

  /// The rubber band (`damp`): attached near the top, more reluctant the
  /// further it stretches, never past [maxPull].
  static double damp(double delta) => delta <= 0 ? 0 : maxPull * (1 - math.exp(-delta / (maxPull * 0.9)));

  /// Inverse of [damp], used to continue a pull smoothly if re-grabbed mid-settle.
  static double undamp(double distance) {
    if (distance <= 0) return 0;
    final ratio = (distance / maxPull).clamp(0.0, 0.995);
    return -maxPull * 0.9 * math.log(1 - ratio);
  }
}

/// Starts a screen's refresh from code, indicator and all (the Home logo):
/// `controller.refresh()`.
///
/// Also exposes [pullDistance] (logical px, `0..PullMetrics.maxPull`) so
/// screens with edge-to-edge covers (Profile, Community) can stretch and blur
/// their cover seamlessly in step with the pull gesture.
class PullToRefreshController {
  _PullToRefreshState? _state;
  final ValueNotifier<double> _pullDistance = ValueNotifier<double>(0);

  /// Live pulled distance in logical pixels (`0` at rest).
  ValueListenable<double> get pullDistance => _pullDistance;

  bool get isRefreshing => _state?._phase == PullPhase.refreshing;

  void _setDistance(double value) {
    final clamped = math.max(0.0, value);
    if ((_pullDistance.value - clamped).abs() > 0.01 || (clamped == 0 && _pullDistance.value != 0)) {
      _pullDistance.value = clamped;
    }
  }

  /// Runs a refresh as if pulled; [reload] replaces the screen's `onRefresh`
  /// for this one. With the gesture switched off it still reloads, without
  /// the indicator. Completes when the reload does.
  Future<void> refresh([Future<void> Function()? reload]) {
    final state = _state;
    if (state == null) return reload?.call() ?? Future.value();
    return state._trigger(reload);
  }
}

/// Pull-to-refresh for a screen's primary scroll view (the installed app's
/// PullToRefresh.jsx and usePullToRefresh.js): wrap the screen and give it
/// the screen's reload.
///
/// A touch at the top of the list that moves down by 8 px (more down than
/// sideways) becomes a pull: the content follows the finger on a rubber band,
/// the gradient ring draws itself as it comes into view and pulses once when
/// a release would refresh (72 px). Released there, the content rests 72 px
/// down with the ring spinning until the reload is done (at least 0.45 s),
/// then everything springs back. A second pull while refreshing is ignored.
///
/// Nested scrollers keep their gestures: a touch on a list scrolled away from
/// its top, or a sideways or upward movement, is theirs. Offline, a pull that
/// would refresh calls [onOffline] instead and settles, leaving the content
/// as it is.
class PullToRefresh extends StatefulWidget {
  const PullToRefresh({
    super.key,
    required this.onRefresh,
    required this.child,
    this.enabled = true,
    this.surface = PullSurface.canvas,
    this.controller,
    this.isOnline,
    this.onOffline,
    this.topOffset = 0,
    this.ringGap = 0,
    this.ringBackdrop,
    this.ringTrack,
    this.moveContent = true,
  });

  /// False: only the ring comes down; the content stays where it is.
  final bool moveContent;

  /// A filled disc behind the ring (for screens where the ring comes out over
  /// a colour block or busy content); null draws no disc.
  final Color? ringBackdrop;

  /// The ring's track path colour; null keeps the theme's muted border.
  final Color? ringTrack;

  final Future<void> Function() onRefresh;
  final Widget child;
  final bool enabled;
  final PullSurface surface;
  final PullToRefreshController? controller;

  /// Asked when a pull would refresh; null counts as online.
  final bool Function()? isOnline;

  /// Called instead of refreshing when [isOnline] says no.
  final VoidCallback? onOffline;

  /// Top inset (logical px) below which the pull ring emerges, used when
  /// [PullToRefresh] sits behind an overlaid header such as `HomeHeader`.
  final double topOffset;

  /// Extra room (logical px) between the ring and the content's top edge, for
  /// screens whose first row starts flush with the pull (the post view).
  final double ringGap;

  @override
  State<PullToRefresh> createState() => _PullToRefreshState();
}

class _PullToRefreshState extends State<PullToRefresh> with TickerProviderStateMixin {
  /// The pulled distance as drawn this frame (logical px, down positive).
  late final AnimationController _distance = AnimationController.unbounded(vsync: this);

  /// The indicator's opacity.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: PullMetrics.fade,
    animationBehavior: AnimationBehavior.preserve,
  );

  /// The ring's progress, synced continuously with [_distance].
  final _progress = ValueNotifier<double>(0);

  /// Where the distance is headed (the finger's, or a settle's target).
  double _target = 0;

  /// Residual damped delta when a user re-grabs mid-settle so the pull
  /// continues seamlessly instead of jumping back toward 0.
  double _regrabBaseDelta = 0;

  PullPhase _phase = PullPhase.idle;
  bool _active = false;

  /// Keeps the spinning gradient arc alive while the ring fades & glides
  /// back behind the header after a refresh completes.
  bool _settlingFromRefresh = false;
  Timer? _hold;

  /// The last metrics of each vertical scrollable inside, to tell whether a
  /// touch lands on content scrolled away from its top.
  final _scrolls = <BuildContext, ScrollMetrics>{};

  /// How much of the status bar lies over this pull's top edge on screen.
  ///
  /// The ring must come out at the content's top edge, or below the status
  /// bar when the content runs beneath it. That was read from
  /// `MediaQuery.padding.top`, which says what the SCREEN's top inset is, not
  /// whether this box reaches it: under a fixed header (Campus, Events,
  /// Directory, Confessions) the padding still carried the status bar, and
  /// the ring came out that far down inside the content. Measured instead,
  /// from where the box actually is.
  double _statusOverlap = 0;

  void _measureEdge() {
    if (!mounted) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final status = MediaQueryData.fromView(View.of(context)).padding.top;
    final overlap = math.max(0.0, status - top);
    if ((overlap - _statusOverlap).abs() > 0.5) {
      setState(() => _statusOverlap = overlap);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.controller?._state = this;
    _distance.addListener(_syncProgressFromDistance);
    _fade.addStatusListener(_handleFadeStatus);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureEdge());
  }

  void _syncProgressFromDistance() {
    final d = math.max(0.0, _distance.value);
    widget.controller?._setDistance(d);
    final next = (d / PullMetrics.trigger).clamp(0.0, 1.0);
    if ((_progress.value - next).abs() > 0.0005) {
      _progress.value = next;
    }
  }

  void _handleFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _settlingFromRefresh && mounted) {
      setState(() => _settlingFromRefresh = false);
    }
  }

  @override
  void didUpdateWidget(PullToRefresh oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (oldWidget.controller?._state == this) {
        oldWidget.controller?._setDistance(0);
        oldWidget.controller?._state = null;
      }
      widget.controller?._state = this;
      widget.controller?._setDistance(_distance.value);
    }
  }

  @override
  void dispose() {
    if (widget.controller?._state == this) {
      widget.controller?._setDistance(0);
      widget.controller?._state = null;
    }
    _hold?.cancel();
    _distance
      ..removeListener(_syncProgressFromDistance)
      ..dispose();
    _fade
      ..removeStatusListener(_handleFadeStatus)
      ..dispose();
    _progress.dispose();
    super.dispose();
  }

  // -- Motion ------------------------------------------------------------------

  /// Moves the pull to [value]: with the finger while [dragging], else on the
  /// settle spring (opacity linear).
  void _moveTo(double value, {required bool dragging}) {
    _target = math.max(0.0, value);
    final opacity = math.min(1.0, _target / 26);
    if (dragging) {
      _distance.value = _target;
      _fade.value = opacity;
      _progress.value = math.min(1.0, _target / PullMetrics.trigger);
    } else {
      unawaited(_distance.animateTo(_target, duration: PullMetrics.settle, curve: PullMetrics.settleCurve));
      unawaited(_fade.animateTo(opacity, duration: PullMetrics.fade, curve: Curves.linear));
    }
  }

  void _setPhase(PullPhase phase) {
    if (_phase == phase || !mounted) return;
    setState(() => _phase = phase);
  }

  void _settle({bool fromRefresh = false}) {
    _active = false;
    _regrabBaseDelta = 0;
    if (!mounted) return;
    if (fromRefresh && !_settlingFromRefresh) {
      setState(() => _settlingFromRefresh = true);
    }
    _moveTo(0, dragging: false);
    _setPhase(PullPhase.idle);
  }

  Future<void> _runRefresh([Future<void> Function()? reload]) async {
    if (_phase == PullPhase.refreshing) return;
    _active = false;
    _regrabBaseDelta = 0;
    if (_settlingFromRefresh && mounted) {
      setState(() => _settlingFromRefresh = false);
    }
    _setPhase(PullPhase.refreshing);
    _moveTo(PullMetrics.trigger, dragging: false);
    var held = false;
    var done = false;
    _hold?.cancel();
    _hold = Timer(PullMetrics.minRefresh, () {
      held = true;
      if (done) _settle(fromRefresh: true);
    });
    try {
      await (reload ?? widget.onRefresh)();
    } on Object {
      // A failed refresh settles like a successful one: the screen reports
      // its own errors; the indicator must never stay up.
    } finally {
      done = true;
      if (held) _settle(fromRefresh: true);
    }
  }

  Future<void> _trigger(Future<void> Function()? reload) {
    _measureEdge();
    if (!widget.enabled) return (reload ?? widget.onRefresh)();
    return _runRefresh(reload);
  }

  // -- Gesture -----------------------------------------------------------------

  bool _record(BuildContext? context, ScrollMetrics metrics) {
    if (context != null && metrics.axis == Axis.vertical) _scrolls[context] = metrics;
    return false;
  }

  bool _canArm(Offset position) {
    if (!mounted || !widget.enabled || _phase == PullPhase.refreshing) return false;
    _scrolls.removeWhere((context, _) => !context.mounted);
    for (final MapEntry(key: context, value: metrics) in _scrolls.entries) {
      if (metrics.pixels <= metrics.minScrollExtent + 0.5) continue;
      final box = context.findRenderObject();
      if (box is RenderBox && box.hasSize && (Offset.zero & box.size).contains(box.globalToLocal(position))) {
        return false;
      }
    }
    return true;
  }

  void _onStart() {
    _measureEdge();
    _active = true;
    final current = math.max(0.0, _distance.value);
    if (current > 0.5) {
      _distance.stop();
      _fade.stop();
      _regrabBaseDelta = PullMetrics.undamp(current);
      if (_settlingFromRefresh && mounted) {
        setState(() => _settlingFromRefresh = false);
      }
    } else {
      _regrabBaseDelta = 0;
    }
  }

  /// [delta]: the finger's travel since it landed, down positive.
  void _onUpdate(double delta) {
    if (!_active) return;
    final effective = delta + _regrabBaseDelta;
    if (effective <= 0) {
      // Back above where it started: the pull is over for this touch.
      if (_target != 0) {
        _moveTo(0, dragging: false);
        _setPhase(PullPhase.idle);
      }
      _active = false;
      _regrabBaseDelta = 0;
      return;
    }
    final damped = PullMetrics.damp(effective);
    _moveTo(damped, dragging: true);
    _setPhase(damped >= PullMetrics.trigger ? PullPhase.ready : PullPhase.pulling);
  }

  void _onEnd(double _) {
    if (!_active) return;
    _active = false;
    _regrabBaseDelta = 0;
    if (_target == 0) return;
    if (_target < PullMetrics.trigger) return _settle();
    if (!(widget.isOnline?.call() ?? true)) {
      widget.onOffline?.call();
      return _settle();
    }
    unawaited(_runRefresh());
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    final edge = math.max(widget.topOffset, _statusOverlap);
    final dial = RefreshRing(
      progress: _progress,
      armed: _phase == PullPhase.ready,
      refreshing: _phase == PullPhase.refreshing || _settlingFromRefresh,
      backdrop: widget.ringBackdrop,
      track: widget.ringTrack,
    );
    final Widget ring = SizedBox.square(dimension: PullMetrics.slotSize, child: Center(child: dial));
    final content = AnimatedBuilder(
      animation: _distance,
      child: RepaintBoundary(child: widget.child),
      builder: (context, child) => widget.moveContent
          ? Transform.translate(offset: Offset(0, math.max(0, _distance.value)), child: child)
          : child!,
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => _record(n.context, n.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => _record(n.context, n.metrics),
        child: SheetDragDetector(
          create: () => SheetDragRecognizer(
            claimDown: PullMetrics.axisSlop,
            yieldSideways: PullMetrics.axisSlop,
            yieldUp: -PullMetrics.axisSlop,
            rebaseOnClaim: false,
            debugOwner: this,
          ),
          canArm: _canArm,
          onStart: _onStart,
          onUpdate: _onUpdate,
          onEnd: _onEnd,
          child: Stack(
            clipBehavior: Clip.none,
            fit: StackFit.passthrough,
            children: [
              if (widget.surface == PullSurface.sheet)
                // Parked above the top edge and moved with the content, so the
                // page reads as one surface being pulled.
                Positioned(
                  top: widget.topOffset - PullMetrics.maxPull,
                  left: 0,
                  right: 0,
                  height: PullMetrics.maxPull,
                  child: AnimatedBuilder(
                    animation: _distance,
                    child: ColoredBox(color: colors.surfaceScreen(width)),
                    builder: (context, gap) {
                      final d = math.max(0.0, _distance.value);
                      if (d == 0) return const SizedBox.shrink();
                      return Transform.translate(offset: Offset(0, d), child: gap);
                    },
                  ),
                ),
              content,
              // The ring comes out from under the content's top edge (or the
              // status bar, when the content runs beneath it) and is clipped
              // there: it never shows over the status bar or a header.
              Positioned(
                top: edge,
                left: 0,
                right: 0,
                height: PullMetrics.maxPull + 10,
                child: IgnorePointer(
                  child: ClipRect(
                    child: AnimatedBuilder(
                      animation: Listenable.merge([_distance, _fade]),
                      child: RepaintBoundary(child: Center(child: ring)),
                      builder: (context, ring) {
                        final d = math.max(0.0, _distance.value);
                        final opacity = _fade.value.clamp(0.0, 1.0);
                        if (opacity == 0 || d == 0 && _phase == PullPhase.idle) return const SizedBox.shrink();
                        final scale = 0.6 + 0.4 * math.min(1.0, d / 40);
                        return Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            height: PullMetrics.slotSize,
                            child: Opacity(
                              opacity: opacity,
                              child: Transform(
                                alignment: Alignment.center,
                                transform: Matrix4.translationValues(0, d - 54 - widget.ringGap, 0)..scaleByDouble(scale, scale, 1, 1),
                                child: ring,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The pull's ring (PullToRefresh.module.css `.dial`): a [PullMetrics.ringSize] ring, a muted
/// track under an arc in the wordmark's cyan-to-blue-to-violet.
///
/// While pulling it draws itself from twelve o'clock as [progress] goes to 1
/// and the whole dial turns by up to 270°; [armed] pulses it once
/// (1 → 1.14 → 1 over 0.34 s). [refreshing] spins it every 0.9 s while the
/// arc lengthens and shortens every 1.5 s. Reduced motion: no pulse or spin,
/// a still two-thirds arc while refreshing.
class RefreshRing extends StatefulWidget {
  const RefreshRing({
    super.key,
    required this.progress,
    this.armed = false,
    this.refreshing = false,
    this.backdrop,
    this.track,
  });

  /// 0 to 1: how much of the ring is drawn while pulling.
  final ValueListenable<double> progress;
  final bool armed;
  final bool refreshing;

  /// See [PullToRefresh.ringBackdrop] and [PullToRefresh.ringTrack].
  final Color? backdrop;
  final Color? track;

  @override
  State<RefreshRing> createState() => _RefreshRingState();
}

class _RefreshRingState extends State<RefreshRing> with TickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
    animationBehavior: AnimationBehavior.preserve,
  );
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
    animationBehavior: AnimationBehavior.preserve,
  );
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    _sync(armedNow: false);
  }

  @override
  void didUpdateWidget(RefreshRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync(armedNow: widget.armed && !oldWidget.armed);
  }

  void _sync({required bool armedNow}) {
    if (armedNow && !_reduced) unawaited(_pulse.forward(from: 0));
    if (widget.refreshing && !_reduced) {
      if (!_spin.isAnimating) {
        _spin.value = 0;
        unawaited(_spin.repeat());
        _breathe.value = 0;
        unawaited(_breathe.repeat());
      }
    } else if (_spin.isAnimating || _breathe.isAnimating) {
      _spin.stop();
      _breathe.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    _spin.dispose();
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: PullMetrics.ringSize,
      child: CustomPaint(
        painter: _RingPainter(
          progress: widget.progress,
          pulse: _pulse,
          spin: _spin,
          breathe: _breathe,
          refreshing: widget.refreshing,
          reduced: _reduced,
          track: widget.track ?? context.colors.border,
          backdrop: widget.backdrop,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.progress,
    required this.pulse,
    required this.spin,
    required this.breathe,
    required this.refreshing,
    required this.reduced,
    required this.track,
    this.backdrop,
  }) : super(repaint: Listenable.merge([progress, pulse, spin, breathe]));

  final Color? backdrop;

  /// The disc's radius in the 36-unit box: the ring (r 15) plus a margin.
  static const double _discRadius = 19.5;

  final ValueListenable<double> progress;
  final Animation<double> pulse;
  final Animation<double> spin;
  final Animation<double> breathe;
  final bool refreshing;
  final bool reduced;
  final Color track;

  // The SVG's numbers (viewBox 36): r 15, stroke 1.75, dash 94.2.
  static const double _box = 36;
  static const double _radius = 15;
  static const double _stroke = 1.75;
  static const double _dash = 94.2;
  static const _easeInOut = Cubic(0.42, 0, 0.58, 1);
  static const _armCurve = Cubic(0.34, 1.4, 0.5, 1);
  /// The arc element is turned -90° (it starts at twelve o'clock) and its
  /// top-left to bottom-right gradient with it: bottom-left to top-right, in
  /// the circle's box (3..33).
  static final _arcShader = ui.Gradient.linear(
    const Offset(3, 33),
    const Offset(33, 3),
    const [Color(0xFF00C3FF), Color(0xFF2E7BFF), Color(0xFF5C47FA)],
    const [0, 0.55, 1],
  );

  /// ptrBreathe: the dash offset 86 → 30 → 86, ease-in-out each way.
  static double _breatheOffset(double t) => t < 0.5
      ? 86 + (30 - 86) * _easeInOut.transform(t / 0.5)
      : 30 + (86 - 30) * _easeInOut.transform((t - 0.5) / 0.5);

  /// ptrArm: 1 → 1.14 at 45 % → 1, each segment on the arming curve.
  static double _armScale(double t) => t < 0.45
      ? 1 + 0.14 * _armCurve.transform(t / 0.45)
      : 1.14 - 0.14 * _armCurve.transform((t - 0.45) / 0.55);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / _box;
    final double turn;
    final double length;
    if (refreshing) {
      turn = reduced ? 0 : spin.value * 2 * math.pi;
      length = _dash - (reduced ? 30 : _breatheOffset(breathe.value));
    } else {
      final p = progress.value.clamp(0.0, 1.0);
      turn = p * 1.5 * math.pi;
      length = _dash * p;
    }
    final scale = pulse.isAnimating ? _armScale(pulse.value) : 1.0;

    canvas
      ..save()
      ..scale(s)
      ..translate(_box / 2, _box / 2)
      ..rotate(turn)
      ..scale(scale)
      ..translate(-_box / 2, -_box / 2);
    const centre = Offset(_box / 2, _box / 2);
    if (backdrop != null) {
      canvas.drawCircle(centre, _discRadius, Paint()..color = backdrop!);
    }
    canvas.drawCircle(
      centre,
      _radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..color = track,
    );
    if (length > 0) {
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = _stroke
        ..strokeCap = StrokeCap.round
        ..shader = _arcShader;
      canvas.drawArc(Rect.fromCircle(center: centre, radius: _radius), -math.pi / 2, length / _radius, false, arc);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.refreshing != refreshing ||
      old.reduced != reduced ||
      old.track != track ||
      old.backdrop != backdrop ||
      old.progress != progress;
}
