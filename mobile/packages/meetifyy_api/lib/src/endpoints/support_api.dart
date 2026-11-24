import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../api_client.dart';
import '../models/support_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/support/*` and `/health` (`core/api/endpoints.js` `supportApi`, `healthApi`).
class SupportApi {
  SupportApi(this._client);

  final ApiClient _client;

  /// `GET /api/support/meta`: categories and attachment limits (public).
  Future<SupportFormMeta> getFormMeta() => _client.get(
        '/api/support/meta',
        SupportFormMeta.fromJson,
        flags: const RequestFlags(public: true),
      );

  /// `GET /api/support/help`: published FAQ categories and featured articles (public).
  Future<HelpCentreData> getHelpCentre() => _client.get(
        '/api/support/help',
        HelpCentreData.fromJson,
        flags: const RequestFlags(public: true),
      );

  /// `POST /api/support/attachments`: uploads a single image attachment.
  Future<UploadedSupportAttachment> uploadAttachment({
    required Uint8List bytes,
    required String filename,
    required String mimeType,
  }) {
    final parts = mimeType.split('/');
    final contentType = parts.length == 2
        ? DioMediaType(parts[0], parts[1])
        : DioMediaType('image', 'jpeg');
    final form = FormData.fromMap({
      'file': MultipartFile.fromBytes(
        bytes,
        filename: filename,
        contentType: contentType,
      ),
    });
    return _client.post(
      '/api/support/attachments',
      UploadedSupportAttachment.fromJson,
      body: form,
      flags: const RequestFlags(timeout: Duration(seconds: 30)),
    );
  }

  /// `POST /api/support/requests/mine`: submits a support request for the signed-in user.
  Future<SupportSubmitResult> submitMyRequest(
    Map<String, Object?> body, {
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/support/requests/mine',
        SupportSubmitResult.fromJson,
        body: body,
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `POST /api/support/requests`: submits a guest support request (public).
  Future<SupportSubmitResult> submitGuestRequest(
    Map<String, Object?> body, {
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/support/requests',
        SupportSubmitResult.fromJson,
        body: body,
        flags: RequestFlags(public: true, idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `GET /api/support/requests/mine`: lists the signed-in user's submitted requests.
  Future<List<SupportRequestSummary>> getMyRequests() => _client.get(
        '/api/support/requests/mine',
        (data) {
          final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
          final raw = map['requests'] as List<Object?>? ?? const <Object?>[];
          return List.unmodifiable([
            for (final item in raw)
              if (JsonReader.mapOrNull(item) != null) SupportRequestSummary.fromJson(item),
          ]);
        },
      );

  /// `GET /api/support/requests/mine/:ticketNumber`: loads a single request and its messages.
  Future<SupportRequestDetail> getMyRequest(String ticketNumber) => _client.get(
        '/api/support/requests/mine/${Uri.encodeComponent(ticketNumber)}',
        SupportRequestDetail.fromJson,
      );

  /// `GET /health`: public service health probe (`ServiceStatus.jsx`).
  Future<ServiceHealth> checkHealth() => _client.get(
        '/health',
        ServiceHealth.fromJson,
        flags: const RequestFlags(public: true, timeout: Duration(seconds: 8)),
      );
}
