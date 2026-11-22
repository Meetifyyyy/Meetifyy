import '../api_client.dart';

/// `/api/reports` (`shared/api/reports/useReportMutation.js` + `core/api/endpoints.js`).
class ReportsApi {
  ReportsApi(this._client);

  final ApiClient _client;

  /// `POST /api/reports`: files a moderation report for a post, comment, user,
  /// community, activity, confession, or message.
  Future<void> createReport({
    required String targetType,
    required String targetId,
    required String reason,
    String? description,
    Map<String, Object?>? metadata,
  }) =>
      _client.post(
        '/api/reports',
        ApiClient.ignoreBody,
        body: {
          'targetType': targetType,
          'targetId': targetId,
          'reason': reason,
          if (description != null && description.trim().isNotEmpty)
            'description': description.trim(),
          if (metadata != null && metadata.isNotEmpty) 'metadata': metadata,
        },
      );
}
