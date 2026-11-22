/// The Meetifyy API client (mobile/docs/04-structure.md §2). Pure Dart.
library;

export 'package:dio/dio.dart' show CancelToken;

export 'src/api_client.dart' show ApiClient, Decode;
export 'src/api_config.dart';
export 'src/endpoints/academics_api.dart';
export 'src/endpoints/account_api.dart';
export 'src/endpoints/app_api.dart';
export 'src/endpoints/auth_api.dart';
export 'src/endpoints/communities_api.dart';
export 'src/endpoints/legal_api.dart';
export 'src/endpoints/media_api.dart';
export 'src/endpoints/notifications_api.dart';
export 'src/endpoints/posts_api.dart';
export 'src/endpoints/reports_api.dart';
export 'src/endpoints/share_api.dart';
export 'src/endpoints/supabase_auth_api.dart';
export 'src/endpoints/suspension_api.dart';
export 'src/endpoints/users_api.dart';
export 'src/media/media_fetcher.dart';
export 'src/media/media_refs.dart';
export 'src/media/media_signer.dart';
export 'src/meetifyy_api.dart';
export 'src/models/app_version_policy.dart';
export 'src/models/community_summary.dart';
export 'src/models/current_user.dart';
export 'src/models/post_models.dart';
export 'src/models/profile_models.dart';
export 'src/transport/api_failure.dart';
export 'src/transport/idempotency_key.dart';
export 'src/transport/json_reader.dart';
export 'src/transport/refresh_coordinator.dart' show RefreshOutcome;
export 'src/transport/request_flags.dart';
export 'src/transport/session_credentials.dart';
