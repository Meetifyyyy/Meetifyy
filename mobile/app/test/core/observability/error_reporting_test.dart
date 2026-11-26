import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/error_fallback.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/observability/error_reporting.dart';
import 'package:meetifyy/core/observability/sentry_scrub.dart';
import 'package:meetifyy/shared/errors/error_screens.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

AppConfig _config({String? dsn, String sentryEnvironment = '', AppEnvironment env = AppEnvironment.development}) =>
    AppConfig(
      environment: env,
      apiUrl: Uri.parse('https://api.example.test'),
      siteUrl: Uri.parse('https://example.test'),
      storagePublicUrl: null,
      supabaseUrl: Uri.parse('https://supabase.example.test'),
      supabaseAnonKey: 'public-anon-key',
      sentryDsn: dsn == null ? null : Uri.parse(dsn),
      sentryEnvironment: sentryEnvironment,
      facebookAppId: '',
    );

void main() {
  group('scrubbing (the website\'s rules)', () {
    test('URLs keep path and parameter names, never values', () {
      expect(SentryScrub.scrubUrl('/api/search?q=aarav&limit=20'), '/api/search?q=%5BFiltered%5D&limit=%5BFiltered%5D');
      expect(SentryScrub.scrubUrl('/api/posts/1'), '/api/posts/1');
      expect(
        SentryScrub.scrubText('GET https://api.x.test/api/search?q=secret+crush failed'),
        'GET https://api.x.test/api/search?q=%5BFiltered%5D failed',
      );
    });

    test('credential and personal keys are redacted anywhere', () {
      for (final key in ['password', 'refreshToken', 'Authorization', 'cookie', 'email', 'phone', 'text', 'otp']) {
        expect(SentryScrub.isSensitiveKey(key), isTrue, reason: key);
      }
      expect(SentryScrub.isSensitiveKey('postId'), isFalse);
      expect(
        SentryScrub.scrubValue({
          'postId': 'p1',
          'nested': {'refreshToken': 'r', 'url': '/a?b=c'},
        }),
        {
          'postId': 'p1',
          'nested': {'refreshToken': '[Filtered]', 'url': '/a?b=%5BFiltered%5D'},
        },
      );
    });

    test('an event loses cookies, bodies, credential headers and all of the user but the id', () {
      final event = SentryEvent(
        request: SentryRequest(
          url: '/api/messages?cursor=abc',
          method: 'GET',
          cookies: 'mf_sid=1',
          data: {'text': 'hi'},
          headers: {'Authorization': 'Bearer x', 'Accept': 'application/json'},
        ),
        user: SentryUser(id: 'u1', email: 'a@b.c', username: 'aarav'),
        exceptions: [SentryException(type: 'X', value: 'failed GET /api/search?q=hello')],
        breadcrumbs: [
          Breadcrumb(category: 'console', message: 'secret message text'),
          Breadcrumb(category: 'http', data: {'url': '/api/search?q=x', 'token': 't'}),
        ],
      );
      final out = SentryScrub.scrubEvent(event);
      expect(out.request!.cookies, isNull);
      expect(out.request!.data, isNull);
      expect(out.request!.headers, {'Accept': 'application/json'});
      expect(out.request!.url, '/api/messages?cursor=%5BFiltered%5D');
      expect(out.user!.id, 'u1');
      expect(out.user!.email, isNull);
      expect(out.user!.username, isNull);
      expect(out.exceptions!.single.value, 'failed GET /api/search?q=%5BFiltered%5D');
      expect(out.breadcrumbs, hasLength(1), reason: 'console crumbs dropped');
      expect(out.breadcrumbs!.single.data, {'url': '/api/search?q=%5BFiltered%5D', 'token': '[Filtered]'});
    });

    test('the feature tag comes from the route', () {
      expect(SentryScrub.featureFromPath('/messages/abc'), 'messages');
      expect(SentryScrub.featureFromPath('/profile/aarav?tab=posts'), 'profile');
      expect(SentryScrub.featureFromPath(null), 'home');
    });
  });

  group('when Sentry is on', () {
    test('off without a DSN', () {
      String? reason;
      expect(SentrySetup.decide(_config(), off: (r) => reason = r), isNull);
      expect(reason, contains('DSN'));
    });

    test('off when the declared environment is not the build\'s own', () {
      String? reason;
      final setup = SentrySetup.decide(
        _config(dsn: 'https://k@o1.ingest.sentry.io/2', sentryEnvironment: 'production'),
        off: (r) => reason = r,
      );
      expect(setup, isNull);
      expect(reason, contains('does not match'));
    });

    test('on: the build\'s environment and the meetifyy-android release', () {
      final setup = SentrySetup.decide(
        _config(dsn: 'https://k@o1.ingest.sentry.io/2', sentryEnvironment: 'development'),
        version: '2.0.0',
        commit: 'abc123def456',
      )!;
      expect(setup.environment, 'development');
      expect(setup.release, 'meetifyy-android@2.0.0+abc123def456');
      expect(
        SentrySetup.decide(_config(dsn: 'https://k@o1.ingest.sentry.io/2', env: AppEnvironment.production))!.environment,
        'production',
      );
    });

    test('a dropped connection or timeout is not reported', () {
      expect(ErrorReporting.isNoise(const SocketException('x')), isTrue);
      expect(ErrorReporting.isNoise(TimeoutException('x')), isTrue);
      expect(ErrorReporting.isNoise(StateError('bug')), isFalse);
    });
  });

  group('a widget that fails to build (release builds)', () {
    Widget host({required double height}) => MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 390, height: height, child: const _Throws()),
            ),
          ),
        );

    late ErrorWidgetBuilder previous;
    setUp(() {
      previous = ErrorWidget.builder;
      ErrorWidget.builder = errorFallback;
    });
    tearDown(() => ErrorWidget.builder = previous);

    testWidgets('filling a screen: the route error screen', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(host(height: 700));
      expect(tester.takeException(), isNotNull);
      expect(find.byType(RouteErrorView), findsOneWidget);
      expect(find.text('Something went wrong'), findsOneWidget);
      expect(find.text('Try Again'), findsOneWidget);
      expect(find.text('Back to Home'), findsOneWidget);
    });

    testWidgets('a small piece of a screen: a quiet line in its place', (tester) async {
      usePhone(tester);
      await tester.pumpWidget(host(height: 60));
      expect(tester.takeException(), isNotNull);
      expect(find.byType(InlineErrorView), findsOneWidget);
      expect(find.byType(RouteErrorView), findsNothing);
    });
  });

  testWidgets('the critical error screen: its words and both buttons', (tester) async {
    usePhone(tester);
    var retried = 0;
    var home = 0;
    await tester.pumpWidget(
      MeetifyyTheme(
        data: MeetifyyThemeData.light,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: CriticalErrorView(onRetry: () => retried++, onHome: () => home++),
        ),
      ),
    );
    expect(find.textContaining('Oops!', findRichText: true), findsOneWidget);
    expect(find.text("We're already on it. Please try again in a moment."), findsOneWidget);
    await tester.tap(find.text('Try Again'));
    await tester.tap(find.text('Go Home'));
    await tester.pumpAndSettle();
    expect((retried, home), (1, 1));
  });
}

class _Throws extends StatelessWidget {
  const _Throws();

  @override
  Widget build(BuildContext context) => throw StateError('broken build');
}
