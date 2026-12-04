import 'dart:async';

import 'package:dio/dio.dart';

import 'json_reader.dart';
import 'session_credentials.dart';

/// What a refresh attempt ended in (core/api/transport.js refreshCookieSession).
enum RefreshOutcome {
  /// New tokens are stored.
  renewed,

  /// The server refused the refresh token (401): the session is over. The
  /// stored credentials are cleared and `onExpired` has been called.
  expired,

  /// The server could not be reached or failed (offline, 5xx, deadline):
  /// the session stays; the caller keeps what it has.
  unavailable,
}

/// One token refresh at a time (`POST /api/auth/session/refresh` with the body
/// token, the native path).
///
/// - **Single flight:** concurrent callers share one rotation; a second
///   rotation with an already-used refresh token would revoke the family.
/// - **Store before use:** the rotated pair is saved (awaited) before anyone
///   is told it is renewed (R-05).
/// - **Deadline:** [timeout] (8 s on the web); a deadline is `unavailable`,
///   never `expired`.
/// - **Boot profile:** a launch refresh can ask for the profile
///   (`includeProfile`); the next session read is answered from it once,
///   within 15 s, while the refresh token is unchanged.
class RefreshCoordinator {
  RefreshCoordinator({
    required this._dio,
    required this._credentials,
    required this._timeout,
    this._onExpired,
    this._beforeRotate,
    this._prove,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// transport.js BOOT_PROFILE_TTL_MS
  static const bootProfileTtl = Duration(seconds: 15);

  final Dio _dio;
  final SessionCredentials _credentials;
  final Duration _timeout;
  final void Function()? _onExpired;
  final Future<void> Function()? _beforeRotate;
  final DeviceProver? _prove;
  final DateTime Function() _clock;

  Future<RefreshOutcome>? _inFlight;

  /// Renewals in a row refused because this phone could not sign (428).
  int _unproven = 0;
  DateTime? _unprovenSince;
  _BootProfile? _bootProfile;

  /// Rotates the session, or joins the rotation already running.
  Future<RefreshOutcome> refresh({bool includeProfile = false}) {
    final running = _inFlight;
    if (running != null) return running;
    final started = _run(includeProfile: includeProfile);
    _inFlight = started;
    return started.whenComplete(() => _inFlight = null);
  }

  /// The profile a launch refresh brought back, once, if it is still fresh
  /// and belongs to the current refresh token.
  Future<Map<String, Object?>?> takeBootProfile() async {
    final boot = _bootProfile;
    _bootProfile = null;
    if (boot == null || _clock().difference(boot.at) > bootProfileTtl) return null;
    final current = await _credentials.read();
    if (current?.refreshToken != boot.forRefreshToken) return null;
    return boot.body;
  }

  Future<RefreshOutcome> _run({required bool includeProfile}) async {
    // Never rotate where a kill could lose the new pair (backgrounded app).
    await _beforeRotate?.call();
    final stored = await _credentials.read();
    if (stored == null) return expire();

    // Signed over the token itself, so a copy of it is useless elsewhere. A
    // phone that cannot sign now gets a 428: unavailable, not signed out.
    final proof = await _prove?.call(stored.refreshToken);

    final Response<Object?> response;
    try {
      response = await _dio.post<Object?>(
        '/api/auth/session/refresh',
        data: {'refreshToken': stored.refreshToken, if (includeProfile) 'includeProfile': true},
        options: Options(
          headers: {deviceProofHeader: ?proof},
          sendTimeout: _timeout,
          receiveTimeout: _timeout,
          validateStatus: (_) => true,
        ),
      );
    } on DioException {
      return RefreshOutcome.unavailable;
    }

    final status = response.statusCode ?? 0;
    if (status == 401) return expire();
    if (status == 428) {
      // Once is a busy Keystore; a phone that never can has to sign in again.
      final since = _unprovenSince ??= _clock();
      _unproven++;
      final lost = _unproven >= 3 && _clock().difference(since) > const Duration(minutes: 1);
      return lost ? expire() : RefreshOutcome.unavailable;
    }
    if (status < 200 || status >= 300) return RefreshOutcome.unavailable;

    final body = JsonReader.mapOrNull(response.data);
    final tokens = body == null ? null : SessionTokens.fromBody(body, _clock(), previousSessionId: stored.sessionId);
    if (body == null || tokens == null) return RefreshOutcome.unavailable;
    await _credentials.save(tokens);
    _unproven = 0;
    _unprovenSince = null;
    _bootProfile = includeProfile && JsonReader.mapOrNull(body['user']) != null
        ? _BootProfile(at: _clock(), forRefreshToken: tokens.refreshToken, body: body)
        : null;
    return RefreshOutcome.renewed;
  }

  /// Ends the session here: credentials cleared, the app told to sign out.
  Future<RefreshOutcome> expire() async {
    _bootProfile = null;
    _unproven = 0;
    _unprovenSince = null;
    await _credentials.clear();
    _onExpired?.call();
    return RefreshOutcome.expired;
  }
}

class _BootProfile {
  const _BootProfile({required this.at, required this.forRefreshToken, required this.body});

  final DateTime at;
  final String forRefreshToken;
  final Map<String, Object?> body;
}
