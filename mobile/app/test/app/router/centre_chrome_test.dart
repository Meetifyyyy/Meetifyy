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
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

/// The centre transition between two pages that both show the bottom nav
/// (owner, 2026-11-26): the content zooms, the nav stands still. It used to
/// scale with each page, so two navs about 25 px apart slid through each
/// other at the bottom of the screen.
void main() {
  const width = 400.0;
  const height = 800.0;
  final root = GlobalKey();
  late GoRouter router;

  Widget page(String name, Color body) => NavChrome(
        activeIndex: 0,
        onTab: (_) {},
        child: ColoredBox(
          color: body,
          child: Center(child: Text('$name body')),
        ),
      );

  Future<void> pumpApp(WidgetTester tester) async {
    router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (context, state) => MeetifyyPage.of(state, page('A', const Color(0xFFE53935))),
        ),
        GoRoute(
          path: '/b',
          pageBuilder: (context, state) => MeetifyyPage.of(state, page('B', const Color(0xFF1E88E5))),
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

  testWidgets('the nav stands still while the page opens and closes with the centre effect', (tester) async {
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

  testWidgets('the content still zooms: the page beneath grows, the new one fades in', (tester) async {
    await pumpApp(tester);
    unawaited(router.openPage<void>('/b', effect: PageEffect.centre));
    await tester.pump();
    // Early: the curve is fast, so the new page is nearly opaque by ~80 ms.
    await tester.pump(const Duration(milliseconds: 24));

    // Each page's content is what moves, inside its CentreContent; the nav
    // is outside it.
    expect(find.ancestor(of: find.text('A body'), matching: find.byType(CentreContent)), findsOneWidget);
    expect(find.ancestor(of: find.byType(BottomNav), matching: find.byType(CentreContent)), findsNothing);

    // Mid-open the strip above the nav mixes both bodies (a zoom and a fade
    // are running), unlike either page at rest.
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
}
