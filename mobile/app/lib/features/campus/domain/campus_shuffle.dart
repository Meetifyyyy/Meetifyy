import 'dart:math' as math;

/// One session-wide seed so leaving Campus and coming back shows the same
/// order of suggested students and communities rather than reshuffling per build.
final int campusSessionShuffleSeed = math.Random().nextInt(0x7FFFFFFF);

/// Deterministic mulberry32 PRNG (`CampusPage.jsx` `makeRng`).
double Function() makeCampusRng(int seed) {
  var state = seed & 0xFFFFFFFF;
  return () {
    state = (state + 0x6D2B79F5) & 0xFFFFFFFF;
    var t = _imul(state ^ (state >>> 15), 1 | state);
    t = (t + _imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) & 0xFFFFFFFF) / 4294967296.0;
  };
}

int _imul(int a, int b) {
  final ah = (a >>> 16) & 0xFFFF;
  final al = a & 0xFFFF;
  final bh = (b >>> 16) & 0xFFFF;
  final bl = b & 0xFFFF;
  return (al * bl + (((ah * bl + al * bh) << 16) >>> 0)) & 0xFFFFFFFF;
}

/// Partial Fisher-Yates shuffle settling only the first [wanted] slots.
List<T> partialCampusShuffle<T>(
  List<T> items,
  int wanted,
  double Function() rand,
) {
  final pool = List<T>.of(items);
  final n = math.min(wanted, pool.length);
  for (var i = 0; i < n; i++) {
    final j = i + (rand() * (pool.length - i)).floor();
    final tmp = pool[i];
    pool[i] = pool[j];
    pool[j] = tmp;
  }
  return pool;
}

bool isSafeRegistrationUrl(String? raw) {
  if (raw == null) return false;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return false;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return false;
  final scheme = uri.scheme.toLowerCase();
  return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
}
