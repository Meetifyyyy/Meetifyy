import 'dart:convert';
import 'dart:io';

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
  };

  test('a complete config parses', () {
    final config = AppConfig.parse(valid, allowLocalhost: false);
    expect(config.environment, AppEnvironment.development);
    expect(config.apiUrl.host, 'api.example.test');
    expect(config.storagePublicUrl, isNull);
    expect(config.sentryDsn, isNull);
    expect(config.isProduction, isFalse);
  });

  test('problems are reported by key, never by value', () {
    final bad = {
      ...valid,
      'MEETIFYY_ENV': 'staging',
      'MEETIFYY_API_URL': 'http://api.example.test',
      'MEETIFYY_SUPABASE_ANON_KEY': '',
    };
    expect(
      () => AppConfig.parse(bad, allowLocalhost: false),
      throwsA(
        isA<AppConfigError>()
            .having((e) => e.problems, 'problems', hasLength(3))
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

  // 2.0.0 (3) shipped to closed testing with MEETIFYY_ENV "playtest", which
  // this parser rejects, so every install stopped on the critical error
  // screen. Every flavour's value, from the examples and from the generator
  // that writes the real files, must be one the app starts with.
  group('every flavour config names an environment the app accepts', () {
    final examples = Directory('config').listSync().whereType<File>().where((f) => f.path.endsWith('.example.json'));

    test('there are examples to check', () => expect(examples, isNotEmpty));

    for (final file in examples) {
      test(file.uri.pathSegments.last, () {
        final env = (jsonDecode(file.readAsStringSync()) as Map<String, Object?>)['MEETIFYY_ENV'];
        expect(() => AppConfig.parse({...valid, 'MEETIFYY_ENV': '$env'}, allowLocalhost: false), returnsNormally);
      });
    }

    test('tool/config/make_config.py', () {
      final source = File('../tool/config/make_config.py').readAsStringSync();
      final line = RegExp(r'^FLAVOR_ENV = \{(.*)\}$', multiLine: true).firstMatch(source);
      expect(line, isNotNull, reason: 'FLAVOR_ENV not found');
      final values = RegExp(r'"\w+": "(\w+)"').allMatches(line!.group(1)!).map((m) => m.group(1)!).toList();
      expect(values, hasLength(3));
      for (final env in values) {
        expect(() => AppConfig.parse({...valid, 'MEETIFYY_ENV': env}, allowLocalhost: false), returnsNormally, reason: env);
      }
    });
  });
}
