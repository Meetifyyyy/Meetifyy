import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../lifecycle/frame_report.dart';

/// One keyboard animation as Android reported it when it started
/// (KeyboardChannel.kt), heights in logical pixels.
@immutable
class ImeAnimation {
  const ImeAnimation({
    required this.to,
    required this.duration,
    required this.startedAt,
    this.curve,
  });

  /// The keyboard's inset when the animation ends.
  final double to;
  final Duration duration;

  /// When it started, on the monotonic clock Flutter's frame times use.
  final Duration startedAt;

  /// The animation's own interpolator; null: the IME's usual curve.
  final Curve? curve;
}

/// A curve given by evenly spaced samples, read back by linear interpolation
/// (the IME's interpolator, sampled natively).
class SampledCurve extends Curve {
  SampledCurve(List<double> samples) : _samples = List.unmodifiable(samples) {
    if (_samples.length < 2) throw ArgumentError.value(samples, 'samples', 'needs at least two');
  }

  final List<double> _samples;

  @override
  double transformInternal(double t) {
    final position = t * (_samples.length - 1);
    final i = position.floor().clamp(0, _samples.length - 2);
    final f = position - i;
    return _samples[i] + (_samples[i + 1] - _samples[i]) * f;
  }
}

/// The keyboard's inset for each frame, predicted from the start of each IME
/// animation (R-16, mobile/docs/03-architecture.md §12).
///
/// Flutter's own inset reaches the screen a frame or two after the keyboard
/// has moved, so a surface on it trails the keyboard. Given when an animation
/// started, its duration and its curve, the keyboard's position at the moment
/// a frame will be shown can be computed instead: the frame's vsync time less
/// [lag], how far the keyboard on the screen trails that clock. Without an
/// animation (a floating or hardware keyboard, a jump) it follows the
/// reported inset. After an animation it holds the final value until the
/// reported inset has caught up, so it never steps back to a stale one.
class KeyboardMotion extends ChangeNotifier implements ValueListenable<double> {
  KeyboardMotion({this.lag = defaultLag});

  /// Measured on the I2208 (2026-11-18) by screen recording against the
  /// keyboard: see docs/reference/keyboard.md.
  static const defaultLag = Duration(milliseconds: 31);

  /// How far the keyboard on the screen trails a frame's vsync time measured
  /// from the animation's reported start: the IME's first moving frame comes
  /// after its start is reported, and each of our frames is shown after its
  /// vsync.
  Duration lag;

  double _value = 0;
  ImeAnimation? _animation;
  double _from = 0;
  double _reported = 0;

  /// After an animation: reported values are ignored until one is this close.
  double? _awaiting;

  /// The last opening and closing animations as reported, for the Component
  /// Lab's keyboard readout (development builds).
  ImeAnimation? lastShow;
  ImeAnimation? lastHide;

  @override
  double get value => _value;

  /// An animation is being followed.
  bool get animating => _animation != null;

  void _set(double value) {
    if (value == _value) return;
    _value = value;
    notifyListeners();
  }

  /// The inset Flutter reports for the window (`viewInsets.bottom`).
  void reported(double inset) {
    _reported = inset;
    if (_animation != null) return;
    final awaiting = _awaiting;
    if (awaiting != null) {
      if ((inset - awaiting).abs() > 1) return;
      _awaiting = null;
    }
    _set(inset);
  }

  /// An IME animation started. It runs from wherever the inset is now, so a
  /// reversal mid-way continues from what is on the screen.
  void start(ImeAnimation animation) {
    if (animation.to > _value) {
      lastShow = animation;
    } else {
      lastHide = animation;
    }
    if (animation.duration <= Duration.zero) {
      _animation = null;
      _settle(animation.to);
      return;
    }
    _from = _value;
    _animation = animation;
  }

  /// The animation's last frame has been reported; [height] is where the
  /// keyboard is now.
  void end(double height) {
    _animation = null;
    _settle(height);
  }

  void _settle(double height) {
    _awaiting = (height - _reported).abs() > 1 ? height : null;
    _set(height);
  }

  /// The frame with vsync time [frameTime] is being built. Returns whether
  /// an animation is still running.
  bool tick(Duration frameTime) {
    final animation = _animation;
    if (animation == null) return false;
    final t = progress(animation, frameTime - lag);
    final eased = (animation.curve ?? Motion.keyboardCurve).transform(t);
    _set(_from + (animation.to - _from) * eased);
    if (t < 1) return true;
    // Held at its end until the platform reports the end.
    return false;
  }

  /// How far [animation] is at [time], 0 to 1.
  static double progress(ImeAnimation animation, Duration time) {
    final elapsed = (time - animation.startedAt).inMicroseconds;
    return (elapsed / animation.duration.inMicroseconds).clamp(0.0, 1.0);
  }
}

/// The app's keyboard prediction. One per app, driven by [KeyboardMotionHost].
final keyboardMotionProvider = Provider<KeyboardMotion>((ref) {
  final motion = KeyboardMotion();
  ref.onDispose(motion.dispose);
  return motion;
});

/// Feeds [keyboardMotionProvider] from the native IME events, Flutter's frame
/// clock and the reported inset, and provides it to the design system as
/// [KeyboardInset]. Place it above the navigator.
class KeyboardMotionHost extends ConsumerStatefulWidget {
  const KeyboardMotionHost({super.key, required this.child, this.channel = const MethodChannel(channelName)});

  static const channelName = 'app.meetifyy/keyboard';

  final MethodChannel channel;
  final Widget child;

  @override
  ConsumerState<KeyboardMotionHost> createState() => _KeyboardMotionHostState();
}

class _KeyboardMotionHostState extends ConsumerState<KeyboardMotionHost>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final KeyboardMotion _motion = ref.read(keyboardMotionProvider);
  late final Ticker _ticker = createTicker(_onTick);
  bool _logged = false;
  Duration _startedAt = Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.channel.setMethodCallHandler(_onCall);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _report();
  }

  @override
  void didChangeMetrics() => _report();

  void _report() {
    final view = View.maybeOf(context);
    if (view == null) return;
    _motion.reported(view.viewInsets.bottom / view.devicePixelRatio);
  }

  double get _ratio => View.maybeOf(context)?.devicePixelRatio ?? 1;

  Future<void> _onCall(MethodCall call) async {
    if (!mounted) return;
    final args = call.arguments;
    if (args is! Map) return;
    switch (call.method) {
      case 'start':
        final to = args['to'];
        final duration = args['duration'];
        final startedAt = args['startedAt'];
        if (to is! num || duration is! num || startedAt is! num) return;
        final samples = args['curve'];
        _motion.start(
          ImeAnimation(
            to: to / _ratio,
            duration: Duration(milliseconds: duration.toInt()),
            startedAt: Duration(microseconds: startedAt ~/ 1000),
            curve: samples is List && samples.length >= 2
                ? SampledCurve([for (final s in samples) (s as num).toDouble()])
                : null,
          ),
        );
        _logged = false;
        _startedAt = Duration(microseconds: startedAt ~/ 1000);
        if (_motion.animating && !_ticker.isActive) unawaited(_ticker.start());
      case 'end':
        final height = args['height'];
        if (height is! num) return;
        _motion.end(height / _ratio);
    }
  }

  void _onTick(Duration _) {
    final frameTime = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    if (FrameReport.enabled && !_logged) {
      _logged = true;
      // The two clocks must share a base (CLOCK_MONOTONIC): a sane value is
      // a frame or two.
      final ms = (frameTime - _startedAt).inMicroseconds / 1000;
      debugPrint('meetifyy keyboard: first frame ${ms.toStringAsFixed(1)} ms after the start, lag ${_motion.lag.inMilliseconds} ms');
    }
    if (!_motion.tick(frameTime)) _ticker.stop();
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeyboardInset(inset: _motion, child: widget.child);
}
