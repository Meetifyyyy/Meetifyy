import 'package:dio/dio.dart';

import '../api_client.dart';
import '../models/activity_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/activities*` (Crew activities, bookmarks, attendees, invites, discussion).
class ActivitiesApi {
  ActivitiesApi(this._client);

  final ApiClient _client;

  /// `GET /api/activities?limit=&cursor=&scope=`.
  Future<ActivityPage> list({
    int limit = 20,
    String? cursor,
    String? scope,
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/activities',
        ActivityPage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (scope != null && scope.isNotEmpty && scope != 'public')
            'scope': scope,
        },
        cancel: cancelToken,
      );

  /// `GET /api/activities/discover`.
  Future<ActivityDiscover> discover({CancelToken? cancelToken}) => _client.get(
        '/api/activities/discover',
        ActivityDiscover.fromJson,
        cancel: cancelToken,
      );

  /// `GET /api/activities/me`.
  Future<List<CrewActivity>> mine({CancelToken? cancelToken}) => _client.get(
        '/api/activities/me',
        (data) => [
          for (final item in JsonReader.listOrEmpty(data))
            if (item is Map) CrewActivity.fromJson(item),
        ],
        cancel: cancelToken,
      );

  /// `GET /api/activities/bookmarks?limit=&cursor=`.
  Future<ActivityPage> bookmarks({
    int limit = 20,
    String? cursor,
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/activities/bookmarks',
        ActivityPage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
        cancel: cancelToken,
      );

  /// `GET /api/activities/bookmarks/ids`.
  Future<List<String>> bookmarkIds({CancelToken? cancelToken}) => _client.get(
        '/api/activities/bookmarks/ids',
        (data) => [
          for (final item in JsonReader.listOrEmpty(data))
            if (item is String && item.trim().isNotEmpty)
              cleanActivityId(item),
        ],
        cancel: cancelToken,
      );

  /// `POST /api/activities/:id/bookmark`.
  Future<void> bookmark(String id) => _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/bookmark',
        (_) {},
      );

  /// `DELETE /api/activities/:id/bookmark`.
  Future<void> unbookmark(String id) => _client.delete(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/bookmark',
        (_) {},
      );

  /// `GET /api/activities/:id`.
  Future<CrewActivity> getById(String id, {CancelToken? cancelToken}) =>
      _client.get(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}',
        CrewActivity.fromJson,
        cancel: cancelToken,
      );

  /// `GET /api/activities/:id/attendees?limit=&cursor=&status=`.
  Future<ActivityAttendeePage> getAttendees(
    String id, {
    int limit = 30,
    String? cursor,
    bool notGoing = false,
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/attendees',
        ActivityAttendeePage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (notGoing) 'status': 'not_going',
        },
        cancel: cancelToken,
      );

  /// `POST /api/activities` (idempotent, verified-only).
  Future<CrewActivity> create({
    required String title,
    String? description,
    String? location,
    int? maxMembers,
    String? coverImage,
    String? coverMediaId,
    String? coverColor,
    required DateTime startDate,
    required DateTime endDate,
    ActivityVisibility visibility = ActivityVisibility.public,
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/activities',
        CrewActivity.fromJson,
        body: <String, Object?>{
          'title': title,
          if (description != null && description.isNotEmpty)
            'description': description,
          if (location != null && location.isNotEmpty) 'location': location,
          'maxMembers': ?maxMembers,
          if (coverImage != null && coverImage.isNotEmpty)
            'coverImage': coverImage,
          if (coverMediaId != null && coverMediaId.isNotEmpty)
            'coverMediaId': coverMediaId,
          if (coverColor != null && coverColor.isNotEmpty)
            'coverColor': coverColor,
          'startDate': startDate.toUtc().toIso8601String(),
          'endDate': endDate.toUtc().toIso8601String(),
          'visibility': visibility.wireName,
          'shareToCampus': visibility == ActivityVisibility.collegeOnly,
        },
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );

  /// `PATCH /api/activities/:id/visibility`.
  Future<void> updateVisibility(String id, ActivityVisibility visibility) =>
      _client.patch(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/visibility',
        (_) {},
        body: {'visibility': visibility.wireName},
      );

  /// `POST /api/activities/:id/join`.
  Future<void> join(String id, {CancelToken? cancelToken}) => _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/join',
        (_) {},
        cancel: cancelToken,
      );

  /// `POST /api/activities/:id/leave`.
  Future<void> leave(String id, {CancelToken? cancelToken}) => _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/leave',
        (_) {},
        cancel: cancelToken,
      );

  /// `POST /api/activities/:id/decline`.
  Future<ActivityDeclineResult> decline(
    String id, {
    CancelToken? cancelToken,
  }) =>
      _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/decline',
        ActivityDeclineResult.fromJson,
        cancel: cancelToken,
      );

  /// `POST /api/activities/:id/cancel`.
  Future<void> cancel(String id) => _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/cancel',
        (_) {},
      );

  /// `POST /api/activities/:id/end`.
  Future<void> end(String id) => _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/end',
        (_) {},
      );

  /// `POST /api/activities/:id/invite`.
  Future<List<ActivityInviteResultItem>> invite(
    String id,
    List<String> userIds,
  ) =>
      _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/invite',
        (data) {
          final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
          return [
            for (final item in JsonReader.listOrEmpty(map['results']))
              if (item is Map) ActivityInviteResultItem.fromJson(item),
          ];
        },
        body: {'userIds': userIds},
      );

  /// `DELETE /api/activities/:id/invitations/:userId`.
  Future<void> revokeInvitation(String id, String userId) => _client.delete(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/invitations/${Uri.encodeComponent(userId)}',
        (_) {},
      );

  /// `GET /api/activities/:id/invitations/status`.
  Future<Map<String, ActivityInvitationStatusEntry>> getInvitationStatuses(
    String id, {
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(id))}/invitations/status',
        (data) {
          final map = JsonReader.mapOrNull(data) ?? const <String, Object?>{};
          return {
            for (final entry in map.entries)
              entry.key: ActivityInvitationStatusEntry.fromDynamic(entry.value),
          };
        },
        cancel: cancelToken,
      );

  /// `GET /api/activities/:activityId/discussion?before=&limit=`.
  Future<ActivityDiscussionPage> getDiscussion(
    String activityId, {
    String? before,
    int limit = 20,
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(activityId))}/discussion',
        ActivityDiscussionPage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (before != null && before.isNotEmpty) 'before': before,
        },
        cancel: cancelToken,
      );

  /// `POST /api/activities/:activityId/discussion` (idempotent).
  Future<ActivityDiscussionMessage> sendDiscussionMessage(
    String activityId,
    String text, {
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/activities/${Uri.encodeComponent(cleanActivityId(activityId))}/discussion',
        ActivityDiscussionMessage.fromJson,
        body: {'text': text},
        flags: RequestFlags(idempotent: true, idempotencyKey: idempotencyKey),
      );
}
