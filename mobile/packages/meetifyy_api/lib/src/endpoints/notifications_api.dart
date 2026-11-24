import '../api_client.dart';
import '../models/notification_models.dart';
import '../transport/json_reader.dart';

/// `/api/notifications/*` and `/api/activities/invitations/*`
/// (`core/api/endpoints.js` `notifications`, `activities`).
class NotificationsApi {
  NotificationsApi(this._client);

  final ApiClient _client;

  /// `GET /api/notifications/unread-count` → `{count}`; the bell's dot.
  Future<int> unreadCount() => _client.get(
        '/api/notifications/unread-count',
        (body) => JsonReader.intOr(
          JsonReader.map(body, 'unread count'),
          'count',
          0,
        ),
      );

  /// `GET /api/notifications`: paginated notifications (`ACTIVITY_INVITE`
  /// filter is supported on `type`).
  Future<NotificationsPage> list({
    int limit = 15,
    String? cursor,
    String? type,
  }) =>
      _client.get(
        '/api/notifications',
        NotificationsPage.fromJson,
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (type != null && type.isNotEmpty) 'type': type,
        },
      );

  /// `PATCH /api/notifications/read-all`.
  Future<void> markAllRead() =>
      _client.patch('/api/notifications/read-all', ApiClient.ignoreBody);

  /// `PATCH /api/notifications/:id/read`.
  Future<void> markRead(String notificationId) => _client.patch(
        '/api/notifications/${Uri.encodeComponent(notificationId)}/read',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/notifications/:id`.
  Future<void> dismiss(String notificationId) => _client.delete(
        '/api/notifications/${Uri.encodeComponent(notificationId)}',
        ApiClient.ignoreBody,
      );

  /// `GET /api/activities/invitations/me`.
  Future<List<ActivityInvitation>> pendingInvitations() => _client.get(
        '/api/activities/invitations/me',
        (body) {
          final list = body is List
              ? body
              : (JsonReader.mapOrNull(body)?['data'] as List<Object?>? ??
                  const <Object?>[]);
          return List.unmodifiable([
            for (final item in list)
              if (JsonReader.mapOrNull(item) != null)
                ActivityInvitation.fromJson(item),
          ]);
        },
      );

  /// `POST /api/activities/invitations/:invitationId/accept`.
  Future<({bool success, String activityId, bool alreadyJoined})>
      acceptInvitation(String invitationId) => _client.post(
            '/api/activities/invitations/${Uri.encodeComponent(invitationId)}/accept',
            (body) {
              final map = JsonReader.map(body, 'acceptInvitation');
              return (
                success: JsonReader.boolOr(map, 'success', true),
                activityId: JsonReader.stringOrNull(map, 'activityId') ?? '',
                alreadyJoined: JsonReader.boolOr(map, 'alreadyJoined', false),
              );
            },
          );

  /// `POST /api/activities/invitations/:invitationId/decline`.
  Future<void> declineInvitation(String invitationId) => _client.post(
        '/api/activities/invitations/${Uri.encodeComponent(invitationId)}/decline',
        ApiClient.ignoreBody,
      );
}
