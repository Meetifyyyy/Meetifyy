import 'api_client.dart';
import 'endpoints/app_api.dart';
import 'endpoints/auth_api.dart';

/// The API, one object per module (core/api/endpoints.js). Modules are added
/// as the phases that use them are built.
class MeetifyyApi {
  MeetifyyApi(this.client, {DateTime Function()? clock})
      : auth = AuthApi(client, clock: clock),
        app = AppApi(client);

  final ApiClient client;
  final AuthApi auth;
  final AppApi app;
}
