import 'package:flutter/widgets.dart';

/// [inner] without the jump after a stall: time the app spent blocked (Android
/// starting the keyboard, a collection) is not played, so the motion goes on
/// from where it was last seen.
///
/// Only stalls of a few frames: a longer gap is the app coming back, and a
/// steady slow frame rate must still end on time.
class SteadySimulation extends Simulation {
  SteadySimulation(this.inner) : super(tolerance: inner.tolerance);

  final Simulation inner;

  static const double _frame = 1 / 60;
  static const double _stall = 0.028;
  static const double _longest = 0.15;

  /// The most time dropped in one run.
  static const double _budget = 0.2;

  double _last = 0;
  double _dropped = 0;

  double _played(double time) {
    final gap = time - _last;
    if (gap > _stall && gap < _longest && _dropped < _budget) _dropped += gap - _frame;
    if (gap > 0) _last = time;
    return time - _dropped;
  }

  @override
  double x(double time) => inner.x(_played(time));

  @override
  double dx(double time) => inner.dx(_played(time));

  @override
  bool isDone(double time) => inner.isDone(_played(time));
}

/// From [from] to [to] at an even pace, taking [duration]: what a controller
/// plays when it is not given a simulation.
class LinearSimulation extends Simulation {
  LinearSimulation({required this.from, required this.to, required Duration duration})
      : _seconds = duration.inMicroseconds / Duration.microsecondsPerSecond;

  final double from;
  final double to;
  final double _seconds;

  @override
  double x(double time) => time >= _seconds ? to : from + (to - from) * time / _seconds;

  @override
  double dx(double time) => time >= _seconds ? 0 : (to - from) / _seconds;

  @override
  bool isDone(double time) => time >= _seconds;
}

/// A route whose own opening and closing never skips ahead.
///
/// What it shows is built in its first frame, and after a pause the phone's
/// graphics take a frame to wake up: without this the motion jumps by as long.
mixin SteadyRoute<T> on TransitionRoute<T> {
  @override
  Simulation? createSimulation({required bool forward}) {
    // Already gone (a sheet thrown off the screen): closes at once.
    if (!forward && controller!.reverseDuration == Duration.zero) return null;
    final full = forward ? transitionDuration : reverseTransitionDuration;
    final from = controller!.value;
    final to = forward ? 1.0 : 0.0;
    final left = full * (to - from).abs();
    if (left == Duration.zero) return null;
    return SteadySimulation(LinearSimulation(from: from, to: to, duration: left));
  }
}
