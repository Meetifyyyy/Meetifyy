import '../api_client.dart';
import '../models/current_user.dart';
import '../models/post_models.dart';
import '../models/profile_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/users/*` and `/api/follow-requests/*` (`core/api/endpoints.js` `users`).
class UsersApi {
  UsersApi(this._client);

  final ApiClient _client;

  /// `GET /api/users/:username`: fetches a user's full profile + stats.
  Future<UserProfile> getByUsername(String username) => _client.get(
        '/api/users/${Uri.encodeComponent(username)}',
        UserProfile.fromJson,
      );

  /// `GET /api/users/:username/followers`.
  Future<List<UserListItem>> getFollowers(
    String username, {
    int limit = 20,
    int offset = 0,
    String search = '',
  }) =>
      _client.get(
        '/api/users/${Uri.encodeComponent(username)}/followers',
        _parseUserList,
        query: {
          'limit': '$limit',
          'offset': '$offset',
          if (search.isNotEmpty) 'search': search,
        },
      );

  /// `GET /api/users/:username/following`.
  Future<List<UserListItem>> getFollowing(
    String username, {
    int limit = 20,
    int offset = 0,
    String search = '',
  }) =>
      _client.get(
        '/api/users/${Uri.encodeComponent(username)}/following',
        _parseUserList,
        query: {
          'limit': '$limit',
          'offset': '$offset',
          if (search.isNotEmpty) 'search': search,
        },
      );

  /// `POST /api/users/:username/follow`.
  Future<FollowResult> follow(String username) => _client.post(
        '/api/users/${Uri.encodeComponent(username)}/follow',
        FollowResult.fromJson,
      );

  /// `POST /api/users/:username/unfollow`.
  Future<FollowResult> unfollow(String username) => _client.post(
        '/api/users/${Uri.encodeComponent(username)}/unfollow',
        FollowResult.fromJson,
      );

  /// `GET /api/follow-requests`: pending requests to follow the viewer's
  /// private account, newest first.
  Future<FollowRequestsPage> getFollowRequests({
    String? cursor,
    int limit = 20,
  }) =>
      _client.get(
        '/api/follow-requests',
        FollowRequestsPage.fromJson,
        query: {
          'limit': '$limit',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `POST /api/follow-requests/:userId/accept`.
  Future<FollowRequestAnswerResult> acceptFollowRequest(String userId) =>
      _client.post(
        '/api/follow-requests/${Uri.encodeComponent(userId)}/accept',
        FollowRequestAnswerResult.fromJson,
      );

  /// `POST /api/follow-requests/:userId/decline`.
  Future<void> declineFollowRequest(String userId) => _client.post(
        '/api/follow-requests/${Uri.encodeComponent(userId)}/decline',
        ApiClient.ignoreBody,
      );

  /// `POST /api/users/block/:targetUserId`.
  Future<void> blockUser(String targetUserId) => _client.post(
        '/api/users/block/${Uri.encodeComponent(targetUserId)}',
        ApiClient.ignoreBody,
      );

  /// `DELETE /api/users/block/:targetUserId`.
  Future<void> unblockUser(String targetUserId) => _client.delete(
        '/api/users/block/${Uri.encodeComponent(targetUserId)}',
        ApiClient.ignoreBody,
      );

  /// `PATCH /api/users/me`: updates the signed-in profile and returns it.
  /// [bearer]: the sign-up hand-over, which runs before this app has a
  /// session (the provider session's access token, passed explicitly).
  Future<CurrentUser> updateMe(Map<String, Object?> changes, {String? bearer}) => _client.patch(
        '/api/users/me',
        (data) {
          final body = JsonReader.map(data, 'profile');
          // Some versions wrap the user in `{ user }`.
          return CurrentUser.fromJson(JsonReader.mapOrNull(body['user']) ?? body);
        },
        body: changes,
        flags: RequestFlags(bearer: bearer),
      );

  /// `POST /api/users/me/profile-prompt/later`: snoozes the profile-completion
  /// prompt server-side for this session (10 days or next sign-in).
  Future<void> snoozeProfilePrompt() => _client.post('/api/users/me/profile-prompt/later', ApiClient.ignoreBody);

  /// `GET /api/users/mention-search`: searches users for `@mention` suggestions
  /// in posts and comments (`endpoints.js:368`).
  Future<List<PostAuthor>> searchMentions({
    String query = '',
    String? communityId,
    int limit = 15,
  }) =>
      _client.get(
        '/api/users/mention-search',
        (data) {
          final list = data is List
              ? data
              : (JsonReader.mapOrNull(data)?['users'] as List<Object?>? ?? const <Object?>[]);
          return [
            for (final item in list)
              if (JsonReader.mapOrNull(item) != null) PostAuthor.fromJson(item),
          ];
        },
        query: {
          'limit': '$limit',
          if (query.isNotEmpty) 'q': query,
          if (communityId != null && communityId.isNotEmpty) 'communityId': communityId,
        },
      );

  static List<UserListItem> _parseUserList(Object? data) {
    final list = data is List
        ? data
        : (JsonReader.mapOrNull(data)?['users'] as List<Object?>? ?? const <Object?>[]);
    return [
      for (final item in list)
        if (JsonReader.mapOrNull(item) != null) UserListItem.fromJson(item),
    ];
  }
}
