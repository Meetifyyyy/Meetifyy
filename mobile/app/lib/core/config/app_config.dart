import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Which backend environment a build talks to. `playtest` builds are
/// development (the closed-testing bundle uses the dev API, D-040).
enum AppEnvironment { development, production }

/// The public build values, read from `--dart-define-from-file=config/<flavour>.json`.
///
/// This is the only file that reads build defines (like the backend's
/// `env.ts`, D-030). Nothing here is secret: every value is also in the
/// website's public bundle. Values are validated once at start-up and a bad
/// build fails loudly, naming the key but never printing a value.
@immutable
class AppConfig {
  const AppConfig({
    required this.environment,
    required this.apiUrl,
    required this.siteUrl,
    required this.storagePublicUrl,
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    required this.sentryDsn,
    required this.sentryEnvironment,
    required this.facebookAppId,
    required this.idempotencyKeys,
  });

  /// The values compiled into this build.
  /// Whether this build may talk to a mock API on localhost (see [AppConfig.parse]).
  static const bool localhostAllowed =
      kDebugMode || (kProfileMode && bool.fromEnvironment('MEETIFYY_MOCK_API'));

  factory AppConfig.fromEnvironment() => AppConfig.parse(const {
        'MEETIFYY_ENV': String.fromEnvironment('MEETIFYY_ENV'),
        'MEETIFYY_API_URL': String.fromEnvironment('MEETIFYY_API_URL'),
        'MEETIFYY_SITE_URL': String.fromEnvironment('MEETIFYY_SITE_URL'),
        'MEETIFYY_STORAGE_PUBLIC_URL': String.fromEnvironment('MEETIFYY_STORAGE_PUBLIC_URL'),
        'MEETIFYY_SUPABASE_URL': String.fromEnvironment('MEETIFYY_SUPABASE_URL'),
        'MEETIFYY_SUPABASE_ANON_KEY': String.fromEnvironment('MEETIFYY_SUPABASE_ANON_KEY'),
        'MEETIFYY_SENTRY_DSN': String.fromEnvironment('MEETIFYY_SENTRY_DSN'),
        'MEETIFYY_SENTRY_ENVIRONMENT': String.fromEnvironment('MEETIFYY_SENTRY_ENVIRONMENT'),
        'MEETIFYY_FACEBOOK_APP_ID': String.fromEnvironment('MEETIFYY_FACEBOOK_APP_ID'),
        'MEETIFYY_IDEMPOTENCY_KEYS': String.fromEnvironment('MEETIFYY_IDEMPOTENCY_KEYS'),
      });

  /// Validates [values] (keys as in `config/*.example.json`).
  ///
  /// [allowLocalhost] permits `http://localhost` / `127.0.0.1` API and site
  /// URLs for the mock API used in UI verification: in debug builds, and in a
  /// profile build made with `--dart-define=MEETIFYY_MOCK_API=true` (to
  /// measure signed-in screens without a real account). Never in release.
  factory AppConfig.parse(Map<String, String> values, {bool allowLocalhost = localhostAllowed}) {
    final problems = <String>[];
    String value(String key) => (values[key] ?? '').trim();

    Uri? url(String key, {required bool required}) {
      final raw = value(key);
      if (raw.isEmpty) {
        if (required) problems.add('$key is missing');
        return null;
      }
      final uri = Uri.tryParse(raw);
      final local = uri != null && (uri.host == 'localhost' || uri.host == '127.0.0.1');
      final ok = uri != null && uri.host.isNotEmpty && (uri.scheme == 'https' || (allowLocalhost && local && uri.scheme == 'http'));
      if (!ok) {
        problems.add('$key must be an https URL');
        return null;
      }
      return uri;
    }

    final environment = switch (value('MEETIFYY_ENV')) {
      'development' => AppEnvironment.development,
      'production' => AppEnvironment.production,
      _ => null,
    };
    if (environment == null) problems.add('MEETIFYY_ENV must be "development" or "production"');

    final apiUrl = url('MEETIFYY_API_URL', required: true);
    final siteUrl = url('MEETIFYY_SITE_URL', required: true);
    final storageUrl = url('MEETIFYY_STORAGE_PUBLIC_URL', required: false);
    final supabaseUrl = url('MEETIFYY_SUPABASE_URL', required: true);
    final sentryDsn = url('MEETIFYY_SENTRY_DSN', required: false);
    if (value('MEETIFYY_SUPABASE_ANON_KEY').isEmpty) problems.add('MEETIFYY_SUPABASE_ANON_KEY is missing');

    final idempotency = value('MEETIFYY_IDEMPOTENCY_KEYS');
    if (idempotency.isNotEmpty && idempotency != 'true' && idempotency != 'false') {
      problems.add('MEETIFYY_IDEMPOTENCY_KEYS must be "true" or "false"');
    }

    if (problems.isNotEmpty) throw AppConfigError(problems);
    return AppConfig(
      environment: environment!,
      apiUrl: apiUrl!,
      siteUrl: siteUrl!,
      storagePublicUrl: storageUrl,
      supabaseUrl: supabaseUrl!,
      supabaseAnonKey: value('MEETIFYY_SUPABASE_ANON_KEY'),
      sentryDsn: sentryDsn,
      sentryEnvironment: value('MEETIFYY_SENTRY_ENVIRONMENT'),
      facebookAppId: value('MEETIFYY_FACEBOOK_APP_ID'),
      idempotencyKeys: idempotency == 'true',
    );
  }

  final AppEnvironment environment;

  /// The API origin, e.g. https://dev-api.example (requests add `/api/...`).
  final Uri apiUrl;

  /// The public website, for links that open there (legal pages, help).
  final Uri siteUrl;

  /// The public media bucket's host, when media URLs are built client-side.
  final Uri? storagePublicUrl;

  /// Supabase project URL, for the one GoTrue call the sign-up makes.
  final Uri supabaseUrl;

  /// The Supabase anon key (public by design; gated by row-level security).
  final String supabaseAnonKey;

  /// Sentry ingest DSN; null turns error reporting off.
  final Uri? sentryDsn;
  final String sentryEnvironment;

  /// Facebook app id for the Instagram Stories share (empty disables it).
  final String facebookAppId;

  /// Whether mutations send `Idempotency-Key` headers.
  final bool idempotencyKeys;

  bool get isProduction => environment == AppEnvironment.production;
}

/// A build whose config is unusable. Names the keys, never the values.
class AppConfigError extends Error {
  AppConfigError(this.problems);

  final List<String> problems;

  @override
  String toString() => 'AppConfigError: ${problems.join('; ')}. '
      'Build with --dart-define-from-file=config/<flavour>.json (see mobile/tool/config/make_config.py).';
}

/// The build's config, provided by bootstrap (overridden in tests).
final appConfigProvider = Provider<AppConfig>(
  (ref) => throw StateError('appConfigProvider must be overridden by bootstrap'),
);
