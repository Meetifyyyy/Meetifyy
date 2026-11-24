import 'api_client.dart';
import 'endpoints/academics_api.dart';
import 'endpoints/account_api.dart';
import 'endpoints/activities_api.dart';
import 'endpoints/app_api.dart';
import 'endpoints/auth_api.dart';
import 'endpoints/campus_api.dart';
import 'endpoints/campus_events_api.dart';
import 'endpoints/communities_api.dart';
import 'endpoints/confessions_api.dart';
import 'endpoints/instant_match_api.dart';
import 'endpoints/legal_api.dart';
import 'endpoints/media_api.dart';
import 'endpoints/messages_api.dart';
import 'endpoints/notifications_api.dart';
import 'endpoints/posts_api.dart';
import 'endpoints/push_api.dart';
import 'endpoints/reports_api.dart';
import 'endpoints/search_api.dart';
import 'endpoints/share_api.dart';
import 'endpoints/support_api.dart';
import 'endpoints/suspension_api.dart';
import 'endpoints/users_api.dart';
import 'endpoints/verification_api.dart';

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
        activities = ActivitiesApi(client),
        campus = CampusApi(client),
        campusEvents = CampusEventsApi(client),
        confessions = ConfessionsApi(client),
        instantMatch = InstantMatchApi(client),
        legal = LegalApi(client),
        suspension = SuspensionApi(client),
        media = MediaApi(client),
        messages = MessagesApi(client),
        posts = PostsApi(client),
        push = PushApi(client),
        search = SearchApi(client),
        share = ShareApi(client),
        support = SupportApi(client),
        reports = ReportsApi(client),
        verification = VerificationApi(client);

  final ApiClient client;
  final AuthApi auth;
  final AppApi app;
  final NotificationsApi notifications;
  final CommunitiesApi communities;
  final UsersApi users;
  final AcademicsApi academics;
  final AccountApi account;
  final ActivitiesApi activities;
  final CampusApi campus;
  final CampusEventsApi campusEvents;
  final ConfessionsApi confessions;
  final InstantMatchApi instantMatch;
  final LegalApi legal;
  final SuspensionApi suspension;
  final MediaApi media;
  final MessagesApi messages;
  final PostsApi posts;
  final PushApi push;
  final SearchApi search;
  final ShareApi share;
  final SupportApi support;
  final ReportsApi reports;
  final VerificationApi verification;
}
