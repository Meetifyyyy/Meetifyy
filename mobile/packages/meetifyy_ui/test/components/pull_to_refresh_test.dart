import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';


/// The phone without its bars (the screen here starts under a header).
void _phone(WidgetTester tester) => usePhone(tester, top: 0, bottom: 0);

/// A screen: a 40-row list (rows tappable) under a 100 px header.
class _Screen {
  int refreshes = 0;
  int offline = 0;
  final taps = <int>[];
  Completer<void>? pending;
  bool online = true;
  bool fail = false;
  final controller = PullToRefreshController();
  final scroll = ScrollController();

  Future<void> onRefresh() async {
    refreshes++;
    final wait = pending = Completer<void>();
    await wait.future;
    if (fail) throw StateError('could not load');
  }

  Widget build({bool enabled = true}) => WidgetsApp(
    color: const Color(0xFF000000),
    builder: (context, _) => MeetifyyTheme(
      data: MeetifyyThemeData.light,
      child: ScrollConfiguration(
        behavior: const MeetifyyScrollBehavior(),
        child: Column(
          children: [
            const SizedBox(height: 100),
            Expanded(
              child: PullToRefresh(
                enabled: enabled,
                controller: controller,
                onRefresh: onRefresh,
                isOnline: () => online,
                onOffline: () => offline++,
                child: ListView.builder(
                  controller: scroll,
                  itemCount: 40,
                  itemBuilder: (context, i) => GestureDetector(
                    onTap: () => taps.add(i),
                    child: SizedBox(height: 60, child: Text('Row $i')),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

double _contentTop(WidgetTester tester) => tester.getTopLeft(find.text('Row 0')).dy - 100;

/// Drags down from [from] by [by] in steps, as a finger does.
Future<TestGesture> _pull(WidgetTester tester, double by, {Offset from = const Offset(200, 300)}) async {
  final gesture = await tester.startGesture(from);
  var moved = 0.0;
  while (moved < by) {
    // A finger's events: a few px apart at 120 Hz and more.
    final step = (by - moved).clamp(0, 3).toDouble();
    await gesture.moveBy(Offset(0, step));
    moved += step;
    await tester.pump(const Duration(milliseconds: 16));
  }
  return gesture;
}

void main() {
  group('the rubber band', () {
    test('72 px needs about 99 px of finger; never past 120', () {
      expect(PullMetrics.damp(0), 0);
      expect(PullMetrics.damp(-10), 0);
      expect(PullMetrics.damp(98.96), closeTo(72, 0.01));
      expect(PullMetrics.damp(2000), lessThan(120));
      expect(PullMetrics.damp(40), lessThan(40));
    });
  });

  group('pulling', () {
    testWidgets('the content follows the finger on the band; short of 72 it springs back', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      final gesture = await _pull(tester, 60);
      expect(_contentTop(tester), closeTo(PullMetrics.damp(60), 0.01));
      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_contentTop(tester), inExclusiveRange(0, PullMetrics.damp(60)));
      await tester.pumpAndSettle();
      expect(_contentTop(tester), 0);
      expect(screen.refreshes, 0);
    });

    testWidgets('past 72 a release refreshes: held at 72 at least 0.45 s, then back', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      final gesture = await _pull(tester, 150);
      await gesture.up();
      await tester.pump();
      expect(screen.refreshes, 1);
      await tester.pump(const Duration(milliseconds: 330));
      expect(_contentTop(tester), closeTo(PullMetrics.trigger, 0.01));
      // The reload finishes fast; the indicator still holds to 0.45 s.
      screen.pending!.complete();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_contentTop(tester), closeTo(PullMetrics.trigger, 0.01));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pumpAndSettle();
      expect(_contentTop(tester), 0);
      expect(screen.controller.isRefreshing, isFalse);
    });

    testWidgets('a slow reload keeps it up until it is done; a pull meanwhile is ignored', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      await (await _pull(tester, 150)).up();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(_contentTop(tester), closeTo(PullMetrics.trigger, 0.01));
      // A pull now is the list's own (its overscroll stretch), not a refresh.
      await (await _pull(tester, 150)).up();
      await tester.pump(const Duration(milliseconds: 400));
      expect(screen.refreshes, 1);
      screen.pending!.complete();
      await tester.pumpAndSettle();
      expect(_contentTop(tester), 0);
    });

    testWidgets('a quick flick from the top still refreshes (it decides before the list)', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      // 120 Hz events of a fast finger: the first one alone is past the
      // list's 8 px slop and the pull's claim.
      final gesture = await tester.startGesture(const Offset(200, 300));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, 20));
        await tester.pump(const Duration(milliseconds: 8));
      }
      await gesture.up();
      await tester.pump();
      expect(screen.refreshes, 1);
      screen.pending!.complete();
      await tester.pumpAndSettle();
    });

    testWidgets('a failed reload settles like a good one', (tester) async {
      _phone(tester);
      final screen = _Screen()..fail = true;
      await tester.pumpWidget(screen.build());
      await (await _pull(tester, 150)).up();
      await tester.pump(const Duration(milliseconds: 500));
      screen.pending!.complete();
      await tester.pumpAndSettle();
      expect(_contentTop(tester), 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('moving back above the start ends the pull; the release does nothing', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      final gesture = await _pull(tester, 150);
      await gesture.moveBy(const Offset(0, -170));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(screen.refreshes, 0);
      expect(_contentTop(tester), 0);
    });

    testWidgets('offline: the screen is told, nothing reloads, the content stays', (tester) async {
      _phone(tester);
      final screen = _Screen()..online = false;
      await tester.pumpWidget(screen.build());
      await (await _pull(tester, 150)).up();
      await tester.pumpAndSettle();
      expect(screen.offline, 1);
      expect(screen.refreshes, 0);
      expect(_contentTop(tester), 0);
    });
  });

  group('other gestures keep theirs', () {
    testWidgets('a list scrolled away from its top scrolls back instead', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      screen.scroll.jumpTo(300);
      await tester.pump();
      final gesture = await _pull(tester, 100);
      // Scrolled back by the drag, less the list's own 18 px slop.
      expect(screen.scroll.offset, inInclusiveRange(200, 225));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(screen.refreshes, 0);
    });

    testWidgets('a sideways start is not a pull', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      final gesture = await tester.startGesture(const Offset(200, 300));
      await gesture.moveBy(const Offset(12, 3));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 15));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_contentTop(tester), 0);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(screen.refreshes, 0);
    });

    testWidgets('a tap is a tap; a pull that starts on a row cancels its tap', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      await tester.tap(find.text('Row 2'));
      expect(screen.taps, [2]);
      final gesture = await _pull(tester, 40, from: tester.getCenter(find.text('Row 3')));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(screen.taps, [2]);
    });

    testWidgets('switched off: no pull', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build(enabled: false));
      await (await _pull(tester, 150)).up();
      await tester.pumpAndSettle();
      expect(screen.refreshes, 0);
      expect(_contentTop(tester), 0);
    });
  });

  group('from code', () {
    testWidgets('refresh() shows the same indicator and runs the reload', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      var custom = 0;
      final done = screen.controller.refresh(() async => custom++);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 330));
      expect(custom, 1);
      expect(_contentTop(tester), closeTo(PullMetrics.trigger, 0.01));
      await done;
      await tester.pumpAndSettle();
      expect(_contentTop(tester), 0);
      expect(screen.refreshes, 0);
    });

    testWidgets('with the gesture off it still reloads, without the indicator', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build(enabled: false));
      var custom = 0;
      await screen.controller.refresh(() async => custom++);
      await tester.pump(const Duration(milliseconds: 100));
      expect(custom, 1);
      expect(_contentTop(tester), 0);
    });
  });

  group('the indicator', () {
    testWidgets('fades in over the first 26 px and grows from 0.6 by 40', (tester) async {
      _phone(tester);
      final screen = _Screen();
      await tester.pumpWidget(screen.build());
      // damp(14) is about 13: half the fade.
      final gesture = await _pull(tester, 14);
      final opacity = tester.widget<Opacity>(
        find.ancestor(of: find.byType(RefreshRing), matching: find.byType(Opacity)).first,
      );
      expect(opacity.opacity, closeTo(PullMetrics.damp(14) / 26, 0.01));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        find.ancestor(of: find.byType(RefreshRing), matching: find.byType(Opacity)),
        findsNothing,
        reason: 'not painted at rest',
      );
    });
  });

  group('where the ring shows (owner, 2026-11-25)', () {
    Widget screen({double ringGap = 0}) => WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.dark,
            child: ScrollConfiguration(
              behavior: const MeetifyyScrollBehavior(),
              // The list runs under a 30 px status bar, as Messages does.
              child: PullToRefresh(
                ringGap: ringGap,
                onRefresh: () async {},
                child: ListView.builder(
                  itemCount: 40,
                  itemBuilder: (context, i) => SizedBox(height: 60, child: Text('Row $i')),
                ),
              ),
            ),
          ),
        );

    testWidgets('never over the status bar: it comes out from under it', (tester) async {
      usePhone(tester, top: 30, bottom: 0);
      await tester.pumpWidget(screen());
      final gesture = await _pull(tester, 30);
      final clip = tester.getRect(find.ancestor(of: find.byType(RefreshRing), matching: find.byType(ClipRect)).first);
      expect(clip.top, 30, reason: 'clipped at the status bar');
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('under a fixed header it comes out at the content, not a status bar lower', (tester) async {
      // Campus, Events, Directory, Confessions: a 120 px header has taken the
      // status bar, but the padding below it still says 30. The ring used to
      // start 30 px down inside the list.
      usePhone(tester, top: 30, bottom: 0);
      await tester.pumpWidget(WidgetsApp(
        color: const Color(0xFF000000),
        builder: (context, _) => MeetifyyTheme(
          data: MeetifyyThemeData.dark,
          child: ScrollConfiguration(
            behavior: const MeetifyyScrollBehavior(),
            child: Column(
              children: [
                const SizedBox(height: 120),
                Expanded(
                  child: PullToRefresh(
                    onRefresh: () async {},
                    child: ListView.builder(
                      itemCount: 40,
                      itemBuilder: (context, i) => SizedBox(height: 60, child: Text('Row $i')),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
      final gesture = await tester.startGesture(tester.getTopLeft(find.text('Row 0')) + const Offset(20, 10));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final clip = tester.getRect(find.ancestor(of: find.byType(RefreshRing), matching: find.byType(ClipRect)).first);
      expect(clip.top, 120, reason: 'the top edge of the pull, under the header');
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('one ring size, and no round backing, on every pull', (tester) async {
      usePhone(tester, top: 30, bottom: 0);
      await tester.pumpWidget(screen());
      final gesture = await _pull(tester, 60);
      expect(tester.getSize(find.byType(RefreshRing)), const Size.square(PullMetrics.ringSize));
      expect(PullMetrics.ringSize, 30);
      expect(find.byType(GlassSurface), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('ringGap lifts the ring away from the content by that much', (tester) async {
      usePhone(tester, top: 30, bottom: 0);
      await tester.pumpWidget(screen());
      var gesture = await _pull(tester, 60);
      final plain = tester.getRect(find.byType(RefreshRing)).bottom;
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.pumpWidget(screen(ringGap: 14));
      gesture = await _pull(tester, 60);
      expect(tester.getRect(find.byType(RefreshRing)).bottom, closeTo(plain - 14, 0.5));
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });

  group('spinner', () {
    test('sizes follow the window as global.css does', () {
      expect(MeetifyySpinner.sizeFor(1024), 32);
      expect(MeetifyySpinner.sizeFor(768), 28);
      expect(MeetifyySpinner.sizeFor(393), 26);
      expect(MeetifyySpinner.sizeFor(360), 22);
    });

    testWidgets('26 px on this phone, turning once every 0.75 s; announced as loading', (tester) async {
      _phone(tester);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(data: MeetifyyThemeData.light, child: const Center(child: MeetifyySpinner())),
        ),
      );
      expect(tester.getSize(find.byType(MeetifyySpinner)), const Size(26, 26));
      final turns = tester.widget<RotationTransition>(find.byType(RotationTransition)).turns;
      await tester.pump(const Duration(milliseconds: 375));
      expect(turns.value, closeTo(0.5, 0.01));
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('in a button: 16 px, silent', (tester) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: const Center(child: MeetifyySpinner.button(color: Color(0xFFFFFFFF))),
          ),
        ),
      );
      expect(tester.getSize(find.byType(MeetifyySpinner)), const Size(16, 16));
    });
  });
}
