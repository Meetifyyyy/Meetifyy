import '../api_client.dart';
import '../models/push_models.dart';
import '../transport/json_reader.dart';

/// `/api/push/*` (`core/api/endpoints.js` `pushApi`).
class PushApi {
  PushApi(this._client);

  static final RegExp _appVersionRe = RegExp(r'^[0-9A-Za-z.+_-]{1,32}$');

  final ApiClient _client;

  /// `GET /api/push/config`.
  Future<PushConfig> config() =>
      _client.get('/api/push/config', PushConfig.fromJson);

  /// `PUT /api/push/devices`: registers an Android FCM token against the active
  /// session family. Never sends web `p256dh`/`auth` fields.
  Future<bool> registerDevice({
    required String token,
    String? appVersion,
  }) {
    final trimmedVersion = appVersion?.trim();
    final validVersion = trimmedVersion != null &&
            _appVersionRe.hasMatch(trimmedVersion)
        ? trimmedVersion
        : null;
    return _client.put(
      '/api/push/devices',
      (body) => JsonReader.boolOr(
        JsonReader.mapOrNull(body) ?? const <String, Object?>{},
        'registered',
        true,
      ),
      body: {
        'platform': 'ANDROID',
        'token': token,
        'appVersion': ?validVersion,
      },
    );
  }

  /// `POST /api/push/devices/unregister`: removes [token] for the current user.
  Future<bool> unregisterDevice(String token) => _client.post(
        '/api/push/devices/unregister',
        (body) => JsonReader.boolOr(
          JsonReader.mapOrNull(body) ?? const <String, Object?>{},
          'removed',
          true,
        ),
        body: {'token': token},
      );

  /// `GET /api/push/preferences`.
  Future<PushPreferences> preferences() =>
      _client.get('/api/push/preferences', PushPreferences.fromJson);

  /// `PATCH /api/push/preferences`.
  Future<PushPreferences> updatePreferences(Map<String, bool> patch) =>
      _client.patch(
        '/api/push/preferences',
        PushPreferences.fromJson,
        body: patch,
      );
}
