import '../api_client.dart';
import '../models/community_models.dart';
import '../models/community_summary.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/communities/*` (`core/api/endpoints.js` `communitiesApi`).
class CommunitiesApi {
  CommunitiesApi(this._client);

  final ApiClient _client;

  static List<CommunitySummary> _decodeSummaryList(Object? body) => body is List
      ? List.unmodifiable([for (final c in body) CommunitySummary.fromJson(c)])
      : const <CommunitySummary>[];

  static Map<String, Object?> _normalizeCommunityMap(Object? body) {
    final raw = JsonReader.map(body, 'community');
    final avatar = JsonReader.stringOrNull(raw, 'avatar') ??
        JsonReader.stringOrNull(raw, 'avatarKey');
    final cover = JsonReader.stringOrNull(raw, 'coverImage') ??
        JsonReader.stringOrNull(raw, 'coverKey');
    return <String, Object?>{
      ...raw,
      if (avatar != null && avatar.isNotEmpty) 'avatar': avatar else if (raw.containsKey('avatarKey') && raw['avatarKey'] == null) 'avatar': null,
      if (cover != null && cover.isNotEmpty) 'coverImage': cover else if (raw.containsKey('coverKey') && raw['coverKey'] == null) 'coverImage': null,
    };
  }

  /// `GET /api/communities/mine`: communities the viewer has joined.
  Future<List<CommunitySummary>> mine() => _client.get('/api/communities/mine', _decodeMine);

  /// The last answer of [mine] this device kept for the signed-in account, at
  /// once and from memory; null when there is none (see [ApiClient.kept]).
  List<CommunitySummary>? keptMine() => _client.kept('/api/communities/mine', _decodeMine);

  /// Keeps [communities] as the answer of [mine], after the app changed it.
  void rememberMine(List<CommunitySummary> communities) =>
      _client.remember('/api/communities/mine', [for (final c in communities) c.json]);

  static List<CommunitySummary> _decodeMine(Object? body) => body is List
      ? List.unmodifiable([
          for (final c in body)
            if (c is Map)
              CommunitySummary.fromJson(<String, Object?>{
                ...c.cast<String, Object?>(),
                if (!c.containsKey('isJoined')) 'isJoined': true,
              }),
        ])
      : const <CommunitySummary>[];

  /// `GET /api/communities`: global directory + search (non-campus).
  Future<List<CommunitySummary>> explore({
    int limit = 30,
    int offset = 0,
    String? search,
    String? visibility,
  }) =>
      _client.get(
        '/api/communities',
        _decodeSummaryList,
        query: {
          'limit': '$limit',
          'offset': '$offset',
          if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
          if (visibility != null && visibility.isNotEmpty)
            'visibility': visibility,
        },
      );

  /// `GET /api/communities/recommendations`.
  Future<List<CommunitySummary>> recommendations({int limit = 10}) =>
      _client.get(
        '/api/communities/recommendations',
        _decodeSummaryList,
        query: {'limit': '$limit'},
      );

  /// `GET /api/communities/campus`.
  Future<List<CommunitySummary>> campus({
    int limit = 30,
    int offset = 0,
    String? search,
  }) =>
      _client.get(
        '/api/communities/campus',
        _decodeSummaryList,
        query: {
          'limit': '$limit',
          'offset': '$offset',
          if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        },
      );

  /// `GET /api/communities/:id`.
  Future<CommunityDetail> getById(String id) => _client.get(
        '/api/communities/${Uri.encodeComponent(id)}',
        CommunityDetail.fromJson,
      );

  /// `POST /api/communities` (`@Idempotent()`, `@VerifiedOnly()`).
  Future<CommunityDetail> create({
    required String name,
    String? description,
    String? avatarKey,
    String? coverKey,
    String? color,
    bool isPrivate = false,
    bool isCampusCommunity = false,
    String? privacy,
    String? idempotencyKey,
  }) =>
      _client.post(
        '/api/communities',
        CommunityDetail.fromJson,
        body: {
          'name': name,
          if (description != null && description.isNotEmpty)
            'description': description,
          if (avatarKey != null && avatarKey.isNotEmpty) 'avatarKey': avatarKey,
          if (coverKey != null && coverKey.isNotEmpty) 'coverKey': coverKey,
          if (color != null && color.isNotEmpty) 'color': color,
          'isPrivate': isPrivate,
          'isCampusCommunity': isCampusCommunity,
          if (privacy != null && privacy.isNotEmpty) 'privacy': privacy,
        },
        flags: RequestFlags(
          idempotent: true,
          idempotencyKey: idempotencyKey,
        ),
      );

  /// `PATCH /api/communities/:id`: returns normalized updated row fields.
  Future<Map<String, Object?>> update(
    String id, {
    String? name,
    String? description,
    bool? isPrivate,
    String? avatarKey,
    String? coverKey,
  }) =>
      _client.patch(
        '/api/communities/${Uri.encodeComponent(id)}',
        _normalizeCommunityMap,
        body: {
          'name': ?name,
          'description': ?description,
          'isPrivate': ?isPrivate,
          'avatarKey': ?avatarKey,
          'coverKey': ?coverKey,
        },
      );

  /// `DELETE /api/communities/:id`.
  Future<void> delete(String id) => _client.delete(
        '/api/communities/${Uri.encodeComponent(id)}',
        ApiClient.ignoreBody,
      );

  /// `POST /api/communities/:id/join`.
  Future<JoinCommunityResult> join(String id) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/join',
        JoinCommunityResult.fromJson,
      );

  /// `POST /api/communities/:id/leave`.
  Future<void> leave(String id) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/leave',
        ApiClient.ignoreBody,
      );

  /// `GET /api/communities/:id/requests`.
  Future<List<CommunityJoinRequest>> getPendingRequests(String id) =>
      _client.get(
        '/api/communities/${Uri.encodeComponent(id)}/requests',
        (body) => body is List
            ? List.unmodifiable([
                for (final r in body) CommunityJoinRequest.fromJson(r),
              ])
            : const <CommunityJoinRequest>[],
      );

  /// `POST /api/communities/:id/requests/:requestId/accept`.
  Future<void> acceptJoinRequest(String id, String requestId) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/requests/${Uri.encodeComponent(requestId)}/accept',
        ApiClient.ignoreBody,
      );

  /// `POST /api/communities/:id/requests/:requestId/decline`.
  Future<void> declineJoinRequest(String id, String requestId) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/requests/${Uri.encodeComponent(requestId)}/decline',
        ApiClient.ignoreBody,
      );

  /// `PATCH /api/communities/:id/members/:userId/role`.
  Future<Map<String, Object?>> updateMemberRole(
    String id,
    String userId,
    String role,
  ) =>
      _client.patch(
        '/api/communities/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}/role',
        ApiClient.objectBody,
        body: {'role': role},
      );

  /// `DELETE /api/communities/:id/members/:userId`.
  Future<void> removeMember(String id, String userId) => _client.delete(
        '/api/communities/${Uri.encodeComponent(id)}/members/${Uri.encodeComponent(userId)}',
        ApiClient.ignoreBody,
      );

  /// `POST /api/communities/:id/transfer-ownership`.
  Future<void> transferOwnership(String id, String userId) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/transfer-ownership',
        ApiClient.ignoreBody,
        body: {'userId': userId},
      );

  /// `GET /api/communities/moderator-permissions`.
  Future<List<ModeratorPermission>> getModeratorPermissions() => _client.get(
        '/api/communities/moderator-permissions',
        (body) {
          final json = JsonReader.map(body, 'moderatorPermissions');
          final raw = json['permissions'];
          if (raw is! List) return const <ModeratorPermission>[];
          return List.unmodifiable([
            for (final p in raw) ModeratorPermission.fromJson(p),
          ]);
        },
      );

  /// `POST /api/communities/:id/moderator-notice/ack`.
  Future<void> acknowledgeModeratorNotice(String id) => _client.post(
        '/api/communities/${Uri.encodeComponent(id)}/moderator-notice/ack',
        ApiClient.ignoreBody,
      );
}
