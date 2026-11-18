import 'dart:ui' show Tristate;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

void main() {
  late GoRouter router;
  late List<Object?> loginExtras;

  Future<void> pumpScreen(WidgetTester tester, {bool reduceMotion = false}) async {
    usePhone(tester, width: 1080 / 2.75, height: 2408 / 2.75, top: 0, bottom: 0);
    if (reduceMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    loginExtras = [];
    router = GoRouter(
      routes: [
        GoRoute(path: '/', pageBuilder: (context, state) => MeetifyyPage.of(state, const AppOpenScreen())),
        GoRoute(
          path: '/login',
          pageBuilder: (context, state) {
            loginExtras.add(state.extra);
            return MeetifyyPage.of(state, const Center(child: Text('LOGIN', textDirection: TextDirection.ltr)));
          },
        ),
        GoRoute(
          path: '/signup',
          pageBuilder: (context, state) =>
              MeetifyyPage.of(state, const Center(child: Text('SIGNUP', textDirection: TextDirection.ltr))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      WidgetsApp.router(
        routerConfig: router,
        color: const Color(0xFF2563EB),
        builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
      ),
    );
  }

  Finder text(String value) => find.textContaining(value, findRichText: true);

  testWidgets('shows the first slide, dots and both actions', (tester) async {
    await pumpScreen(tester, reduceMotion: true);
    await tester.pump();
    expect(text('Find your'), findsOneWidget);
    expect(find.text('Communities'), findsWidgets);
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Show slide 1 of 3')), findsOneWidget);
    // Reduced motion: no auto-advance timer is left running.
  });

  testWidgets('turns on its own every 4 s', (tester) async {
    await pumpScreen(tester);
    await tester.pump(const Duration(milliseconds: 800));
    final semantics = tester.ensureSemantics();
    expect(find.bySemanticsLabel(RegExp(r'^Show slide 1 of 3')), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(seconds: 2));
    final dots = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Show slide 2 of 3')));
    expect(dots.flagsCollection.isSelected, Tristate.isTrue);
    semantics.dispose();
    // Leave nothing pending: unmount the screen.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a swipe past 20 % turns the page; the dot follows', (tester) async {
    await pumpScreen(tester, reduceMotion: true);
    await tester.pump();
    final semantics = tester.ensureSemantics();
    await tester.dragFrom(const Offset(300, 400), const Offset(-120, 0));
    await tester.pump();
    final second = tester.getSemantics(find.bySemanticsLabel(RegExp(r'^Show slide 2 of 3')));
    expect(second.flagsCollection.isSelected, Tristate.isTrue);
    expect(text('Never miss'), findsWidgets);
    semantics.dispose();
  });

  testWidgets('Log in fades the content out, then opens Login with no motion', (tester) async {
    await pumpScreen(tester);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.tap(find.text('Log in'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('LOGIN'), findsNothing, reason: 'still fading out');
    await tester.pumpAndSettle();
    expect(find.text('LOGIN'), findsOneWidget);
    expect(PageOpen.effectOf(loginExtras.last), PageEffect.none);
    expect(PageOpen.dataOf(loginExtras.last), isA<OpenScreenOrigin>());

    // Back: the opening screen shows again and replays its entrance.
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('Create your account'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
