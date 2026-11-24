import 'package:dio/dio.dart';

import '../api_client.dart';
import '../models/instant_match_models.dart';

/// `/api/instant-match*`.
class InstantMatchApi {
  InstantMatchApi(this._client);

  final ApiClient _client;

  /// `GET /api/instant-match/state` — boot read returning matching snapshot &
  /// active/ended 24h chat state.
  Future<InstantMatchStateResponse> getState({CancelToken? cancelToken}) =>
      _client.get(
        '/api/instant-match/state',
        InstantMatchStateResponse.fromJson,
        cancel: cancelToken,
      );
}
