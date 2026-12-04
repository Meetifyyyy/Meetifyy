import 'package:dio/dio.dart' show CancelToken;

import '../api_client.dart';
import '../models/current_user.dart';
import '../models/settings_models.dart';
import '../transport/api_failure.dart';
import '../transport/json_reader.dart';
import '../transport/refresh_coordinator.dart';
import '../transport/request_flags.dart';
import '../transport/session_credentials.dart';

/// `/api/auth/*` (core/api/endpoints.js `auth`): log in, restore, refresh at
/// launch, log out, password reset, sign-up (availability, create, resend,
/// the session hand-off after the emailed code).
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
      flags: RequestFlags(public: true, deviceProof: await _client.proveSignIn()),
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

  /// `POST /api/auth/check-email`: may this address sign up? A refusal is a
  /// 200 with `available: false`, a `code` (`email_taken`,
  /// `domain_not_allowed`, `invalid_email`) and a sentence.
  Future<Availability> checkEmail(String email, {CancelToken? cancel}) => _client.post(
        '/api/auth/check-email',
        Availability.fromJson,
        body: {'email': email},
        flags: const RequestFlags(public: true),
        cancel: cancel,
      );

  /// `POST /api/auth/check-username`.
  Future<Availability> checkUsername(String username, {CancelToken? cancel}) => _client.post(
        '/api/auth/check-username',
        Availability.fromJson,
        body: {'username': username},
        flags: const RequestFlags(public: true),
        cancel: cancel,
      );

  /// `POST /api/auth/signup`: creates the unconfirmed account and emails the
  /// code. 25 s: it waits on the mail provider (AuthContext.jsx).
  Future<void> signup(Map<String, Object?> body) => _client.post(
        '/api/auth/signup',
        ApiClient.ignoreBody,
        body: body,
        flags: const RequestFlags(public: true, timeout: Duration(seconds: 25)),
      );

  /// `POST /api/auth/signup/resend`.
  Future<void> resendSignupCode(String email) => _client.post(
        '/api/auth/signup/resend',
        ApiClient.ignoreBody,
        body: {'email': email},
        flags: const RequestFlags(public: true),
      );

  /// `POST /api/auth/session/adopt` with the provider session's own access
  /// token: turns the session the emailed code produced into this app's
  /// session. Stores it (awaited) like [login] and returns the profile.
  /// [password] is the one typed at sign-up: it replaces any set by someone who
  /// signed up with this address earlier.
  Future<SessionProfile> adoptSession({
    required String refreshToken,
    required String bearer,
    String password = '',
  }) async {
    final body = await _client.post(
      '/api/auth/session/adopt',
      ApiClient.objectBody,
      body: {'refreshToken': refreshToken, if (password.isNotEmpty) 'password': password},
      flags: RequestFlags(bearer: bearer, deviceProof: await _client.proveSignIn()),
    );
    final tokens = SessionTokens.fromBody(body, _clock());
    if (tokens == null) throw const DecodeFailure('Session adopt answered without native session tokens');
    final profile = _profile(body);
    await _client.credentials.save(tokens);
    return profile;
  }

  /// `POST /api/auth/events/welcome`: the welcome email after sign-up.
  Future<void> welcome({required String email, required String name}) => _client.post(
        '/api/auth/events/welcome',
        ApiClient.ignoreBody,
        body: {'email': email, 'name': name},
      );

  /// `POST /api/auth/sync`: refreshes the signed-in user and metadata from the server.
  Future<SessionProfile> sync() => _client.post(
        '/api/auth/sync',
        _profileOf,
      );

  /// `POST /api/auth/change-password`: updates the account password and revokes other sessions.
  Future<ChangePasswordResult> changePassword({
    required String currentPassword,
    required String newPassword,
  }) =>
      _client.post(
        '/api/auth/change-password',
        ChangePasswordResult.fromJson,
        body: {
          'currentPassword': currentPassword,
          'newPassword': newPassword,
        },
      );

  /// `POST /api/auth/events/password-changed`: fire-and-forget security notification email.
  Future<void> notifyPasswordChanged({
    String? email,
    String? name,
    String? timezone,
    String? device,
  }) =>
      _client.post(
        '/api/auth/events/password-changed',
        ApiClient.ignoreBody,
        body: {
          if (email != null && email.isNotEmpty) 'email': email,
          if (name != null && name.isNotEmpty) 'name': name,
          if (timezone != null && timezone.isNotEmpty) 'timezone': timezone,
          if (device != null && device.isNotEmpty) 'device': device,
        },
      );

  /// `GET /api/auth/sessions`: lists active signed-in devices for this account.
  Future<List<AuthSessionInfo>> listSessions() => _client.get(
        '/api/auth/sessions',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['sessions'] as List<Object?>? ?? const <Object?>[]);
          return List.unmodifiable([
            for (final item in list)
              if (JsonReader.mapOrNull(item) != null) AuthSessionInfo.fromJson(item),
          ]);
        },
      );

  /// `DELETE /api/auth/sessions/:id`: revokes a single active session.
  Future<void> revokeSession(String sessionId) => _client.delete(
        '/api/auth/sessions/${Uri.encodeComponent(sessionId)}',
        ApiClient.ignoreBody,
      );

  /// `POST /api/auth/sessions/revoke-all`: revokes other (or all) sessions.
  Future<RevokeAllSessionsResult> revokeAllSessions({String scope = 'others'}) => _client.post(
        '/api/auth/sessions/revoke-all',
        RevokeAllSessionsResult.fromJson,
        body: {'scope': scope},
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

/// An availability answer (`check-email`, `check-username`).
class Availability {
  const Availability({required this.available, this.code = '', this.reason = '', this.collegeName = ''});

  factory Availability.fromJson(Object? data) {
    final body = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    String text(String key) => switch (body[key]) {
          final String value => value,
          _ => '',
        };
    return Availability(
      available: body['available'] == true,
      code: text('code'),
      reason: text('reason'),
      collegeName: text('collegeName'),
    );
  }

  final bool available;
  final String code;
  final String reason;
  final String collegeName;
}
