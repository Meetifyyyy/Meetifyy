import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/network/api_provider.dart';
import 'package:meetifyy/core/session/redirect_intent.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/core/session/session_store.dart';
import 'package:meetifyy/core/session/signup_in_progress.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/campus/campus.dart';
import 'package:meetifyy/features/crew/crew.dart';
import 'package:meetifyy/features/feed/feed.dart';
import 'package:meetifyy/features/messages/messages.dart';
import 'package:meetifyy/features/profile/profile.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

void main() {
  late ProviderContainer container;

  Future<GoRouter> pumpApp(WidgetTester tester, SessionStatus status) async {
    // Reduced motion: the opening screen then neither auto-advances nor
    // animates in, so nothing is left running when a test ends.
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    container = ProviderContainer(overrides: [sessionStatusProvider.overrideWithValue(status)]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));
    await tester.pumpAndSettle();
    return container.read(appRouterProvider);
  }

  testWidgets('signed out: starts on the opening screen; app pages bounce there', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedOut);
    expect(find.byType(AppOpenScreen), findsOneWidget);
    router.go('/messages/abc');
    await tester.pumpAndSettle();
    expect(find.byType(AppOpenScreen), findsOneWidget);
    expect(container.read(redirectIntentProvider).pending, '/messages/abc');
    expect(find.byType(BottomNav), findsNothing);
  });

  testWidgets('signed in: tabs live in the shell; pages above carry their own nav', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(BottomNav), findsOneWidget);

    // A page under a tab's path, beside that tab's branch route.
    router.go('/campus/directory');
    await tester.pumpAndSettle();
    expect(find.byType(DirectoryScreen), findsOneWidget);
    final nav = tester.widget<BottomNav>(find.byType(BottomNav).last);
    expect(nav.activeIndex, 1);

    // Campus event detail hides the BottomNav.
    router.go('/campus/events/ev-1');
    await tester.pumpAndSettle();
    expect(find.byType(BottomNav), findsNothing);

    // Someone else's profile lights Profile, as on the web.
    router.go('/profile/someone');
    await tester.pumpAndSettle();
    expect(find.byType(ProfileScreen), findsOneWidget);
    expect(tester.widget<BottomNav>(find.byType(BottomNav).last).activeIndex, 4);

    // Messages tab renders ConversationsScreen with BottomNav activeIndex 2.
    router.go('/messages');
    await tester.pumpAndSettle();
    expect(find.byType(ConversationsScreen), findsOneWidget);
    expect(find.byType(BottomNav), findsOneWidget);
    expect(tester.widget<BottomNav>(find.byType(BottomNav).last).activeIndex, 2);

    // A conversation hides the nav.
    router.go('/messages/a/b');
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(BottomNav), findsNothing);
  });

  testWidgets('Home: the menu opens the drawer and back closes it before leaving', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Open sidebar'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Close menu'), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue, reason: 'back is taken by the drawer');
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Close menu'), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);

    // Drawer closed, on Home: back is no longer taken (it leaves the app).
    expect(await tester.binding.handlePopRoute(), isFalse);
  });

  testWidgets('a page opening over the tabs rebuilds no screen beneath it', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    for (final tab in Routes.tabRoots) {
      router.go(tab);
      await tester.pumpAndSettle();
    }
    const tabs = {HomeScreen, CampusScreen, ConversationsScreen, CrewScreen, ProfileScreen};
    final rebuilt = <Type>[];
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (builtOnce && tabs.contains(element.widget.runtimeType)) rebuilt.add(element.widget.runtimeType);
    };
    try {
      unawaited(router.openPage<void>('/settings', effect: PageEffect.slide));
      await tester.pumpAndSettle();
      expect(rebuilt, isEmpty, reason: 'opening');
      router.pop();
      await tester.pumpAndSettle();
      expect(rebuilt, isEmpty, reason: 'closing');
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
  });

  testWidgets('back from a deep-linked page with nothing beneath goes to its fallback', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/campus/directory');
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue, reason: 'not leaving the app');
    await tester.pumpAndSettle();
    expect(router.routerDelegate.currentConfiguration.uri.path, '/campus');

    router.go('/post/42');
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);

    // Opened from Home, back simply pops.
    unawaited(router.push('/saved'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  test('fallbacks follow each page\'s goBack()', () {
    expect(Routes.backFallbackFor('/campus/events/3'), Routes.campus);
    expect(Routes.backFallbackFor('/crew/activity/9'), Routes.crew);
    expect(Routes.hidesBottomNav('/crew/search'), isTrue);
    expect(Routes.hidesBottomNav('/crew/create'), isTrue);
    expect(Routes.hidesBottomNav('/crew/act-1'), isTrue);
    expect(Routes.hidesBottomNav('/crew'), isFalse);
    expect(Routes.backFallbackFor('/communities/c1'), Routes.communities);
    expect(Routes.backFallbackFor('/messages/a/b'), Routes.messages);
    expect(Routes.backFallbackFor('/settings/devices'), Routes.settings);
    expect(Routes.backFallbackFor('/settings'), Routes.home);
    expect(Routes.hidesBottomNav('/settings'), isTrue);
    expect(Routes.hidesBottomNav('/settings/devices'), isTrue);
    expect(Routes.backFallbackFor('/post/1'), Routes.home);
    expect(Routes.backFallbackFor('/login'), Routes.opening);
  });

  testWidgets('tab taps switch tabs; back from a tab root goes Home', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Crew'));
    await tester.pumpAndSettle();
    expect(find.byType(CrewScreen), findsOneWidget);
    expect(router.state.uri.path, '/crew');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
  });

  testWidgets('pushed pages pop back to the tab they came from', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    // Completes when the page pops, which this test does itself.
    unawaited(router.push<void>('/post/7'));
    await tester.pumpAndSettle();
    expect(find.text('Post'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
  });

  testWidgets('signed in, unknown paths: the not-found page over everything; its button goes to the feed', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/nowhere');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);
    expect(find.text('Page not found'), findsOneWidget);
    expect(find.byType(BottomNav), findsNothing);
    await tester.tap(find.text('Back to Home Feed'));
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/home');
  });

  testWidgets('signed in: Back from a not-found page pushed over the feed returns to it', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    unawaited(router.push<void>('/nowhere'));
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('signed out, unknown paths: light, and home is the opening screen', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final router = await pumpApp(tester, SessionStatus.signedOut);
    router.go('/nowhere');
    await tester.pumpAndSettle();
    expect(find.byType(NotFoundState), findsOneWidget);
    expect(tester.widget<Text>(find.text('Page not found')).style!.color, MeetifyyColors.light.textMain);
    expect(container.read(redirectIntentProvider).pending, isNull, reason: 'not a page to sign in for');
    await tester.tap(find.text('Back to home'));
    await tester.pumpAndSettle();
    expect(find.byType(AppOpenScreen), findsOneWidget);
  });

  testWidgets('signed in with signupInProgress: stays on /signup until exited', (tester) async {
    usePhone(tester, top: 30, bottom: 48);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final store = _NoopSessionStore();
    final c = ProviderContainer(
      overrides: [
        sessionStatusProvider.overrideWithValue(SessionStatus.signedIn),
        appConfigProvider.overrideWithValue(
          AppConfig.parse(const {
            'MEETIFYY_ENV': 'development',
            'MEETIFYY_API_URL': 'https://api.example.test',
            'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
            'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
            'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
          }),
        ),
        sessionStoreProvider.overrideWithValue(store),
        apiProvider.overrideWith(
          (ref) => MeetifyyApi(
            ApiClient(
              config: ApiConfig(baseUrl: Uri.parse('https://api.example.test'), userAgent: 'Meetifyy/test (Android)'),
              credentials: store,
              onSessionExpired: () {},
              adapter: _Empty200Adapter(),
            ),
          ),
        ),
      ],
    );
    addTearDown(c.dispose);

    c.read(signupInProgressProvider.notifier).enter();
    final router = c.read(appRouterProvider);
    await tester.pumpWidget(UncontrolledProviderScope(container: c, child: const MeetifyyApp()));
    await tester.pumpAndSettle();

    router.go('/signup');
    await tester.pumpAndSettle();
    expect(find.byType(SignupScreen), findsOneWidget);
    expect(router.state.uri.path, '/signup');

    c.read(signupInProgressProvider.notifier).exit();
    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(router.state.uri.path, '/home');
  });
}

class _NoopSessionStore implements SessionStore {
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

class _Empty200Adapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async =>
      ResponseBody.fromString(
        jsonEncode({}),
        200,
        headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
      );

  @override
  void close({bool force = false}) {}
}
