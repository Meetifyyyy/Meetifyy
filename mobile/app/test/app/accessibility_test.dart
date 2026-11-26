import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/meetifyy_app.dart';
import 'package:meetifyy/app/router/app_router.dart';
import 'package:meetifyy/app/router/routes.dart';
import 'package:meetifyy/core/config/app_config.dart';
import 'package:meetifyy/core/session/session_controller.dart';
import 'package:meetifyy/core/session/session_status.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The accessibility pass (P12): every signed-in screen as TalkBack meets
/// it. Every tappable thing must have a label TalkBack can read
/// (labeledTapTargetGuideline); a whole-page tap catcher (tap outside to close
/// the keyboard) is excluded from semantics, not labelled.
///
/// Every tappable thing is also at least 48×48 dp to the finger
/// (androidTapTargetGuideline). Controls keep the website's drawn sizes
/// (38 px header buttons); [TouchTarget] widens what answers a touch, so the
/// test also proves that margin is live: a real hit test at each edge of it
/// must reach the same control, not just a bigger rectangle reported to
/// TalkBack.
///
/// The app runs with no server here, so screens show their loading, empty
/// or error states; their chrome (headers, tabs, nav, actions) is what is
/// checked. Content rows are checked in each feature's own tests.
void main() {
  const screens = [
    Routes.home,
    Routes.campus,
    Routes.messages,
    Routes.crew,
    Routes.profile,
    Routes.search,
    Routes.saved,
    Routes.communities,
    Routes.communitySearch,
    Routes.notifications,
    Routes.campusDirectory,
    Routes.campusCommunities,
    Routes.campusEvents,
    Routes.confessions,
    Routes.crewCreate,
    Routes.settings,
  ];

  // Signed out: the sign-in screens are labelled for TalkBack too (their
  // tap-outside-to-close-the-keyboard catchers are hidden from it). Their
  // sizes are checked once the redesign lands.
  for (final path in [Routes.login, Routes.signup, Routes.forgotPassword]) {
    testWidgets('$path (signed out): every tappable thing is labelled for TalkBack', (tester) async {
      usePhone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final semantics = tester.ensureSemantics();
      final container = ProviderContainer(
        overrides: [
          sessionStatusProvider.overrideWithValue(SessionStatus.signedOut),
          appConfigProvider.overrideWithValue(_config),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(path);
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      semantics.dispose();
    });
  }

  for (final path in screens) {
    testWidgets('$path: labelled, finger-sized tap targets', (tester) async {
      usePhone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final semantics = tester.ensureSemantics();
      final container = ProviderContainer(
        overrides: [
          sessionStatusProvider.overrideWithValue(SessionStatus.signedIn),
          appConfigProvider.overrideWithValue(_config),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));
      await tester.pumpAndSettle();
      container.read(appRouterProvider).go(path);
      await tester.pumpAndSettle();

      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      expect(_deadMargins(tester), isEmpty, reason: 'touch margins that a hit does not reach');
      expect(await _smallTargets(tester), isEmpty, reason: 'tap targets under 48×48 dp');
      semantics.dispose();
    });
  }
}

/// Android's tap-target rule (androidTapTargetGuideline's: every visible
/// node with a tap or long-press action is at least 48×48 dp on screen),
/// with one allowance: a node drawn smaller, or clipped by a card's edge,
/// passes when a live [TouchTarget] of at least 48×48 dp covers it, because
/// that is what a finger actually meets.
Future<List<String>> _smallTargets(WidgetTester tester) async {
  final view = tester.view;
  final dpr = view.devicePixelRatio;
  final screen = Offset.zero & (view.physicalSize / dpr);
  final covers = [
    for (final target in tester.allRenderObjects.whereType<RenderTouchTarget>())
      if (target.attached && target.hasSize) MatrixUtils.transformRect(target.getTransformTo(null), target.touchRect),
  ];
  final failures = <String>[];
  void visit(SemanticsNode node) {
    if (node.isMergedIntoParent) return;
    node.visitChildren((child) {
      visit(child);
      return true;
    });
    final data = node.getSemanticsData();
    if (!data.hasAction(SemanticsAction.tap) && !data.hasAction(SemanticsAction.longPress)) return;
    if (data.flagsCollection.isHidden || data.flagsCollection.isLink) return;
    var rect = node.rect;
    for (SemanticsNode? n = node; n != null; n = n.parent) {
      if (n.transform != null) rect = MatrixUtils.transformRect(n.transform!, rect);
    }
    rect = Rect.fromLTRB(rect.left / dpr, rect.top / dpr, rect.right / dpr, rect.bottom / dpr);
    if (!screen.overlaps(rect)) return;
    if (rect.width >= kMinTouchTarget - 0.01 && rect.height >= kMinTouchTarget - 0.01) return;
    final inside = rect.deflate(0.5);
    // Its own touch area: holds the node and is no bigger than 48 dp (or the
    // node) each way, so a large card around it does not count.
    bool own(Rect c) =>
        c.width >= kMinTouchTarget - 0.01 &&
        c.height >= kMinTouchTarget - 0.01 &&
        c.contains(inside.topLeft) &&
        c.contains(inside.bottomRight) &&
        c.width <= math.max(rect.width, kMinTouchTarget) + 1 &&
        c.height <= math.max(rect.height, kMinTouchTarget) + 1;
    if (covers.any(own)) return;
    failures.add('"${data.label}" ${rect.size}');
  }

  visit(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return failures;
}

/// Touch targets whose 48 dp margin is reported but does not take a tap:
/// for each one reachable at its centre, the four edge midpoints of its
/// touch area (1 px in) must hit it.
List<String> _deadMargins(WidgetTester tester) {
  final view = tester.view;
  final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
  bool reaches(RenderTouchTarget target, Offset global) {
    final result = HitTestResult();
    tester.binding.hitTestInView(result, global, view.viewId);
    return result.path.any((entry) => identical(entry.target, target));
  }

  final dead = <String>[];
  for (final target in tester.allRenderObjects.whereType<RenderTouchTarget>()) {
    if (!target.attached || !target.hasSize) continue;
    final toGlobal = target.getTransformTo(null);
    Offset global(Offset local) => MatrixUtils.transformPoint(toGlobal, local);
    final own = Offset.zero & target.size;
    // Off screen, covered, or in a route underneath: not a target now.
    if (!screen.contains(global(own.center)) || !reaches(target, global(own.center))) continue;
    final area = target.touchRect.deflate(1);
    for (final edge in [area.centerLeft, area.centerRight, area.topCenter, area.bottomCenter]) {
      if (own.contains(edge) || !screen.contains(global(edge))) continue;
      if (!reaches(target, global(edge)) && !_nearerTargetTakes(tester, target, global(edge))) {
        dead.add('${target.debugSemantics?.label ?? target.toStringShort()} at ${global(edge)}');
      }
    }
  }
  return dead;
}

/// Where two margins overlap, the control nearer the finger takes the touch
/// (TouchTargetScope); that is not a dead margin.
bool _nearerTargetTakes(WidgetTester tester, RenderTouchTarget target, Offset global) {
  double distance(RenderTouchTarget t) {
    final own = MatrixUtils.transformRect(t.getTransformTo(null), Offset.zero & t.size);
    final dx = [own.left - global.dx, global.dx - own.right, 0.0].reduce((a, b) => a > b ? a : b);
    final dy = [own.top - global.dy, global.dy - own.bottom, 0.0].reduce((a, b) => a > b ? a : b);
    return dx * dx + dy * dy;
  }

  final result = HitTestResult();
  tester.binding.hitTestInView(result, global, tester.view.viewId);
  final other = result.path.map((e) => e.target).whereType<RenderTouchTarget>().firstOrNull;
  return other != null && distance(other) <= distance(target);
}

final _config = AppConfig.parse(const {
  'MEETIFYY_ENV': 'development',
  'MEETIFYY_API_URL': 'https://api.example.test',
  'MEETIFYY_SITE_URL': 'https://meetifyy.example.test',
  'MEETIFYY_SUPABASE_URL': 'https://supabase.example.test',
  'MEETIFYY_SUPABASE_ANON_KEY': 'anon',
});
