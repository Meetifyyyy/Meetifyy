import '../api_client.dart';
import '../transport/request_flags.dart';

/// `/api/academics/*`.
class AcademicsApi {
  AcademicsApi(this._client);

  final ApiClient _client;

  /// `GET /api/academics/catalog`: every course and its branches, as the
  /// server sends it (decoded by the app's academic catalog). Public: sign-up
  /// asks before there is a session.
  Future<Object?> catalog() => _client.get('/api/academics/catalog', (data) => data, flags: const RequestFlags(public: true));
}
