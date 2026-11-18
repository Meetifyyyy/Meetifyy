import '../api_client.dart';
import '../models/community_summary.dart';

/// `/api/communities/*` (core/api/endpoints.js `communitiesApi`). The
/// directory, detail, posts and membership arrive with Communities (P8).
class CommunitiesApi {
  CommunitiesApi(this._client);

  final ApiClient _client;

  /// `GET /api/communities/mine`: the communities the user has joined. A body
  /// that is not a list reads as none, as the web's `Array.isArray` guard does.
  Future<List<CommunitySummary>> mine() => _client.get(
        '/api/communities/mine',
        (body) => body is List ? [for (final c in body) CommunitySummary.fromJson(c)] : const <CommunitySummary>[],
      );
}
