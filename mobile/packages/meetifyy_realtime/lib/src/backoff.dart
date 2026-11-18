import 'dart:math' as math;

/// The reconnection delay of socket.io-client (its `backo2`): `min × factorⁿ`
/// for the n-th attempt, moved up or down by a random share of up to [jitter],
/// capped at [max].
class Backoff {
  Backoff({
    required this.min,
    required this.max,
    this.factor = 2,
    this.jitter = 0.5,
    math.Random? random,
  }) : _random = random ?? math.Random();

  final Duration min;
  final Duration max;
  final num factor;

  /// 0 to 1 (`randomizationFactor`).
  final double jitter;
  final math.Random _random;

  /// Attempts made since the last [reset].
  int attempts = 0;

  /// The delay before the next attempt, counting it.
  Duration next() {
    var ms = min.inMilliseconds * math.pow(factor, attempts++).toDouble();
    if (jitter > 0 && jitter <= 1) {
      final rand = _random.nextDouble();
      final deviation = (rand * jitter * ms).floorToDouble();
      ms = (rand * 10).floor().isEven ? ms - deviation : ms + deviation;
    }
    return Duration(milliseconds: math.min(ms, max.inMilliseconds.toDouble()).floor());
  }

  void reset() => attempts = 0;
}
