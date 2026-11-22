import '../api_client.dart';
import '../models/current_user.dart';
import '../models/post_models.dart';
import '../transport/json_reader.dart';
import '../transport/request_flags.dart';

/// `/api/users/*` (core/api/endpoints.js `users`), the calls built so far.
class UsersApi {
  UsersApi(this._client);

  final ApiClient _client;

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
}
