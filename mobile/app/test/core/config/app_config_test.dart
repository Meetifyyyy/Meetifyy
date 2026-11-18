import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/config/app_config.dart';

void main() {
  const valid = {
    'MEETIFYY_ENV': 'development',
    'MEETIFYY_API_URL': 'https://api.example.test',
    'MEETIFYY_SITE_URL': 'https://site.example.test',
    'MEETIFYY_STORAGE_PUBLIC_URL': '',
    'MEETIFYY_SUPABASE_URL': 'https://project.example.test',
    'MEETIFYY_SUPABASE_ANON_KEY': 'public-anon-key',
    'MEETIFYY_SENTRY_DSN': '',
    'MEETIFYY_SENTRY_ENVIRONMENT': 'development',
    'MEETIFYY_FACEBOOK_APP_ID': '',
    'MEETIFYY_IDEMPOTENCY_KEYS': 'true',
  };

  test('a complete config parses', () {
    final config = AppConfig.parse(valid, allowLocalhost: false);
    expect(config.environment, AppEnvironment.development);
    expect(config.apiUrl.host, 'api.example.test');
    expect(config.storagePublicUrl, isNull);
    expect(config.sentryDsn, isNull);
    expect(config.idempotencyKeys, isTrue);
    expect(config.isProduction, isFalse);
  });

  test('problems are reported by key, never by value', () {
    final bad = {
      ...valid,
      'MEETIFYY_ENV': 'staging',
      'MEETIFYY_API_URL': 'http://api.example.test',
      'MEETIFYY_SUPABASE_ANON_KEY': '',
      'MEETIFYY_IDEMPOTENCY_KEYS': 'yes',
    };
    expect(
      () => AppConfig.parse(bad, allowLocalhost: false),
      throwsA(
        isA<AppConfigError>()
            .having((e) => e.problems, 'problems', hasLength(4))
            .having((e) => e.toString(), 'message', isNot(contains('api.example.test'))),
      ),
    );
  });

  test('cleartext localhost is accepted only when allowed (mock API)', () {
    final local = {...valid, 'MEETIFYY_API_URL': 'http://localhost:4000'};
    expect(AppConfig.parse(local, allowLocalhost: true).apiUrl.port, 4000);
    expect(() => AppConfig.parse(local, allowLocalhost: false), throwsA(isA<AppConfigError>()));
    final remote = {...valid, 'MEETIFYY_API_URL': 'http://api.example.test'};
    expect(() => AppConfig.parse(remote, allowLocalhost: true), throwsA(isA<AppConfigError>()));
  });
}
