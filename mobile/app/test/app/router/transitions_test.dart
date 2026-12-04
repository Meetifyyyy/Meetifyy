import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/centre_transition.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/app/router/transitions/slide_transition.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

const _width = 400.0;

/// [ms] of motion in 14 ms frames, as a screen plays it. One long frame is a
/// stall, which page motions do not play (SteadySimulation).
Future<void> _play(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms ~/ 14; i++) {
    await tester.pump(const Duration(milliseconds: 14));
  }
}

void main() {
  group('geometry matches the native effects', () {
    test('slide corners settle over the last quarter', () {
      expect(SlideGeometry.cornerRadius(0), 20);
      expect(SlideGeometry.cornerRadius(0.75), 20);
      expect(SlideGeometry.cornerRadius(0.8), closeTo(16, 1e-9));
      expect(SlideGeometry.cornerRadius(1), 0);
    });

    test('slide shadow fades in over the first 30 %; dim follows the cover', () {
      expect(SlideGeometry.shadowAlpha(0.15, dark: false), closeTo(0.06, 1e-9));
      expect(SlideGeometry.shadowAlpha(0.9, dark: true), closeTo(0.32, 1e-9));
      expect(SlideGeometry.dimAlpha(0.5, dark: true), closeTo(0.16, 1e-9));
      expect(SlideGeometry.dimAlpha(1, dark: false), closeTo(0.14, 1e-9));
    });

    test('centre: decoupled linear fade/corners/scrim and full-screen vs shared-nav scales', () {
      expect(centreDissolve(0, 0.72), 1);
      expect(centreDissolve(0.72, 0.72), 0);
      expect(centreDissolve(0.36, 0.72), closeTo(0.5, 1e-9));

      // Full-screen scale bounds.
      expect(CentreGeometry.openingEnterScale(0), closeTo(0.95, 1e-9));
      expect(CentreGeometry.openingEnterScale(1), closeTo(1.0, 1e-9));
      expect(CentreGeometry.openingPictureScale(1), closeTo(1.05, 1e-9));
      expect(CentreGeometry.closingScale(1), closeTo(0.93, 1e-9));
      expect(CentreGeometry.closingUnderScale(0), closeTo(1.04, 1e-9));
      expect(CentreGeometry.closingUnderScale(1), closeTo(1.0, 1e-9));

      // Shared-nav scale bounds (tighter, 0 px corners).
      expect(CentreGeometry.openingEnterScale(0, sharedNav: true), closeTo(0.96, 1e-9));
      expect(CentreGeometry.openingPictureScale(1, sharedNav: true), closeTo(1.04, 1e-9));
      expect(CentreGeometry.closingScale(1, sharedNav: true), closeTo(0.95, 1e-9));
      expect(CentreGeometry.closingUnderScale(0, sharedNav: true), closeTo(1.03, 1e-9));

      // Linear open/close alpha.
      expect(CentreGeometry.openingEnterAlpha(0), 0);
      expect(CentreGeometry.openingEnterAlpha(0.25), closeTo(0.5, 1e-9));
      expect(CentreGeometry.openingEnterAlpha(0.50), 1);
      expect(CentreGeometry.closingAlpha(0), 1);
      expect(CentreGeometry.closingAlpha(Motion.centreFadeEnd), 0);

      // Linear close corners: smooth ease-out bloom in full-screen, 0 in shared-nav.
      expect(CentreGeometry.closingRadius(0), 0);
      expect(CentreGeometry.closingRadius(0.19), closeTo(15, 1e-9));
      expect(CentreGeometry.closingRadius(0.38), 20);
      expect(CentreGeometry.closingRadius(0.38, sharedNav: true), 0);

      // Linear depth scrims.
      expect(CentreGeometry.openingScrimAlpha(0, dark: false), 0);
      expect(CentreGeometry.openingScrimAlpha(0.55, dark: false), closeTo(0.08, 1e-9));
      expect(CentreGeometry.openingScrimAlpha(0.55, dark: true), closeTo(0.22, 1e-9));
      expect(CentreGeometry.closingUnderScrimAlpha(0, dark: true), closeTo(0.18, 1e-9));
      expect(CentreGeometry.closingUnderScrimAlpha(0.80, dark: true), 0);
    });
  });

  late GoRouter router;
  late ValueNotifier<Brightness> brightness;
  late ValueNotifier<double> keyboardInset;

  Future<void> pumpApp(WidgetTester tester) async {
    brightness = ValueNotifier(Brightness.light);
    keyboardInset = ValueNotifier(0);
    router = GoRouter(
      routes: [
        GoRoute(path: '/', pageBuilder: (context, state) => MeetifyyPage.of(state, const _Page('A'))),
        GoRoute(path: '/b', pageBuilder: (context, state) => MeetifyyPage.of(state, const _Page('B'))),
        GoRoute(path: '/c', pageBuilder: (context, state) => MeetifyyPage.of(state, const _Page('C'))),
      ],
    );
    addTearDown(() {
      router.dispose();
      brightness.dispose();
      keyboardInset.dispose();
    });
    usePhone(tester, devicePixelRatio: 3, width: _width, height: 800, top: 0, bottom: 0);
    await tester.pumpWidget(
      ValueListenableBuilder<Brightness>(
        valueListenable: brightness,
        builder: (context, mode, _) => ValueListenableBuilder<double>(
          valueListenable: keyboardInset,
          builder: (context, kb, _) => WidgetsApp.router(
            routerConfig: router,
            color: const Color(0xFF2563EB),
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(viewInsets: EdgeInsets.only(bottom: kb)),
                child: MeetifyyTheme(
                  data: MeetifyyThemeData.of(mode),
                  child: child!,
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  double pageLeftDx(WidgetTester tester, String label) =>
      tester.getTopLeft(find.ancestor(of: find.text(label), matching: find.byType(_Page)).first).dx;

  void push(PageEffect effect, [String path = '/b']) =>
      unawaited(router.push<void>(path, extra: PageOpen(effect: effect)));

  testWidgets('slide opens in 330 ms on its curve, snapshots SlideUnder, and settles cleanly', (tester) async {
    await pumpApp(tester);
    push(PageEffect.slide);
    await tester.pump();
    // Frame 0: no HeroController offstage slam — top page starts at right edge (width),
    // page beneath stays at dx = 0 and immediately captures its GPU snapshot.
    expect(pageLeftDx(tester, 'B'), closeTo(_width, 0.5));
    expect(pageLeftDx(tester, 'A'), closeTo(0, 0.5));
    final openUnder = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideUnder), matching: find.byType(SnapshotWidget)).first,
    );
    final openTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(openUnder.controller.allowSnapshotting, isTrue);
    expect(openTop.controller.allowSnapshotting, isFalse);
    expect(openUnder.mode, SnapshotMode.permissive);
    expect(openTop.mode, SnapshotMode.permissive);

    await tester.pump(const Duration(milliseconds: 165));
    final s = Motion.slideCurve.transform(0.5);
    expect(pageLeftDx(tester, 'B'), closeTo(_width * (1 - s), 0.5));
    expect(pageLeftDx(tester, 'A'), closeTo(-0.3 * _width * s, 0.5));
    await tester.pump(const Duration(milliseconds: 164));
    expect(find.byType(SlideTop), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump();
    // Fully open: at x = 0 and snapshot released.
    expect(pageLeftDx(tester, 'B'), closeTo(0, 0.5));
    expect(openTop.controller.allowSnapshotting, isFalse);
  });

  testWidgets('slide closes in 280 ms snapshotting SlideTop while SlideUnder stays warm', (tester) async {
    await pumpApp(tester);
    push(PageEffect.slide);
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump();
    final closeTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideTop), matching: find.byType(SnapshotWidget)).first,
    );
    final closeUnder = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideUnder), matching: find.byType(SnapshotWidget)).first,
    );
    // Frame 0 of close: SlideTop snapshots while SlideUnder stays live & warm.
    expect(closeTop.controller.allowSnapshotting, isTrue);
    expect(closeUnder.controller.allowSnapshotting, isFalse);

    await _play(tester, 140);
    expect(closeTop.controller.allowSnapshotting, isTrue);
    expect(closeUnder.controller.allowSnapshotting, isFalse);
    expect(pageLeftDx(tester, 'B'), closeTo(_width * Motion.slideCurve.transform(0.5), 0.5));
    await _play(tester, 154);
    await tester.pump();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('slide: mid-open reversal, stacked A → B → C pop, and keyboard-open close stay safe', (tester) async {
    await pumpApp(tester);
    push(PageEffect.slide);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    // Reversal mid-open stays live (does not flip to closing snapshot).
    router.pop();
    await tester.pump();
    final top = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(top.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);

    // Stacked A → B → C rapid double-Back.
    push(PageEffect.slide, '/b');
    await tester.pumpAndSettle();
    push(PageEffect.slide, '/c');
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    router.pop();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('C'), findsNothing);
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);

    // Keyboard open when closing: SlideTop stays live instead of freezing keyboard-lifted docks.
    push(PageEffect.slide, '/b');
    await tester.pumpAndSettle();
    keyboardInset.value = 300;
    await tester.pump();
    router.pop();
    await tester.pump();
    final kbCloseTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(SlideTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(kbCloseTop.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: snapshots on Frame 0 for open (CentreUnder) & close (CentreTop), settles cleanly',
      (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre);
    // Frame 0 of open: CentreUnder already enables snapshotting while CentreTop
    // paints 0 pixels at alpha == 0, preventing a Frame-1 double raster spike.
    await tester.pump();
    final frame0Under = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreUnder), matching: find.byType(SnapshotWidget)).first,
    );
    final frame0Top = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(frame0Under.controller.allowSnapshotting, isTrue);
    expect(frame0Top.controller.allowSnapshotting, isFalse);
    expect(frame0Under.mode, SnapshotMode.permissive);
    expect(frame0Top.mode, SnapshotMode.permissive);

    await tester.pump(const Duration(milliseconds: 140));
    expect(frame0Under.controller.allowSnapshotting, isTrue);
    expect(frame0Top.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();

    // Settled: snapshots released immediately.
    final settledTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(settledTop.controller.allowSnapshotting, isFalse);

    // Frame 0 of close: CentreTop enables snapshotting immediately while
    // CentreUnder stays un-snapshotted on Frame 0 (occluded), then snapshots
    // staggered on Frame 1 so close composites 2 GPU textures per frame.
    router.pop();
    await tester.pump();
    final closeTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    final closeUnder = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreUnder), matching: find.byType(SnapshotWidget)).first,
    );
    expect(closeTop.controller.allowSnapshotting, isTrue);
    expect(closeUnder.controller.allowSnapshotting, isFalse);
    await tester.pump(const Duration(milliseconds: 120));
    expect(closeTop.controller.allowSnapshotting, isTrue);
    expect(closeUnder.controller.allowSnapshotting, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: mid-open reversal retraces smoothly without flipping to closing snapshot', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    // Back pressed mid-open: motion stays latched to opening so it retraces cleanly.
    router.pop();
    await tester.pump();
    final top = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(top.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: stacked A → B → C rapid double-Back settles cleanly to A', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre, '/b');
    await tester.pumpAndSettle();
    push(PageEffect.centre, '/c');
    await tester.pumpAndSettle();

    // Pop C, then immediately pop B mid-close.
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pumpAndSettle();

    expect(find.text('C'), findsNothing);
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: rapid re-push during close and go() reset mid-transition never throw', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre, '/b');
    await tester.pumpAndSettle();

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // Re-push /c while /b is still popping.
    push(PageEffect.centre, '/c');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // Drop the whole stack mid-transition via go().
    router.go('/');
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: theme flip mid-transition and keyboard-open close behave safely', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre, '/b');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    // Flip theme mid-open: should clear snapshot without error.
    brightness.value = Brightness.dark;
    await tester.pump();
    await tester.pumpAndSettle();

    // Keyboard open when closing: CentreTop stays live instead of freezing keyboard-lifted docks.
    keyboardInset.value = 300;
    await tester.pump();
    router.pop();
    await tester.pump();
    final closeTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(closeTop.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: dynamic disableAnimations applies immediately on close', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre, '/b');
    await tester.pumpAndSettle();

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pump();

    router.pop();
    await tester.pump();
    await tester.pump();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('a plain go (deep link) opens with no motion', (tester) async {
    await pumpApp(tester);
    router.go('/b');
    await tester.pump();
    expect(find.byType(SlideTop), findsNothing);
    expect(find.text('B'), findsOneWidget);
  });
}

class _Page extends StatelessWidget {
  const _Page(this.label);

  final String label;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: const Color(0xFFFFFFFF), child: Center(child: Text(label, textDirection: TextDirection.ltr)));
}
