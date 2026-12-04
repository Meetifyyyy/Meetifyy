import 'package:meta/meta.dart';

import 'json_reader.dart';

/// The native session's credentials, as the API returns them to the app
/// (`accessToken`, `refreshToken`, `expiresIn`, `sessionId`).
@immutable
class SessionTokens {
  const SessionTokens({
    required this.accessToken,
    required this.accessExpiresAt,
    required this.refreshToken,
    this.sessionId,
  });

  /// Reads the tokens from a login/refresh/adopt body received at [now].
  /// [previousSessionId] is kept when a body omits the id. Returns null when
  /// the body carries no usable token pair (e.g. a web-shaped response).
  static SessionTokens? fromBody(Map<String, Object?> body, DateTime now, {String? previousSessionId}) {
    final access = JsonReader.stringOrNull(body, 'accessToken');
    final refresh = JsonReader.stringOrNull(body, 'refreshToken');
    if (access == null || access.isEmpty || refresh == null || refresh.isEmpty) return null;
    final seconds = JsonReader.numOrNull(body, 'expiresIn') ?? 3600;
    return SessionTokens(
      accessToken: access,
      accessExpiresAt: now.add(Duration(milliseconds: (seconds * 1000).round())),
      refreshToken: refresh,
      sessionId: JsonReader.stringOrNull(body, 'sessionId') ?? previousSessionId,
    );
  }

  final String accessToken;
  final DateTime accessExpiresAt;
  final String refreshToken;

  /// `x-session-id`: identifies this device's session row (Devices, revoke).
  final String? sessionId;

  /// Whether the access token can still be sent: at least [margin] left
  /// (sessionSource.js uses 2 minutes at launch).
  bool isAccessUsable(DateTime now, {Duration margin = const Duration(minutes: 2)}) =>
      accessExpiresAt.isAfter(now.add(margin));
}

/// Signs a subject with a key that cannot leave this device, as the
/// [deviceProofHeader] value the API checks. Null when it cannot sign: never
/// throws, and a sign-in then simply is not tied to the device.
typedef DeviceProver = Future<String?> Function(String subject);

const deviceProofHeader = 'x-device-proof';

/// Where the app keeps the session (secure storage). Implemented by the app;
/// the API client only reads, saves after a rotation, and clears on refusal.
abstract interface class SessionCredentials {
  Future<SessionTokens?> read();

  /// Must complete only once the tokens are durably stored: a rotated refresh
  /// token used before it is saved, then lost to a kill, revokes the session
  /// family on its next use (R-05).
  Future<void> save(SessionTokens tokens);

  Future<void> clear();
}
