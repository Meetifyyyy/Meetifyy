import 'package:dio/dio.dart';

import '../api_client.dart';
import '../models/search_models.dart';

/// `/api/search/*` and `/api/trending/hashtags` (`core/api/endpoints.js` `searchApi`).
class SearchApi {
  SearchApi(this._client);

  final ApiClient _client;

  /// `GET /api/search`: global search or discovery feed (when [query] is empty).
  Future<SearchResultsPage> globalSearch({
    String query = '',
    String type = 'all',
    int limit = 30,
    String? cursor,
    CancelToken? cancelToken,
  }) {
    final trimmed = query.trim();
    return _client.get(
      '/api/search',
      SearchResultsPage.fromJson,
      query: {
        if (trimmed.isNotEmpty) 'q': trimmed,
        if (type.isNotEmpty && type != 'all') 'type': type,
        'limit': '$limit',
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
      cancel: cancelToken,
    );
  }

  /// `GET /api/search/suggestions`: fast typeahead matches.
  Future<SearchSuggestions> suggestions(
    String query, {
    CancelToken? cancelToken,
  }) =>
      _client.get(
        '/api/search/suggestions',
        SearchSuggestions.fromJson,
        query: {'q': query.trim()},
        cancel: cancelToken,
      );

  /// `GET /api/search/recent`.
  Future<List<String>> recentSearches() =>
      _client.get('/api/search/recent', _decodeRecentList);

  /// `POST /api/search/recent`.
  Future<List<String>> addRecentSearch(String term) => _client.post(
        '/api/search/recent',
        _decodeRecentList,
        body: {'term': term},
      );

  /// `DELETE /api/search/recent?term=<encodedTerm>`.
  Future<List<String>> removeRecentSearch(String term) => _client.delete(
        '/api/search/recent?term=${Uri.encodeQueryComponent(term)}',
        _decodeRecentList,
      );

  /// `DELETE /api/search/recent/clear`.
  Future<List<String>> clearRecentSearches() =>
      _client.delete('/api/search/recent/clear', _decodeRecentList);

  /// `GET /api/trending/hashtags`.
  Future<TrendingHashtagsResponse> trendingHashtags() =>
      _client.get('/api/trending/hashtags', TrendingHashtagsResponse.fromJson);

  static List<String> _decodeRecentList(Object? data) {
    if (data is! List) return const <String>[];
    return List.unmodifiable([
      for (final item in data)
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ]);
  }
}
