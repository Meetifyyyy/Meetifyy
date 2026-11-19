import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/core/session/redirect_intent.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy/features/feed/feed.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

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
    expect(find.text('Directory'), findsOneWidget);
    final nav = tester.widget<BottomNav>(find.byType(BottomNav).last);
    expect(nav.activeIndex, 1);

    // Someone else's profile lights Profile, as on the web.
    router.go('/profile/someone');
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsWidgets);
    expect(tester.widget<BottomNav>(find.byType(BottomNav).last).activeIndex, 4);

    // A conversation hides the nav.
    router.go('/messages/a/b');
    await tester.pumpAndSettle();
    expect(find.text('Chat'), findsOneWidget);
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
    expect(Routes.backFallbackFor('/communities/c1'), Routes.communities);
    expect(Routes.backFallbackFor('/messages/a/b'), Routes.messages);
    expect(Routes.backFallbackFor('/settings/devices'), Routes.settings);
    expect(Routes.backFallbackFor('/settings'), Routes.home);
    expect(Routes.backFallbackFor('/post/1'), Routes.home);
    expect(Routes.backFallbackFor('/login'), Routes.opening);
  });

  testWidgets('tab taps switch tabs; back from a tab root goes Home', (tester) async {
    final router = await pumpApp(tester, SessionStatus.signedIn);
    router.go('/home');
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Crew'));
    await tester.pumpAndSettle();
    expect(find.text('Find your crew'), findsOneWidget);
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
}
