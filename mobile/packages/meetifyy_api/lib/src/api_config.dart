import 'package:meta/meta.dart';

/// How the client talks to the Meetifyy API.
@immutable
class ApiConfig {
  const ApiConfig({
    required this.baseUrl,
    required this.userAgent,
    this.timeout = const Duration(seconds: 30),
    this.refreshTimeout = const Duration(seconds: 8),
    this.idempotencyKeys = false,
  });

  /// The `Origin` the API recognises as the installed app (CORS
  /// `NATIVE_APP_ORIGINS`): with it, auth responses carry the tokens in the
  /// body instead of cookies, and sessions are labelled as the app.
  static const nativeOrigin = 'https://localhost';

  /// The API origin; paths are absolute (`/api/...`).
  final Uri baseUrl;

  /// Sent on every request. Must contain "Android" (or the iOS equivalent):
  /// the Devices screen labels the session "Meetifyy app on Android" from it.
  final String userAgent;

  /// Per-request deadline unless a call sets its own (transport.js 30 s).
  final Duration timeout;

  /// Deadline for a token refresh (transport.js REFRESH_TIMEOUT_MS).
  final Duration refreshTimeout;

  /// Whether creates send an `Idempotency-Key` (VITE_IDEMPOTENCY_KEYS).
  final bool idempotencyKeys;
}
