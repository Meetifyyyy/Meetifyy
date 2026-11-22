import 'api_client.dart';
import 'endpoints/academics_api.dart';
import 'endpoints/account_api.dart';
import 'endpoints/app_api.dart';
import 'endpoints/auth_api.dart';
import 'endpoints/communities_api.dart';
import 'endpoints/legal_api.dart';
import 'endpoints/media_api.dart';
import 'endpoints/notifications_api.dart';
import 'endpoints/posts_api.dart';
import 'endpoints/reports_api.dart';
import 'endpoints/share_api.dart';
import 'endpoints/suspension_api.dart';
import 'endpoints/users_api.dart';

/// The API, one object per module (core/api/endpoints.js). Modules are added
/// as the phases that use them are built.
class MeetifyyApi {
  MeetifyyApi(this.client, {DateTime Function()? clock})
      : auth = AuthApi(client, clock: clock),
        app = AppApi(client),
        notifications = NotificationsApi(client),
        communities = CommunitiesApi(client),
        users = UsersApi(client),
        academics = AcademicsApi(client),
        account = AccountApi(client),
        legal = LegalApi(client),
        suspension = SuspensionApi(client),
        media = MediaApi(client),
        posts = PostsApi(client),
        share = ShareApi(client),
        reports = ReportsApi(client);

  final ApiClient client;
  final AuthApi auth;
  final AppApi app;
  final NotificationsApi notifications;
  final CommunitiesApi communities;
  final UsersApi users;
  final AcademicsApi academics;
  final AccountApi account;
  final LegalApi legal;
  final SuspensionApi suspension;
  final MediaApi media;
  final PostsApi posts;
  final ShareApi share;
  final ReportsApi reports;
}
