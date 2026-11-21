import 'package:meta/meta.dart';

import '../api_client.dart';
import '../transport/json_reader.dart';

/// A single-use grant returned by `/api/account/reauth/*`.
@immutable
class ReauthGrant {
  const ReauthGrant({required this.reauthToken, this.expiresAt});

  factory ReauthGrant.fromJson(Object? data) {
    final map = JsonReader.map(data, 'reauthGrant');
    return ReauthGrant(
      reauthToken: JsonReader.requireString(map, 'reauthToken'),
      expiresAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'expiresAt') ?? ''),
    );
  }

  final String reauthToken;
  final DateTime? expiresAt;
}

/// An OTP challenge returned by email-verification or email-reauth endpoints.
@immutable
class OtpChallenge {
  const OtpChallenge({
    this.emailMasked = '',
    this.expiresAt,
    this.resendAvailableAt,
  });

  factory OtpChallenge.fromJson(Object? data) {
    final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
    return OtpChallenge(
      emailMasked: JsonReader.stringOrNull(map, 'emailMasked') ?? '',
      expiresAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'expiresAt') ?? ''),
      resendAvailableAt: DateTime.tryParse(JsonReader.stringOrNull(map, 'resendAvailableAt') ?? ''),
    );
  }

  final String emailMasked;
  final DateTime? expiresAt;
  final DateTime? resendAvailableAt;
}

/// `/api/account/*` (core/api/endpoints.js `accountEmailApi`, `reauthApi`).
class AccountApi {
  AccountApi(this._client);

  final ApiClient _client;

  /// `GET /api/account/reauth` → `['password'] | ['email_code'] | []`.
  Future<List<String>> reauthMethods() => _client.get('/api/account/reauth', (data) {
        final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
        final list = map['methods'];
        if (list is! List) return const <String>[];
        return [for (final item in list) if (item is String && item.isNotEmpty) item];
      });

  /// `POST /api/account/reauth/password`.
  Future<ReauthGrant> reauthWithPassword({required String purpose, required String password}) => _client.post(
        '/api/account/reauth/password',
        ReauthGrant.fromJson,
        body: {'purpose': purpose, 'password': password},
      );

  /// `POST /api/account/reauth/code`.
  Future<OtpChallenge> sendReauthCode({required String purpose}) => _client.post(
        '/api/account/reauth/code',
        OtpChallenge.fromJson,
        body: {'purpose': purpose},
      );

  /// `POST /api/account/reauth/code/verify`.
  Future<ReauthGrant> reauthWithCode({required String purpose, required String code}) => _client.post(
        '/api/account/reauth/code/verify',
        ReauthGrant.fromJson,
        body: {'purpose': purpose, 'code': code},
      );

  /// `GET /api/account/email`.
  Future<Map<String, Object?>> emailStatus() => _client.get('/api/account/email', ApiClient.objectBody);

  /// `POST /api/account/email/otp`.
  Future<OtpChallenge> sendEmailOtp({required String email, required String reauthToken}) => _client.post(
        '/api/account/email/otp',
        OtpChallenge.fromJson,
        body: {'email': email, 'reauthToken': reauthToken},
      );

  /// `POST /api/account/email/verify`.
  Future<String?> verifyEmail({required String code, required String reauthToken}) => _client.post(
        '/api/account/email/verify',
        (data) => JsonReader.stringOrNull(JsonReader.mapOrNull(data) ?? const <String, Object?>{}, 'email'),
        body: {'code': code, 'reauthToken': reauthToken},
      );
}
