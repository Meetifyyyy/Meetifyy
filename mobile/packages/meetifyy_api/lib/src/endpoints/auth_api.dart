import '../api_client.dart';
import '../models/current_user.dart';
import '../transport/api_failure.dart';
import '../transport/json_reader.dart';
import '../transport/refresh_coordinator.dart';
import '../transport/request_flags.dart';
import '../transport/session_credentials.dart';

/// `/api/auth/*` (core/api/endpoints.js `auth`): log in, restore, refresh at
/// launch, log out, password reset; sign-up joins in P3.
class AuthApi {
  AuthApi(this._client, {DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final ApiClient _client;
  final DateTime Function() _clock;

  /// `POST /api/auth/login`. Stores the session (awaited) before returning,
  /// so nothing can use a token pair that a kill could still lose.
  ///
  /// [timezone] (IANA, e.g. "Asia/Kolkata") only formats the time in the
  /// "new sign-in" email.
  Future<SessionProfile> login({required String identifier, required String password, String? timezone}) async {
    final body = await _client.post(
      '/api/auth/login',
      ApiClient.objectBody,
      body: {'identifier': identifier, 'password': password, if (timezone != null && timezone.isNotEmpty) 'timezone': timezone},
      flags: const RequestFlags(public: true),
    );
    final tokens = SessionTokens.fromBody(body, _clock());
    if (tokens == null) {
      // A web-shaped answer: the API did not recognise this client's Origin.
      throw const DecodeFailure('Login answered without native session tokens');
    }
    final profile = _profile(body);
    await _client.credentials.save(tokens);
    return profile;
  }

  /// `GET /api/auth/session`: the signed-in profile. Answered once from the
  /// launch refresh's profile when it is still fresh (transport.js boot
  /// profile), saving a round trip at start-up.
  Future<SessionProfile> session() async {
    final boot = await _client.refresh.takeBootProfile();
    if (boot != null) return _profile(boot);
    return _client.get('/api/auth/session', _profileOf);
  }

  /// `GET /api/auth/session` from the server, never the boot profile: whether
  /// this session is still valid. A 401 goes through the client's refusal
  /// path, which signs the app out (the realtime `session:revoked` check).
  Future<SessionProfile> verify() => _client.get('/api/auth/session', _profileOf);

  /// The launch refresh (local-first boot): rotates the session and, with
  /// [includeProfile], carries the profile for the next [session] call.
  Future<RefreshOutcome> refresh({bool includeProfile = false}) => _client.refresh.refresh(includeProfile: includeProfile);

  /// `POST /api/auth/session/logout` with the stored refresh token. Ends the
  /// session server-side; clearing local state is the caller's (SessionReset).
  /// Works from any state (not behind the JWT guard on the server).
  Future<void> logout() async {
    final tokens = await _client.credentials.read();
    await _client.post(
      '/api/auth/session/logout',
      ApiClient.ignoreBody,
      body: {if (tokens != null) 'refreshToken': tokens.refreshToken},
      flags: RequestFlags(public: true, bearer: tokens?.accessToken),
    );
  }

  /// `POST /api/auth/request-password-reset` (ForgotPasswordPage.jsx): one
  /// request that checks the address and sends the mail behind the server's
  /// per-address limit. Says whether an account exists and whether the mail
  /// went out; older servers answered only `{ sent: true }`.
  Future<PasswordResetOutcome> requestPasswordReset(String email) => _client.post(
        '/api/auth/request-password-reset',
        (data) {
          final body = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
          bool? flag(String key) => switch (body[key]) {
                final bool value => value,
                _ => null,
              };
          return PasswordResetOutcome(exists: flag('exists'), sent: flag('sent'));
        },
        body: {'email': email},
        flags: const RequestFlags(public: true),
      );

  static SessionProfile _profileOf(Object? data) => _profile(ApiClient.objectBody(data));

  static SessionProfile _profile(Map<String, Object?> body) => SessionProfile.fromJson(body);
}

/// What a password-reset request found (`/api/auth/request-password-reset`).
class PasswordResetOutcome {
  const PasswordResetOutcome({this.exists, this.sent});

  /// False: no account has this address. Null: the server did not say.
  final bool? exists;

  /// False: the account exists but the mail could not be dispatched.
  final bool? sent;
}
