import '../api_client.dart';
import '../transport/json_reader.dart';

/// `/api/notifications/*` (core/api/endpoints.js `notifications`). The list,
/// read state and follow requests arrive with Notifications (P7).
class NotificationsApi {
  NotificationsApi(this._client);

  final ApiClient _client;

  /// `GET /api/notifications/unread-count` → `{count}`; the bell's dot.
  Future<int> unreadCount() => _client.get(
        '/api/notifications/unread-count',
        (body) => JsonReader.intOr(JsonReader.map(body, 'unread count'), 'count', 0),
      );
}
