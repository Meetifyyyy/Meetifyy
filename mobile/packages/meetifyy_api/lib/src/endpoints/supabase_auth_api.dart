import 'package:dio/dio.dart';

import '../transport/api_failure.dart';
import '../transport/json_reader.dart';
import '../transport/keep_alive_adapter.dart';

/// The session Supabase answers a verified code with.
class ProviderSession {
  const ProviderSession({required this.accessToken, required this.refreshToken, required this.userId, required this.email});

  final String accessToken;
  final String refreshToken;
  final String userId;
  final String email;
}

/// Supabase GoTrue, for the one call the app makes to it: checking the
/// emailed sign-up code (`POST /auth/v1/verify`, `type: signup`) with the
/// public anon key, as supabase-js `verifyOtp` does. Everything else goes
/// through the Meetifyy API.
class SupabaseAuthApi {
  SupabaseAuthApi({required Uri baseUrl, required String anonKey, HttpClientAdapter? adapter})
      : _dio = Dio(
          BaseOptions(
            baseUrl: baseUrl.toString(),
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 20),
            headers: {'apikey': anonKey, 'Authorization': 'Bearer $anonKey'},
            contentType: Headers.jsonContentType,
          ),
        ) {
    _dio.httpClientAdapter = adapter ?? keepAliveAdapter();
  }

  final Dio _dio;

  /// Verifies [token] for [email]. A wrong or expired code throws an
  /// [HttpFailure] carrying Supabase's own sentence.
  Future<ProviderSession> verifySignup({required String email, required String token}) async {
    final Response<Object?> response;
    try {
      response = await _dio.post<Object?>('/auth/v1/verify', data: {'type': 'signup', 'email': email, 'token': token});
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == null) {
        throw error.type == DioExceptionType.connectionTimeout || error.type == DioExceptionType.receiveTimeout
            ? const TimeoutFailure()
            : NetworkFailure(error.message ?? 'No connection');
      }
      final body = JsonReader.mapOrNull(error.response?.data) ?? const <String, Object?>{};
      String? text(String key) => switch (body[key]) {
            final String value when value.trim().isNotEmpty && value != '{}' => value,
            _ => null,
          };
      throw HttpFailure(
        status: status,
        message: text('msg') ?? text('message') ?? text('error_description') ?? 'Invalid verification code.',
      );
    }
    final body = JsonReader.map(response.data, 'verify');
    final user = JsonReader.mapOrNull(body['user']) ?? const <String, Object?>{};
    final access = JsonReader.stringOrNull(body, 'access_token');
    final refresh = JsonReader.stringOrNull(body, 'refresh_token');
    if (access == null || refresh == null) throw const DecodeFailure('Verify answered without a session');
    return ProviderSession(
      accessToken: access,
      refreshToken: refresh,
      userId: JsonReader.stringOrNull(user, 'id') ?? '',
      email: JsonReader.stringOrNull(user, 'email') ?? email,
    );
  }
}
