import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/dev/dev_tools.dart';

AppConfig _config(AppEnvironment environment) => AppConfig(
      environment: environment,
      apiUrl: Uri.parse('https://api.example.test'),
      siteUrl: Uri.parse('https://example.test'),
      storagePublicUrl: null,
      supabaseUrl: Uri.parse('https://supabase.example.test'),
      supabaseAnonKey: 'public-anon-key',
      sentryDsn: null,
      sentryEnvironment: '',
      facebookAppId: '',
      idempotencyKeys: false,
    );

bool _hasLab(List<RouteBase> routes) => routes.any((r) => r is GoRoute && r.path == Routes.devLab);

void main() {
  test('developer tools: development debug and profile builds only', () {
    expect(devToolsFor(_config(AppEnvironment.development), release: false), isTrue);
    // The closed-testing bundle is a release build on the development API.
    expect(devToolsFor(_config(AppEnvironment.development), release: true), isFalse);
    expect(devToolsFor(_config(AppEnvironment.production), release: false), isFalse);
    expect(devToolsFor(_config(AppEnvironment.production), release: true), isFalse);
  });

  test('the Component Lab route exists only with developer tools', () {
    expect(_hasLab(buildAppRoutes()), isFalse);
    expect(_hasLab(buildAppRoutes(devTools: true)), isTrue);
  });
}
