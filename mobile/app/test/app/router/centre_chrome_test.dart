import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy/app/router/transitions/centre_transition.dart';
import 'package:meetifyy/app/router/transitions/meetifyy_page.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/app/shell/nav_chrome.dart';
import 'package:meetifyy/features/messages/application/conversations_controller.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Centre transition chrome choreography (D-106 + paired NavChrome handshake):
/// - `Nav ↔ Nav` (both visible): content (and Home's InstantMatchFab launcher)
///   zooms while the two aligned `BottomNav`s stand still and cross-fade in place.
/// - `Nav ↔ No-Nav` and `No-Nav ↔ Nav`: no detached `BottomNav` floats over a
///   mismatched route; route-level `CentreTop`/`CentreUnder` own the full-screen
///   geometry directly (zero offscreen `OpacityLayer` on close).
/// [ms] of motion in 14 ms frames, as a screen plays it. One long frame is a
/// stall, which page motions do not play (SteadySimulation).
Future<void> _play(WidgetTester tester, int ms) async {
  for (var i = 0; i < ms ~/ 14; i++) {
    await tester.pump(const Duration(milliseconds: 14));
  }
}

void main() {
  const width = 400.0;
  const height = 800.0;
  final root = GlobalKey();
  late GoRouter router;

  Widget navPage(String name, Color body, {bool showNav = true, Widget? launcher}) => NavChrome(
        activeIndex: 0,
        showNav: showNav,
        launcher: launcher,
        onTab: (_) {},
        child: ColoredBox(
          color: body,
          child: Center(child: Text('$name body')),
        ),
      );

  Future<void> pumpApp(WidgetTester tester, {Widget? homeLauncher}) async {
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            navPage('A', const Color(0xFFE53935), showNav: true, launcher: homeLauncher),
          ),
        ),
        GoRoute(
          path: '/b',
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            navPage('B', const Color(0xFF1E88E5), showNav: true),
          ),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => MeetifyyPage.of(
            state,
            navPage('Detail', const Color(0xFF43A047), showNav: false),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    usePhone(tester, devicePixelRatio: 1, width: width, height: height, top: 0, bottom: 0);
    await tester.pumpWidget(
      ProviderScope(
        // The nav's unread badge, without the messaging stack behind it.
        overrides: [unreadMessagesCountProvider.overrideWithValue(0)],
        child: RepaintBoundary(
          key: root,
          child: WidgetsApp.router(
            routerConfig: router,
            color: const Color(0xFF2563EB),
            builder: (context, child) => MeetifyyTheme(data: MeetifyyThemeData.light, child: child!),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The screen's pixels in the nav's strip (the bottom [BottomNav.heightFor]).
  Future<Uint8List> navStrip(WidgetTester tester) async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(root));
    final image = (await tester.runAsync(boundary.toImage))!;
    final bytes = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    final strip = BottomNav.heightFor(0).ceil();
    final from = (image.height - strip) * image.width * 4;
    final out = Uint8List.fromList(bytes.buffer.asUint8List(from, strip * image.width * 4));
    image.dispose();
    return out;
  }

  /// Fraction of strip pixels that differ from [a] by more than a rounding step.
  double differing(Uint8List a, Uint8List b) {
    var n = 0;
    for (var i = 0; i < a.length; i += 4) {
      final d = (a[i] - b[i]).abs() + (a[i + 1] - b[i + 1]).abs() + (a[i + 2] - b[i + 2]).abs();
      if (d > 6) n += 1;
    }
    return n / (a.length / 4);
  }

  testWidgets('Nav → Nav: the nav stands still while content zooms on open and close', (tester) async {
    await pumpApp(tester);
    final rest = await navStrip(tester);

    unawaited(router.openPage<void>('/b', effect: PageEffect.centre));
    await tester.pump();
    for (final ms in [40, 80, 120, 200]) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(differing(rest, await navStrip(tester)), lessThan(0.002), reason: 'opening, ${ms}ms');
    }
    await tester.pumpAndSettle();
    expect(differing(rest, await navStrip(tester)), lessThan(0.002));

    router.pop();
    await tester.pump();
    for (final ms in [40, 80, 120]) {
      await tester.pump(const Duration(milliseconds: 40));
      expect(differing(rest, await navStrip(tester)), lessThan(0.002), reason: 'closing, ${ms}ms');
    }
    await tester.pumpAndSettle();
  });

  testWidgets('Nav → Nav: content and Home launcher sit inside CentreContent while BottomNav stays outside',
      (tester) async {
    await pumpApp(
      tester,
      homeLauncher: const SizedBox(key: Key('fab'), width: 56, height: 56),
    );
    unawaited(router.openPage<void>('/b', effect: PageEffect.centre));
    await tester.pump();
    await _play(tester, 56);

    // Content AND Home's launcher move inside CentreContent; only BottomNav stays outside.
    expect(find.ancestor(of: find.text('A body'), matching: find.byType(CentreContent)), findsOneWidget);
    expect(find.ancestor(of: find.byKey(const Key('fab')), matching: find.byType(CentreContent)), findsOneWidget);
    expect(find.ancestor(of: find.byType(BottomNav), matching: find.byType(CentreContent)), findsNothing);

    // Mid-open the strip above the nav mixes both bodies (zoom + linear fade).
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(root));
    final image = (await tester.runAsync(boundary.toImage))!;
    final bytes = (await tester.runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    final i = ((height ~/ 2) * image.width + 20) * 4;
    final r = bytes.getUint8(i);
    final b = bytes.getUint8(i + 2);
    expect(r, inExclusiveRange(0x1E + 8, 0xE5 - 8), reason: 'neither pure A red nor pure B blue');
    expect(b, inExclusiveRange(0x35 + 8, 0xE5 - 8));
    image.dispose();
    await tester.pumpAndSettle();
  });

  testWidgets('Nav → No-Nav: detail page omits CentreContent and snapshots directly at route level on close',
      (tester) async {
    await pumpApp(tester);

    unawaited(router.openPage<void>('/detail', effect: PageEffect.centre));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));

    // Detail (showNav: false) has no CentreContent, so sharedNav == false and
    // Home's route-level CentreUnder snapshots the whole page (BottomNav included).
    expect(find.ancestor(of: find.text('Detail body'), matching: find.byType(CentreContent)), findsNothing);
    final routeUnder = tester.widget<CentreUnder>(
      find.byWidgetPredicate((w) => w is CentreUnder && !w.hostWhenShared).first,
    );
    expect(routeUnder.pair?.sharedNav, isFalse);
    final underSnap = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byWidget(routeUnder), matching: find.byType(SnapshotWidget)).first,
    );
    expect(underSnap.controller.allowSnapshotting, isTrue);

    await tester.pumpAndSettle();

    // Closing Detail snapshots directly on route-level CentreTop (zero OpacityLayer).
    router.pop();
    await tester.pump();
    final routeTop = tester.widget<CentreTop>(
      find.byWidgetPredicate((w) => w is CentreTop && !w.hostWhenShared).last,
    );
    final topSnap = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byWidget(routeTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(topSnap.controller.allowSnapshotting, isTrue);
    await tester.pumpAndSettle();
  });

  testWidgets('No-Nav → Nav: pushing a nav page over a detail page keeps BottomNav attached to the zooming card',
      (tester) async {
    await pumpApp(tester);
    unawaited(router.openPage<void>('/detail', effect: PageEffect.centre));
    await tester.pumpAndSettle();

    // Open /b (showNav: true) over /detail (showNav: false).
    unawaited(router.openPage<void>('/b', effect: PageEffect.centre));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));

    // sharedNav must be false because the route beneath has no BottomNav.
    final routeTop = tester.widget<CentreTop>(
      find.byWidgetPredicate((w) => w is CentreTop && !w.hostWhenShared).last,
    );
    expect(routeTop.pair?.sharedNav, isFalse);

    await tester.pumpAndSettle();

    // Closing /b snapshots the whole route (including its BottomNav) directly at route level.
    router.pop();
    await tester.pump();
    final closeTop = tester.widget<CentreTop>(
      find.byWidgetPredicate((w) => w is CentreTop && !w.hostWhenShared).last,
    );
    final closeSnap = tester.widget<SnapshotWidget>(
      find.descendant(of: find.byWidget(closeTop), matching: find.byType(SnapshotWidget)).first,
    );
    expect(closeSnap.controller.allowSnapshotting, isTrue);
    await tester.pumpAndSettle();
  });
}
