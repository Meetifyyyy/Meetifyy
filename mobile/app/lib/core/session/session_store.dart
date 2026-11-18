import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import 'session_vault.dart';

/// Where the session lives on the device: the token pair (the API client's
/// [SessionCredentials]) and the saved profile for the local-first launch.
abstract interface class SessionStore implements SessionCredentials {
  /// The profile saved at the last sign-in or refresh, if any.
  Future<Map<String, Object?>?> readProfile();

  Future<void> saveProfile(Map<String, Object?> profile);

  Future<void> clearProfile();
}

/// [SessionStore] in the app's Keystore-backed vault ([SessionVault]).
///
/// Both values are cached: seeded from the launch snapshot (read natively
/// while the engine started), or read once. The API client reads the tokens
/// on every request, and a Keystore decrypt per request would be wasted work.
/// Writes go to storage first and complete only once committed
/// (store-before-use, R-05). The profile is not a secret, but it holds the
/// user's email and campus, so it is kept encrypted at rest as well.
class SecureSessionStore implements SessionStore {
  SecureSessionStore({this._vault = const SessionVault(), LaunchSnapshot? preloaded}) {
    if (preloaded != null) {
      _tokens = _decodeTokens(preloaded.session);
      _tokensLoaded = true;
      final profile = preloaded.profile;
      _profile = profile == null ? null : JsonReader.mapOrNull(_tryDecode(profile));
      _profileLoaded = true;
    }
  }

  final SessionVault _vault;

  bool _tokensLoaded = false;
  SessionTokens? _tokens;
  bool _profileLoaded = false;
  Map<String, Object?>? _profile;

  @override
  Future<SessionTokens?> read() async {
    if (_tokensLoaded) return _tokens;
    _tokens = _decodeTokens(await _readSlot(SessionVault.session));
    _tokensLoaded = true;
    return _tokens;
  }

  @override
  Future<void> save(SessionTokens tokens) async {
    await _vault.write(
      SessionVault.session,
      jsonEncode({
        'a': tokens.accessToken,
        'e': tokens.accessExpiresAt.millisecondsSinceEpoch,
        'r': tokens.refreshToken,
        's': tokens.sessionId,
      }),
    );
    _tokens = tokens;
    _tokensLoaded = true;
  }

  @override
  Future<void> clear() async {
    _tokens = null;
    _tokensLoaded = true;
    await _vault.delete(SessionVault.session);
  }

  @override
  Future<Map<String, Object?>?> readProfile() async {
    if (_profileLoaded) return _profile;
    final raw = await _readSlot(SessionVault.profile);
    _profile = raw == null ? null : JsonReader.mapOrNull(_tryDecode(raw));
    _profileLoaded = true;
    return _profile;
  }

  @override
  Future<void> saveProfile(Map<String, Object?> profile) async {
    await _vault.write(SessionVault.profile, jsonEncode(profile));
    _profile = profile;
    _profileLoaded = true;
  }

  @override
  Future<void> clearProfile() async {
    _profile = null;
    _profileLoaded = true;
    await _vault.delete(SessionVault.profile);
  }

  /// A read that fails (keystore reset, corrupt entry) is "nothing stored":
  /// the user signs in again rather than the app failing to start.
  Future<String?> _readSlot(String slot) async {
    try {
      return await _vault.read(slot);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Object? _tryDecode(String raw) {
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  static SessionTokens? _decodeTokens(String? raw) {
    final json = raw == null ? null : JsonReader.mapOrNull(_tryDecode(raw));
    if (json == null) return null;
    final access = JsonReader.stringOrNull(json, 'a');
    final refresh = JsonReader.stringOrNull(json, 'r');
    final expires = JsonReader.numOrNull(json, 'e');
    if (access == null || refresh == null || expires == null) return null;
    return SessionTokens(
      accessToken: access,
      accessExpiresAt: DateTime.fromMillisecondsSinceEpoch(expires.toInt()),
      refreshToken: refresh,
      sessionId: JsonReader.stringOrNull(json, 's'),
    );
  }
}
