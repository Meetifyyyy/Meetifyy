import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/platform/url_launcher_service.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/features/info/info.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:url_launcher/url_launcher.dart';

AppConfig _testConfig() => AppConfig.parse(const {
      'MEETIFYY_ENV': 'development',
      'MEETIFYY_API_URL': 'https://api.example.test',
      'MEETIFYY_SITE_URL': 'https://dev.meetifyy.app/',
      'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
      'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
    });

void main() {
  test('OpenWebsiteDocumentScreen.buildWebsiteUri trims trailing slash and preserves query', () {
    final uri = OpenWebsiteDocumentScreen.buildWebsiteUri(
      Uri.parse('https://dev.meetifyy.app/'),
      '/help-and-support',
      query: 'q=delete%20account',
    );
    expect(uri.toString(), 'https://dev.meetifyy.app/help-and-support?q=delete%20account');
  });

  testWidgets('AboutScreen forces light palette even under dark theme and renders all 6 sections',
      (tester) async {
    usePhone(tester, top: 32, bottom: 24);
    final launched = <Uri>[];

    final router = GoRouter(
      initialLocation: Routes.about,
      routes: [
        GoRoute(path: Routes.opening, builder: (_, _) => const Text('Opening')),
        GoRoute(path: Routes.about, builder: (_, _) => const AboutScreen()),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionStatusProvider.overrideWithValue(SessionStatus.signedOut),
          externalUrlLauncherProvider.overrideWithValue((uri, {mode = LaunchMode.externalApplication}) async {
            launched.add(uri);
            return true;
          }),
        ],
        child: MeetifyyTheme(
          data: MeetifyyThemeData.dark,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: WidgetsApp.router(
              color: const Color(0xFFFFFFFF),
              routerConfig: router,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('About Meetifyy'), findsOneWidget);
    expect(find.text('ABOUT MEETIFYY'), findsOneWidget);
    expect(find.text("What You'll Find Here"), findsOneWidget);
    expect(find.text('Why We Built This'), findsOneWidget);
    expect(find.text('Built for Real Connections'), findsOneWidget);
    expect(find.text('What We Care About'), findsOneWidget);
    expect(find.text('Join the Community'), findsOneWidget);
    expect(find.text('Get in Touch'), findsOneWidget);

    // Pinned to light heading color despite dark ancestor theme.
    final titleWidget = tester.widget<Text>(find.text('About Meetifyy'));
    expect(titleWidget.style?.color, const Color(0xFF0C0A09));

    // Back from signed-out About with no history returns to Opening.
    await tester.tap(find.bySemanticsLabel('Go back'));
    await tester.pumpAndSettle();
    expect(find.text('Opening'), findsOneWidget);
  });

  testWidgets('OpenWebsiteDocumentScreen hands off to browser and pops back', (tester) async {
    usePhone(tester, top: 32, bottom: 24);
    final launched = <Uri>[];

    final router = GoRouter(
      initialLocation: Routes.opening,
      routes: [
        GoRoute(path: Routes.opening, builder: (_, _) => const Text('Origin Screen')),
        GoRoute(
          path: '/help-and-support',
          builder: (_, state) => OpenWebsiteDocumentScreen(
            path: '/help-and-support',
            query: state.uri.query,
          ),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(_testConfig()),
          sessionStatusProvider.overrideWithValue(SessionStatus.signedOut),
          externalUrlLauncherProvider.overrideWithValue((uri, {mode = LaunchMode.externalApplication}) async {
            launched.add(uri);
            return true;
          }),
        ],
        child: MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: WidgetsApp.router(
              color: const Color(0xFFFFFFFF),
              routerConfig: router,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Push website doc with query params from Origin Screen
    unawaited(router.push('/help-and-support?q=verification'));
    await tester.pumpAndSettle();

    expect(launched, [Uri.parse('https://dev.meetifyy.app/help-and-support?q=verification')]);
    expect(find.text('Origin Screen'), findsOneWidget);
  });

  testWidgets('OpenWebsiteDocumentScreen shows fallback card when external browser launch fails',
      (tester) async {
    usePhone(tester, top: 32, bottom: 24);
    var attempts = 0;

    final router = GoRouter(
      initialLocation: '/privacy-policy',
      routes: [
        GoRoute(path: Routes.opening, builder: (_, _) => const Text('Opening')),
        GoRoute(
          path: '/privacy-policy',
          builder: (_, _) => const OpenWebsiteDocumentScreen(path: '/privacy-policy'),
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appConfigProvider.overrideWithValue(_testConfig()),
          sessionStatusProvider.overrideWithValue(SessionStatus.signedOut),
          externalUrlLauncherProvider.overrideWithValue((uri, {mode = LaunchMode.externalApplication}) async {
            attempts++;
            return false;
          }),
        ],
        child: MeetifyyTheme(
          data: MeetifyyThemeData.light,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: WidgetsApp.router(
              color: const Color(0xFFFFFFFF),
              routerConfig: router,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(attempts, 1);
    expect(find.text('Privacy Policy'), findsOneWidget);
    expect(find.text('Opens in your browser'), findsOneWidget);
    expect(find.text('https://dev.meetifyy.app/privacy-policy'), findsOneWidget);
    expect(find.text('Open on Meetifyy'), findsOneWidget);
  });
}
