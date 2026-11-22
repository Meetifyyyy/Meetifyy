import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/centre_transition.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/app/router/transitions/slide_transition.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

const _width = 400.0;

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

    test('centre: smoothstep dissolve to 0.80, 0.94→1 open, 1→1.06 under, 1→0.92 close', () {
      expect(centreDissolve(0, 0.80), 1);
      expect(centreDissolve(0.80, 0.80), 0);
      expect(centreDissolve(0.40, 0.80), closeTo(0.5, 1e-9));
      expect(CentreGeometry.openingEnterScale(0), closeTo(0.94, 1e-9));
      expect(CentreGeometry.openingEnterScale(1), closeTo(1.0, 1e-9));
      expect(CentreGeometry.openingEnterAlpha(0), 0);
      expect(CentreGeometry.openingEnterAlpha(0.65), 1);
      expect(CentreGeometry.openingPictureScale(1), closeTo(1.06, 1e-9));
      expect(CentreGeometry.closingScale(1), closeTo(0.92, 1e-9));
      expect(CentreGeometry.closingUnderScale(0), closeTo(1.04, 1e-9));
      expect(CentreGeometry.closingUnderScale(1), closeTo(1.0, 1e-9));
      expect(CentreGeometry.closingRadius(0.1), closeTo(8, 1e-9));
      expect(CentreGeometry.closingRadius(0.5), 20);
    });
  });

  late GoRouter router;

  Future<void> pumpApp(WidgetTester tester) async {
    router = GoRouter(
      routes: [
        GoRoute(path: '/', pageBuilder: (context, state) => MeetifyyPage.of(state, const _Page('A'))),
        GoRoute(path: '/b', pageBuilder: (context, state) => MeetifyyPage.of(state, const _Page('B'))),
      ],
    );
    addTearDown(router.dispose);
    usePhone(tester, devicePixelRatio: 3, width: _width, height: 800, top: 0, bottom: 0);
    await tester.pumpWidget(
      WidgetsApp.router(
        routerConfig: router,
        color: const Color(0xFF2563EB),
        builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
      ),
    );
    await tester.pumpAndSettle();
  }

  double dxOf(WidgetTester tester, Type effect) {
    final transform = tester.widget<Transform>(find.descendant(of: find.byType(effect), matching: find.byType(Transform)).first);
    return transform.transform.getTranslation().x;
  }

  void push(PageEffect effect) => unawaited(router.push<void>('/b', extra: PageOpen(effect: effect)));

  testWidgets('slide opens in 380 ms on its curve, drifting the page beneath', (tester) async {
    await pumpApp(tester);
    push(PageEffect.slide);
    await tester.pump();
    // Frame 0: no HeroController offstage slam — top page starts at right edge (width),
    // and the page beneath stays at dx = 0 with zero dim flicker.
    expect(dxOf(tester, SlideTop), closeTo(_width, 0.5));
    expect(dxOf(tester, SlideUnder), closeTo(0, 0.5));
    await tester.pump(const Duration(milliseconds: 190));
    final s = Motion.slideCurve.transform(0.5);
    expect(dxOf(tester, SlideTop), closeTo(_width * (1 - s), 0.5));
    expect(dxOf(tester, SlideUnder), closeTo(-0.3 * _width * s, 0.5));
    await tester.pump(const Duration(milliseconds: 189));
    expect(find.byType(SlideTop), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 2));
    await tester.pump();
    // Fully open: the page is drawn as is, with no transform or clip left.
    expect(find.descendant(of: find.byType(SlideTop), matching: find.byType(Transform)), findsNothing);
  });

  testWidgets('slide closes in 340 ms, the same motion reversed', (tester) async {
    await pumpApp(tester);
    push(PageEffect.slide);
    await tester.pumpAndSettle();
    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 170));
    // Closing runs s = 1 − curve(t): the edge is at width × curve(t).
    expect(dxOf(tester, SlideTop), closeTo(_width * Motion.slideCurve.transform(0.5), 0.5));
    await tester.pump(const Duration(milliseconds: 171));
    await tester.pump();
    expect(find.text('B'), findsNothing);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('centre: snapshots outgoing route on open & closing route on close, settles cleanly', (tester) async {
    await pumpApp(tester);
    push(PageEffect.centre);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 130));
    // During open: CentreUnder snapshots the outgoing page; CentreTop stays live.
    final openUnder = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreUnder), matching: find.byType(SnapshotWidget)).first,
    );
    final openTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(openUnder.controller.allowSnapshotting, isTrue);
    expect(openTop.controller.allowSnapshotting, isFalse);
    expect(openUnder.mode, SnapshotMode.permissive);
    expect(openTop.mode, SnapshotMode.permissive);
    await tester.pumpAndSettle();

    // Settled: snapshots released immediately.
    final settledTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(settledTop.controller.allowSnapshotting, isFalse);

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    // During close: CentreTop snapshots the closing page; CentreUnder stays live.
    final closeTop = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreTop), matching: find.byType(SnapshotWidget)).first,
    );
    final closeUnder = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byType(CentreUnder), matching: find.byType(SnapshotWidget)).first,
    );
    expect(closeTop.controller.allowSnapshotting, isTrue);
    expect(closeUnder.controller.allowSnapshotting, isFalse);
    await tester.pumpAndSettle();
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
