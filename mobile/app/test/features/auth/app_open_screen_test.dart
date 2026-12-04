import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/features/auth/auth.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

void main() {
  late GoRouter router;
  late List<Object?> loginExtras;
  late List<Object?> signupExtras;

  Future<void> pumpScreen(
    WidgetTester tester, {
    bool reduceMotion = false,
    Brightness brightness = Brightness.light,
    double height = 2408 / 2.75,
  }) async {
    usePhone(tester, width: 1080 / 2.75, height: height, top: 0, bottom: 0);
    if (reduceMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    }
    loginExtras = [];
    signupExtras = [];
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
          pageBuilder: (context, state) {
            signupExtras.add(state.extra);
            return MeetifyyPage.of(state, const Center(child: Text('SIGNUP', textDirection: TextDirection.ltr)));
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: WidgetsApp.router(
          routerConfig: router,
          color: const Color(0xFF121814),
          builder: (context, child) => MeetifyyTheme(
            data: MeetifyyThemeData.of(brightness),
            child: child!,
          ),
        ),
      ),
    );
  }

  testWidgets('a cold start that builds before the window has a size opens normally', (tester) async {
    await pumpScreen(tester, reduceMotion: true, height: 0);
    expect(tester.takeException(), isNull);
    expect(find.byType(MeetifyyMascot), findsNothing);

    usePhone(tester, width: 1080 / 2.75, height: 2408 / 2.75, top: 0, bottom: 0);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(MeetifyyMascot), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the mascot is built once: the end of the entrance does not restart its movement', (tester) async {
    await pumpScreen(tester, reduceMotion: false);
    final mascot = tester.state(find.byType(MeetifyyMascot));
    for (var i = 0; i < 120; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.state(find.byType(MeetifyyMascot)), same(mascot), reason: 'rebuilt at frame $i');
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving the opening screen for good drops its pictures from memory', (tester) async {
    final cache = PaintingBinding.instance.imageCache..clear();
    await tester.runAsync(() async {
      await pumpScreen(tester, reduceMotion: true);
      await Future<void>.delayed(const Duration(seconds: 2));
    });
    await tester.pump();
    expect(cache.currentSizeBytes, greaterThan(5 << 20));

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(cache.currentSizeBytes, lessThan(1 << 20));
  });

  testWidgets('a window that settles on its height late does not load the pictures again', (tester) async {
    final cache = PaintingBinding.instance.imageCache..clear();
    int loaded() => cache.currentSize + cache.pendingImageCount;
    await pumpScreen(tester, reduceMotion: true);
    final once = loaded();
    expect(once, greaterThan(0));

    usePhone(tester, width: 1080 / 2.75, height: 2270 / 2.75, top: 0, bottom: 0);
    await tester.pump();
    expect(loaded(), once);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('renders grounded 3D mascot, initial speech bubble, and standalone Get started button',
      (tester) async {
    for (final brightness in Brightness.values) {
      await pumpScreen(tester, reduceMotion: true, brightness: brightness);
      await tester.pump();
      final mascot = tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot));
      expect(mascot.grounded, isTrue);
      expect(find.byType(Wordmark), findsNothing);
      expect(find.text("Let's find your people"), findsOneWidget);
      expect(find.text('Get started'), findsOneWidget);
    }
  });

  testWidgets('speech bubble auto-advances and tap-advances through all 3 lines and repeats final line',
      (tester) async {
    Future<void> advanceMs(int ms) async {
      for (var elapsed = 0; elapsed < ms; elapsed += 50) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    await pumpScreen(tester);
    await tester.pump();
    // First bubble waits calmly after load (~1.85s) so it never pops instantaneously as the splash exits!
    await advanceMs(1200);
    expect(find.text("Let's find your people"), findsNothing);

    // After natural settle beat (~1.85s delay + 0.38s bump-in) -> "Let's find your people" with warm expression!
    await advanceMs(1150);
    expect(find.text("Let's find your people"), findsOneWidget);
    final choreo = tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot)).choreography!;
    expect(choreo.value.expression, MascotExpression.warm);

    // Auto-advance after 3.6s hold + 0.25s bump-out + 0.14s gap + 0.38s bump-in = 4.37s
    await advanceMs(4500);
    expect(find.text('So... shall we?'), findsOneWidget);
    expect(choreo.value.expression, MascotExpression.inviting);

    // Tap screen to advance early -> "Just me and you for now, huh?" (0.25s + 0.14s + 0.38s)
    await tester.tapAt(const Offset(180, 200));
    await advanceMs(850);
    expect(find.text('Just me and you for now, huh?'), findsOneWidget);
    expect(choreo.value.expression, MascotExpression.playful);

    // Wait for line 2 to hold (4.2s) and smoothly bump out (0.25s), then tap
    // screen again and verify it bumps back in saying the exact same final line!
    await advanceMs(4650);
    expect(find.text('Just me and you for now, huh?'), findsNothing);

    await tester.tapAt(const Offset(180, 200));
    await advanceMs(500);
    expect(find.text('Just me and you for now, huh?'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('plays the story loop and answers taps on the garden', (tester) async {
    await pumpScreen(tester);
    // Beat 1 -> Beat 2 -> Beat 3
    await tester.pump(const Duration(milliseconds: 2200));
    await tester.pump(const Duration(milliseconds: 4000));
    await tester.pump(const Duration(milliseconds: 4000));

    // Tap sky to summon butterfly, tap the lamp and the cup, look around, tap mascot
    await tester.tapAt(const Offset(120, 180));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.bySemanticsLabel('Path lamp'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.bySemanticsLabel('Cup of chai'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.dragFrom(const Offset(80, 560), const Offset(220, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byType(MeetifyyMascot));
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.byType(MeetifyyMascot), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('handles rapid repeated taps on one side, props, and mascot smoothly without snapping', (tester) async {
    await pumpScreen(tester);
    await tester.pump(const Duration(milliseconds: 950));

    final mascot = tester.widget<MeetifyyMascot>(find.byType(MeetifyyMascot));
    final choreo = mascot.choreography!;

    // Rapidly click the cup on the right 12 times at 40ms intervals and verify
    // continuous bounded choreography (zero violent resets to 0 mid-stream!).
    var prevRightArm = choreo.value.rightArmDeg;
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.bySemanticsLabel('Cup of chai'));
      await tester.pump(const Duration(milliseconds: 40));
      final curRightArm = choreo.value.rightArmDeg;
      expect((curRightArm - prevRightArm).abs(), lessThan(12.0));
      prevRightArm = curRightArm;
    }

    // Rapidly click the left side (lamp + sky) and mascot 10 times at 35ms intervals
    var prevLeftArm = choreo.value.leftArmDeg;
    for (var i = 0; i < 10; i++) {
      await tester.tap(find.bySemanticsLabel('Path lamp'));
      await tester.pump(const Duration(milliseconds: 20));
      await tester.tapAt(const Offset(45, 240));
      await tester.pump(const Duration(milliseconds: 20));
      final curLeftArm = choreo.value.leftArmDeg;
      expect((curLeftArm - prevLeftArm).abs(), lessThan(12.0));
      prevLeftArm = curLeftArm;
    }

    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byType(MeetifyyMascot));
      await tester.pump(const Duration(milliseconds: 45));
    }

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('adapts cleanly on compact phone heights without overflow', (tester) async {
    await pumpScreen(tester, reduceMotion: true, height: 580);
    await tester.pump();
    expect(find.byType(MeetifyyMascot), findsOneWidget);
    expect(find.text("Let's find your people"), findsOneWidget);
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('Get started slides cleanly into LoginScreen and pops back', (tester) async {
    await pumpScreen(tester);
    await tester.pump(const Duration(milliseconds: 950));

    await tester.tap(find.text('Get started'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('LOGIN'), findsOneWidget);
    expect(PageOpen.effectOf(loginExtras.last), PageEffect.slide);
    expect(PageOpen.dataOf(loginExtras.last), isA<OpenScreenOrigin>());

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Get started'), findsOneWidget);

    expect(signupExtras, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
