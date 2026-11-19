import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderException;
import 'package:meetifyy_api/meetifyy_api.dart';

/// When a failed query is tried again: the web's QueryClient rule (main.jsx),
/// set on the app's [ProviderContainer] (`retry: queryRetry`).
///
/// Riverpod's own default retries any failure up to ten times, 4xx included.
/// The web stopped that: a 4xx is the server's answer, a retried 429 spends a
/// second point of the budget that refused it, and a 401 has its own refresh
/// path. So:
///
/// - never a 4xx, a cancelled request, an ended session, an undecodable body,
///   a programming error, or a dependency's failure (it retries itself);
/// - anything else (no network, a timeout, a 5xx) once, after
///   `min(30 s, 1 s × 2^attempt)` scaled by a random 0.5–1 so clients that
///   failed together do not retry together.
Duration? queryRetry(int retryCount, Object error, {math.Random? random}) {
  if (retryCount >= 1) return null;
  // A dependency's failure is retried by that provider; a programming error
  // never succeeds on a second try (Riverpod's own rule for both).
  if (error is ProviderException || error is Error) return null;
  switch (error) {
    case HttpFailure(:final status) when status >= 400 && status < 500:
      return null;
    case CancelledFailure() || SessionExpiredFailure() || DecodeFailure():
      return null;
  }
  final base = math.min(30000, 1000 * math.pow(2, retryCount)).toDouble();
  final jitter = 0.5 + (random ?? _random).nextDouble() * 0.5;
  return Duration(milliseconds: (base * jitter).round());
}

final _random = math.Random();
