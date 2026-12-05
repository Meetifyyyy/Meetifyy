import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/introduction_due.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/signup_in_progress.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/feed/feed.dart';
import 'package:meetifyy/features/introduction/screens/introduction_screen.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_test_support/phone.dart';

CurrentUser _user([Map<String, Object?>? introduction]) => CurrentUser.fromJson({
      'id': 'u1',
      'username': 'asha',
      'introduction': ?introduction,
    });

Map<String, Object?> _status({int completed = 0, int step = 0, int version = 1}) =>
    {'version': version, 'completedVersion': completed, 'step': step};

void main() {
  late _Server server;
  late ProviderContainer container;

  Future<void> pumpApp(WidgetTester tester, SessionState session) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    server = _Server();
    final store = _Store();
    container = ProviderContainer(
      overrides: [
        initialSessionProvider.overrideWithValue(session),
        sessionStoreProvider.overrideWithValue(store),
        timezoneProvider.overrideWithValue(() async => null),
        appConfigProvider.overrideWithValue(
          AppConfig.parse(const {
            'MEETIFYY_ENV': 'development',
            'MEETIFYY_API_URL': 'https://api.example.test',
            'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
            'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
            'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
          }),
        ),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () {},
              adapter: server,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));
  }

  /// Pumps frame by frame: no page of the app may be drawn in any of them.
  Future<void> expectNoAppFor(WidgetTester tester, {int frames = 30}) async {
    for (var i = 0; i < frames; i++) {
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);
      expect(find.byType(LoginScreen, skipOffstage: false), findsNothing);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  test('who still has to see it', () {
    expect(dueIntroduction(SessionState.signedOut), 0);
    expect(dueIntroduction(SessionState.signedIn(_user(_status()))), 1);
    expect(dueIntroduction(SessionState.signedIn(_user(_status(completed: 1)))), 0);
    expect(dueIntroduction(SessionState.signedIn(_user(_status(completed: 1, version: 2)))), 0,
        reason: 'this build does not have version 2');
    expect(dueIntroduction(SessionState.signedIn(_user(_status(version: 0)))), 0);
    expect(dueIntroduction(SessionState.signedIn(_user())), 0, reason: 'a server without the introduction');
    expect(dueIntroduction(SessionState.signedIn(_user(), fromCache: true)), 1,
        reason: 'saved before the introduction existed');
  });

  testWidgets('five slides, Back and Next, then Home once the server has recorded it', (tester) async {
    await pumpApp(tester, SessionState.signedIn(_user(_status())));
    await expectNoAppFor(tester);
    expect(find.bySemanticsLabel('Your campus, all in one place.'), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsNothing);
    expect(await tester.binding.handlePopRoute(), isFalse, reason: 'Back leaves the app, not the introduction');

    await tester.tap(find.bySemanticsLabel('Next'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('Your next conversation starts here.'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('Your campus, all in one place.'), findsOneWidget);

    for (final title in [
      'Your next conversation starts here.',
      'Find your people.',
      'There’s always something happening.',
      'You’re in. Make yourself at home.',
    ]) {
      await tester.tap(find.bySemanticsLabel('Next'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.bySemanticsLabel(title), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    expect(server.steps, [1, 0, 1, 2, 3, 4]);

    // Refused: it stays.
    server.failComplete = true;
    await tester.tap(find.bySemanticsLabel('Let’s get started.'));
    await tester.pump(const Duration(milliseconds: 100));
    await expectNoAppFor(tester);
    expect(find.text('That didn’t go through. Please try again.'), findsOneWidget);

    server.failComplete = false;
    await tester.tap(find.bySemanticsLabel('Let’s get started.'));
    for (var i = 0; i < 60 && find.byType(IntroductionScreen).evaluate().isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    // The first frame after it is Home, with nothing in between.
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.pumpAndSettle();
    expect(container.read(appRouterProvider).state.uri.path, '/home');
  });

  testWidgets('signing in shows it before any page', (tester) async {
    await pumpApp(tester, SessionState.signedOut);
    await tester.pumpAndSettle();
    container.read(appRouterProvider).go('/login');
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);

    server.profile = {'id': 'u1', 'username': 'asha', 'introduction': _status(step: 2)};
    unawaited(container.read(sessionControllerProvider.notifier).login(identifier: 'asha', password: 'x'));
    for (var i = 0; i < 60 && find.byType(IntroductionScreen).evaluate().isEmpty; i++) {
      expect(find.byType(HomeScreen, skipOffstage: false), findsNothing);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await expectNoAppFor(tester);
    expect(find.bySemanticsLabel('Find your people.'), findsOneWidget, reason: 'resumes where it stopped');

    // Neither a link nor a notification opens the app over it.
    container.read(appRouterProvider).go('/messages');
    await expectNoAppFor(tester);
    expect(find.byType(IntroductionScreen), findsOneWidget);
  });

  testWidgets('sign-up finishes first, then the introduction', (tester) async {
    await pumpApp(tester, SessionState.signedIn(_user(_status())));
    container.read(signupInProgressProvider.notifier).enter();
    container.read(appRouterProvider).go('/signup');
    await tester.pumpAndSettle();
    expect(find.byType(SignupScreen), findsOneWidget);
    container.read(signupInProgressProvider.notifier).exit();
    await tester.pump();
    await expectNoAppFor(tester);
    expect(find.byType(IntroductionScreen), findsOneWidget);
  });

  testWidgets('a saved profile shows the slides at once; the server can still close them', (tester) async {
    await pumpApp(tester, SessionState.signedIn(_user(), fromCache: true));
    await tester.pump();
    expect(find.byType(IntroductionScreen), findsOneWidget, reason: 'nothing waits for the network');
    await expectNoAppFor(tester);
    // Finished on the website: the refresh after start-up says so.
    await container.read(sessionControllerProvider.notifier).profileUpdated(_user(_status(completed: 1)));
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a saved profile and no answer: the slides, not the app', (tester) async {
    await pumpApp(tester, SessionState.signedIn(_user(), fromCache: true));
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(IntroductionScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
  });

  testWidgets('a profile save that answers without the status does not skip it', (tester) async {
    await pumpApp(tester, SessionState.signedIn(_user(_status())));
    await container.read(sessionControllerProvider.notifier).profileUpdated(_user());
    await expectNoAppFor(tester);
    expect(find.byType(IntroductionScreen), findsOneWidget);
  });
}

class _Store implements SessionStore {
  @override
  Future<SessionTokens?> read() async => null;
  @override
  Future<void> save(SessionTokens tokens) async {}
  @override
  Future<void> clear() async {}
  @override
  Future<Map<String, Object?>?> readProfile() async => null;
  @override
  Future<void> saveProfile(Map<String, Object?> profile) async {}
  @override
  Future<void> clearProfile() async {}
}

class _Server implements HttpClientAdapter {
  final List<int> steps = [];
  bool failComplete = false;
  Map<String, Object?> profile = const {};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    Object? answer = const <String, Object?>{};
    var code = 200;
    if (options.path.endsWith('/introduction/progress')) {
      steps.add((options.data as Map)['step'] as int);
    } else if (options.path.endsWith('/introduction/complete')) {
      if (failComplete) {
        code = 503;
      } else {
        answer = _status(completed: 1);
      }
    } else if (options.path.endsWith('/auth/login')) {
      answer = {
        'user': profile,
        'accessToken': 'a.b.c',
        'refreshToken': 'r',
      };
    }
    return ResponseBody.fromString(
      jsonEncode(answer),
      code,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
