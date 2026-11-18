/// The Meetifyy API client (mobile/docs/04-structure.md §2). Pure Dart.
library;

export 'src/api_client.dart' show ApiClient, Decode;
export 'src/api_config.dart';
export 'src/endpoints/app_api.dart';
export 'src/endpoints/auth_api.dart';
export 'src/meetifyy_api.dart';
export 'src/models/app_version_policy.dart';
export 'src/models/current_user.dart';
export 'src/transport/api_failure.dart';
export 'src/transport/idempotency_key.dart';
export 'src/transport/json_reader.dart';
export 'src/transport/refresh_coordinator.dart' show RefreshOutcome;
export 'src/transport/request_flags.dart';
export 'src/transport/session_credentials.dart';
