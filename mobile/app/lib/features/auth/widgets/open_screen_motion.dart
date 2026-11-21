import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// The opening screen's motion, ported from mobile/openScreenMotion.js: the
/// pager's spring and gesture rules, and the three blobs that travel between
/// anchors as the slides turn.
abstract final class OpenScreenMotion {
  /// A drag past this share of the width turns the page.
  static const double turnDistance = 0.2;

  /// A flick faster than this (px/s) turns the page whatever the distance.
  static const double turnSpeed = 450;

  /// Resistance past the first and last slide.
  static const double rubber = 0.35;

  /// Movement before a touch becomes a drag (px).
  static const double slop = 8;

  /// Velocity is measured over the last 100 ms of samples.
  static const Duration velocityWindow = Duration(milliseconds: 100);

  /// Critically damped spring.
  static const double stiffness = 120;
  static final double damping = 2 * math.sqrt(stiffness);
  static const double _step = 1 / 240;

  /// Pages scrolled per page of parallax on a slide's photo stage, as a share
  /// of the window width.
  static const double stageParallax = 0.09;

  static const List<({double x, double y, double r})> anchors = [
    (x: 0.98, y: 0.03, r: 0.42),
    (x: 1.0, y: 1.0, r: 0.52),
    (x: -0.08, y: 0.5, r: 0.34),
  ];

  /// Minimum clearance between two blobs (px).
  static const double gap = 8;

  /// How much each blob swells (or shrinks) halfway between anchors.
  static const List<double> swell = [0.12, -0.08, 0.1];

  /// One step of the spring towards [target], integrated at 240 Hz (dt capped
  /// at 64 ms, as on the web).
  static ({double x, double v}) stepSpring(double x, double v, double target, double dt) {
    var remaining = math.min(dt, 0.064);
    while (remaining > 1e-6) {
      final h = math.min(_step, remaining);
      final a = -stiffness * (x - target) - damping * v;
      v += a * h;
      x += v * h;
      remaining -= h;
    }
    return (x: x, v: v);
  }

  /// The three blobs at pager position [pos] in a [size] window with
  /// [last] = slide count − 1. Each travels clockwise around the centre
  /// between its anchors; all shrink together if any two would touch.
  static List<({Offset centre, double radius})> blobsAt(double pos, Size size, int last) {
    final w = size.width;
    final h = size.height;
    final circles = [for (var i = 0; i < anchors.length; i++) _circleAt(i, pos, w, h, last)];
    var fit = 1.0;
    for (var i = 0; i < circles.length; i++) {
      for (var j = i + 1; j < circles.length; j++) {
        final d = (circles[i].centre - circles[j].centre).distance;
        final room = (d - gap) / (circles[i].radius + circles[j].radius);
        if (room < fit) fit = room;
      }
    }
    fit = math.max(0.15, math.min(1, fit));
    return [for (final c in circles) (centre: c.centre, radius: c.radius * fit)];
  }

  static ({Offset centre, double radius}) _circleAt(int i, double pos, double w, double h, int last) {
    final p = math.max(0.0, math.min(last.toDouble(), pos));
    final s = math.min(last - 1, p.floor());
    final t = last == 0 ? 0.0 : p - s;
    final from = anchors[(i + s) % anchors.length];
    final to = anchors[(i + s + 1) % anchors.length];
    final a = _polar(from.x, from.y);
    final b = _polar(to.x, to.y);
    var delta = b.angle - a.angle;
    while (delta <= 0) {
      delta += math.pi * 2;
    }
    final angle = a.angle + delta * t;
    final dist = a.dist + (b.dist - a.dist) * t;
    final short = math.min(w, h);
    final r = (from.r + (to.r - from.r) * t) * short * (1 + swell[i] * 4 * t * (1 - t));
    return (centre: Offset((0.5 + math.cos(angle) * dist) * w, (0.5 + math.sin(angle) * dist) * h), radius: r);
  }

  static ({double angle, double dist}) _polar(double x, double y) {
    final u = x - 0.5;
    final v = y - 0.5;
    return (angle: math.atan2(v, u), dist: math.sqrt(u * u + v * v));
  }

  /// Where a released drag settles (onPointerEnd): a fast flick turns one page
  /// in its direction; otherwise a page turns once dragged past
  /// [turnDistance]; never more than one page from where the drag began.
  /// [speed] is px/s (negative = leftwards); [released] is false for a
  /// cancelled gesture, which settles on the nearest page.
  static int settleTarget({required double pos, required double startPos, required double speed, required bool released, required int last}) {
    final moved = pos - startPos;
    int to;
    if (speed.abs() > turnSpeed) {
      to = speed < 0 ? pos.floor() + 1 : pos.ceil() - 1;
    } else if (released && moved > 0) {
      to = (pos + 1 - turnDistance).floor();
    } else if (released && moved < 0) {
      to = (pos - 1 + turnDistance).ceil();
    } else {
      to = pos.round();
    }
    to = math.max(startPos.floor() - 1, math.min(startPos.ceil() + 1, to));
    return math.max(0, math.min(last, to));
  }
}

/// Drives the opening screen's slides: spring between pages, drag with
/// rubber-banding past the ends, auto-advance every [autoAdvance] (paused
/// while dragging, while the app is in the background, and with reduced
/// motion). [position] is in pages (0 … count − 1).
class OpenScreenPager extends ChangeNotifier {
  OpenScreenPager({
    required TickerProvider vsync,
    required this.count,
    this.autoAdvance = const Duration(seconds: 4),
    this.onTarget,
  }) {
    _ticker = vsync.createTicker(_tick);
  }

  final int count;
  final Duration autoAdvance;

  /// Called when the target page changes (the screen marks it seen).
  final ValueChanged<int>? onTarget;

  late final Ticker _ticker;
  Duration? _lastElapsed;
  Timer? _autoTimer;
  bool _reduceMotion = false;
  bool _active = true;

  double _position = 0;
  double _velocity = 0;
  int _target = 0;
  _Drag? _drag;

  int get _last => count - 1;
  double get position => _position;

  /// The page the pager is heading to (the dots and the screen reader's page).
  int get index => _target;

  /// Reduced motion: no spring, no auto-advance.
  set reduceMotion(bool value) {
    if (_reduceMotion == value) return;
    _reduceMotion = value;
    _schedule();
  }

  /// Whether auto-advance may run (the app is visible and the screen shown).
  set active(bool value) {
    if (_active == value) return;
    _active = value;
    _schedule();
  }

  /// Pauses both auto-advance and any active settle spring while another
  /// screen covers the carousel so ticks never compete with route transitions.
  void pauseForCover() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (_ticker.isActive) _ticker.stop();
  }

  /// Resumes auto-advance and completes any paused settle spring on return.
  void resumeFromCover() {
    if (!_reduceMotion && (_position - _target).abs() >= 0.0004 && !_ticker.isActive) {
      _lastElapsed = null;
      unawaited(_ticker.start());
    }
    _schedule();
  }

  /// Starts the auto-advance clock (the web schedules on mount).
  void start() => _schedule();

  void goTo(int page, {double? velocity}) {
    final next = math.max(0, math.min(_last, page));
    if (next != _target) {
      _target = next;
      onTarget?.call(next);
    }
    _schedule();
    if (velocity != null) _velocity = velocity;
    if (_reduceMotion) {
      _ticker.stop();
      _position = _target.toDouble();
      _velocity = 0;
      notifyListeners();
      return;
    }
    if (!_ticker.isActive) {
      _lastElapsed = null;
      unawaited(_ticker.start());
    }
    notifyListeners();
  }

  void _tick(Duration elapsed) {
    final last = _lastElapsed;
    _lastElapsed = elapsed;
    final dt = last == null ? 1 / 60 : (elapsed - last).inMicroseconds / 1e6;
    final next = OpenScreenMotion.stepSpring(_position, _velocity, _target.toDouble(), dt);
    _position = next.x;
    _velocity = next.v;
    if ((next.x - _target).abs() < 0.0004 && next.v.abs() < 0.01) {
      _position = _target.toDouble();
      _velocity = 0;
      _ticker.stop();
    }
    notifyListeners();
  }

  void _schedule() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (autoAdvance <= Duration.zero || _reduceMotion || count < 2 || !_active || _drag != null) return;
    _autoTimer = Timer(autoAdvance, () {
      _autoTimer = null;
      if (_drag != null || !_active) return;
      goTo(_target >= _last ? 0 : _target + 1, velocity: 0);
    });
  }

  // -- Gestures (pointer events, so the slop and axis rules match the web) --

  void pointerDown(PointerDownEvent event) {
    _autoTimer?.cancel();
    _autoTimer = null;
    _drag = _Drag(event.pointer, event.position);
  }

  void pointerMove(PointerMoveEvent event, double width) {
    final drag = _drag;
    if (drag == null || drag.pointer != event.pointer) return;
    if (!drag.dragging) {
      final d = event.position - drag.down;
      if (d.dx.abs() < OpenScreenMotion.slop && d.dy.abs() < OpenScreenMotion.slop) return;
      if (d.dy.abs() > d.dx.abs()) {
        // A vertical gesture belongs to someone else.
        _drag = null;
        _schedule();
        return;
      }
      _ticker.stop();
      _velocity = 0;
      drag
        ..dragging = true
        ..startX = event.position.dx
        ..startPos = _position;
    }
    drag.addSample(event.position.dx, event.timeStamp);
    var p = drag.startPos - (event.position.dx - drag.startX) / math.max(1, width);
    if (p < 0) {
      p *= OpenScreenMotion.rubber;
    } else if (p > _last) {
      p = _last + (p - _last) * OpenScreenMotion.rubber;
    }
    _position = p;
    notifyListeners();
  }

  void pointerUp(PointerUpEvent event, double width) => _end(event.pointer, event.position.dx, event.timeStamp, width, released: true);

  void pointerCancel(PointerCancelEvent event, double width) =>
      _end(event.pointer, event.position.dx, event.timeStamp, width, released: false);

  void _end(int pointer, double x, Duration time, double width, {required bool released}) {
    final drag = _drag;
    if (drag == null || drag.pointer != pointer) {
      if (drag == null) _schedule();
      return;
    }
    _drag = null;
    if (!drag.dragging) {
      _schedule();
      return;
    }
    drag.addSample(x, time);
    final speed = released ? drag.velocity() : 0.0;
    final to = OpenScreenMotion.settleTarget(
      pos: _position,
      startPos: drag.startPos,
      speed: speed,
      released: released,
      last: _last,
    );
    goTo(to, velocity: -speed / math.max(1, width));
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _ticker.dispose();
    super.dispose();
  }
}

class _Drag {
  _Drag(this.pointer, this.down);

  final int pointer;
  final Offset down;
  bool dragging = false;
  double startX = 0;
  double startPos = 0;
  final List<({double x, Duration t})> _samples = [];

  void addSample(double x, Duration t) {
    _samples.add((x: x, t: t));
    if (_samples.length > 12) _samples.removeAt(0);
  }

  /// px/s over the last [OpenScreenMotion.velocityWindow] (velocityOf).
  double velocity() {
    if (_samples.length < 2) return 0;
    final last = _samples.last;
    var first = _samples.first;
    for (final s in _samples) {
      if (last.t - s.t <= OpenScreenMotion.velocityWindow) {
        first = s;
        break;
      }
    }
    final dt = (last.t - first.t).inMicroseconds / 1e6;
    return dt > 0 ? (last.x - first.x) / dt : 0;
  }
}
