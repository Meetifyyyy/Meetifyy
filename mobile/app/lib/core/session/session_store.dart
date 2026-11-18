import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

/// Where the session lives on the device: the token pair (the API client's
/// [SessionCredentials]) and the saved profile for the local-first launch.
abstract interface class SessionStore implements SessionCredentials {
  /// The profile saved at the last sign-in or refresh, if any.
  Future<Map<String, Object?>?> readProfile();

  Future<void> saveProfile(Map<String, Object?> profile);

  Future<void> clearProfile();
}

/// [SessionStore] in Android Keystore-backed secure storage
/// (flutter_secure_storage; the only place it is used, check_imports rule).
///
/// Both values are cached after the first read: the API client reads the
/// tokens on every request, and a Keystore decrypt per request would be
/// wasted work. Writes go to storage first and complete only once stored
/// (store-before-use, R-05). The profile is not a secret, but it holds the
/// user's email and campus, so it is kept encrypted at rest as well.
class SecureSessionStore implements SessionStore {
  SecureSessionStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  static const _tokensKey = 'meetifyy.session.v1';
  static const _profileKey = 'meetifyy.profile.v1';

  final FlutterSecureStorage _storage;

  bool _tokensLoaded = false;
  SessionTokens? _tokens;
  bool _profileLoaded = false;
  Map<String, Object?>? _profile;

  @override
  Future<SessionTokens?> read() async {
    if (_tokensLoaded) return _tokens;
    _tokens = _decodeTokens(await _readKey(_tokensKey));
    _tokensLoaded = true;
    return _tokens;
  }

  @override
  Future<void> save(SessionTokens tokens) async {
    await _storage.write(
      key: _tokensKey,
      value: jsonEncode({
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
    await _storage.delete(key: _tokensKey);
  }

  @override
  Future<Map<String, Object?>?> readProfile() async {
    if (_profileLoaded) return _profile;
    final raw = await _readKey(_profileKey);
    _profile = raw == null ? null : JsonReader.mapOrNull(_tryDecode(raw));
    _profileLoaded = true;
    return _profile;
  }

  @override
  Future<void> saveProfile(Map<String, Object?> profile) async {
    await _storage.write(key: _profileKey, value: jsonEncode(profile));
    _profile = profile;
    _profileLoaded = true;
  }

  @override
  Future<void> clearProfile() async {
    _profile = null;
    _profileLoaded = true;
    await _storage.delete(key: _profileKey);
  }

  /// A read that fails (keystore reset, corrupt entry) is "nothing stored":
  /// the user signs in again rather than the app failing to start.
  Future<String?> _readKey(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException {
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
