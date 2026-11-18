import 'package:flutter/animation.dart';

/// A curve given by evenly spaced samples, read back by linear interpolation:
/// CSS `linear(...)` easing (the menu's spring) and an Android interpolator
/// sampled natively (the keyboard).
class SampledCurve extends Curve {
  SampledCurve(List<double> samples) : _samples = List.unmodifiable(samples) {
    if (_samples.length < 2) throw ArgumentError.value(samples, 'samples', 'needs at least two');
  }

  final List<double> _samples;

  @override
  double transform(double t) {
    // Overshooting curves end above 1 between samples; only the ends are fixed.
    if (t <= 0) return _samples.first;
    if (t >= 1) return _samples.last;
    return transformInternal(t);
  }

  @override
  double transformInternal(double t) {
    final position = t * (_samples.length - 1);
    final i = position.floor().clamp(0, _samples.length - 2);
    final f = position - i;
    return _samples[i] + (_samples[i + 1] - _samples[i]) * f;
  }
}
