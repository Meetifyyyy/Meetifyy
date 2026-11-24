import '../api_client.dart';
import '../models/confession_models.dart';
import '../transport/api_failure.dart';
import '../transport/json_reader.dart';

/// `/api/confessions*`.
class ConfessionsApi {
  ConfessionsApi(this._client);

  final ApiClient _client;

  /// `GET /api/confessions/me` -> null when the user has not chosen a handle yet.
  Future<ConfessionProfile?> getProfile() async {
    try {
      return await _client.get('/api/confessions/me', (data) {
        final map = JsonReader.mapOrNull(data);
        final inner = map?['profile'];
        if (inner == null) return null;
        return ConfessionProfile.fromJson(inner);
      });
    } on HttpFailure catch (error) {
      if (error.status == 404) return null;
      rethrow;
    }
  }

  /// `GET /api/confessions/handle-availability?handle=...`.
  Future<HandleAvailability> checkHandleAvailability(String handle) =>
      _client.get(
        '/api/confessions/handle-availability',
        HandleAvailability.fromJson,
        query: {'handle': handle},
      );

  /// `POST /api/confessions/profile`.
  Future<ConfessionProfile> createProfile(String handle) => _client.post(
        '/api/confessions/profile',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return ConfessionProfile.fromJson(map?['profile'] ?? data);
        },
        body: {'handle': handle},
      );

  /// `GET /api/confessions`.
  Future<ConfessionPage> list({int limit = 20, String? cursor}) => _client.get(
        '/api/confessions',
        ConfessionPage.fromJson,
        query: <String, Object?>{
          'limit': limit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        },
      );

  /// `POST /api/confessions`.
  Future<Confession> create(String content) => _client.post(
        '/api/confessions',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return Confession.fromJson(map?['confession'] ?? data);
        },
        body: {'content': content},
      );

  /// `POST /api/confessions/sync`.
  Future<ConfessionSyncResult> sync({
    String? after,
    List<String> ids = const <String>[],
  }) =>
      _client.post(
        '/api/confessions/sync',
        ConfessionSyncResult.fromJson,
        body: <String, Object?>{
          if (after != null && after.isNotEmpty) 'after': after,
          'ids': ids,
        },
      );

  /// `GET /api/confessions/:id`.
  Future<Confession> getById(String id) => _client.get(
        '/api/confessions/${Uri.encodeComponent(id)}',
        (data) {
          final map = JsonReader.mapOrNull(data);
          return Confession.fromJson(map?['confession'] ?? data);
        },
      );

  /// `PUT /api/confessions/:id/reaction`.
  Future<ConfessionReactionState> setReaction(
    String id,
    ConfessionReactionKey reaction,
  ) =>
      _client.put(
        '/api/confessions/${Uri.encodeComponent(id)}/reaction',
        ConfessionReactionState.fromJson,
        body: {'reaction': reaction.wireName},
      );

  /// `DELETE /api/confessions/:id/reaction`.
  Future<ConfessionReactionState> removeReaction(String id) => _client.delete(
        '/api/confessions/${Uri.encodeComponent(id)}/reaction',
        ConfessionReactionState.fromJson,
      );

  /// `DELETE /api/confessions/:id`.
  Future<void> delete(String id) => _client.delete(
        '/api/confessions/${Uri.encodeComponent(id)}',
        ApiClient.ignoreBody,
      );
}
