import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api_client.dart';
import '../models/verification_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/verification/*` (`SettingsVerificationPanel.jsx`).
class VerificationApi {
  VerificationApi(this._client);

  final ApiClient _client;

  /// `GET /api/verification/status`: current status, latest attempt, and full history.
  Future<VerificationStatusView> getStatus() => _client.get(
        '/api/verification/status',
        VerificationStatusView.fromJson,
      );

  /// `POST /api/verification/capture`: uploads a live camera frame (`kind`: `'selfie'` | `'id'`).
  /// Returns the server-issued `mediaId`.
  Future<String> uploadCapture({
    required String kind,
    required Uint8List bytes,
    String? filename,
  }) {
    final name = filename ?? 'verification-$kind-${DateTime.now().millisecondsSinceEpoch}.jpg';
    final form = FormData.fromMap({
      'kind': kind,
      'file': MultipartFile.fromBytes(
        bytes,
        filename: name,
        contentType: DioMediaType('image', 'jpeg'),
      ),
    });
    return _client.post(
      '/api/verification/capture',
      (data) => JsonReader.requireString(JsonReader.map(data, 'capture'), 'mediaId'),
      body: form,
      flags: const RequestFlags(timeout: Duration(seconds: 30)),
    );
  }

  /// `POST /api/verification/live-request`: submits a live verification request
  /// (`method`: `'LIVE_SELFIE'` | `'LIVE_GOVERNMENT_ID'`).
  Future<VerificationSubmitResult> submitLiveRequest({
    required String method,
    required String mediaId,
  }) =>
      _client.post(
        '/api/verification/live-request',
        VerificationSubmitResult.fromJson,
        body: {'method': method, 'mediaId': mediaId},
      );
}
