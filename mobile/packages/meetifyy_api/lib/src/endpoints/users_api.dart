import '../api_client.dart';
import '../models/current_user.dart';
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
}
