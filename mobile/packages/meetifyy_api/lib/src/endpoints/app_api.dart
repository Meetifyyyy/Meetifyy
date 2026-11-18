import '../api_client.dart';
import '../models/app_version_policy.dart';
import '../transport/request_flags.dart';

/// `/api/app/*`.
class AppApi {
  AppApi(this._client);

  final ApiClient _client;

  /// `GET /api/app/version` (public, cached 60 s by the server). The caller
  /// fails open: any failure means no gate.
  Future<AppVersionPolicy> version() => _client.get(
        '/api/app/version',
        AppVersionPolicy.fromJson,
        flags: const RequestFlags(public: true, timeout: Duration(seconds: 10)),
      );
}
