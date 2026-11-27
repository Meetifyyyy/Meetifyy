import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy_test_support/phone.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../support/fonts.dart';

const _width = 393.0;
const _height = 876.0;
const _navBar = 42.18;

/// How much taller the app's bottom nav is than the web's 52 px it was
/// captured against (64 since 2026-11-27, labels under the icons): a toast
/// above the navigation sits this much higher.
const double _navGrowth = LayoutTokens.bottomNavHeight - 52;

void _phone(WidgetTester tester, {double width = _width, double height = _height, double bottom = _navBar}) {
  usePhone(tester, width: width, height: height, bottom: bottom);
}

/// A clock the tests move by hand, for the repeat window.
class _Clock {
  DateTime now = DateTime(2026, 11, 19, 12);
  void advance(Duration by) => now = now.add(by);
}

Future<ToastController> _app(
  WidgetTester tester, {
  Widget home = const SizedBox.expand(),
  Brightness brightness = Brightness.light,
  _Clock? clock,
  ValueListenable<double>? keyboard,
}) async {
  final controller = ToastController(clock: clock == null ? null : () => clock.now);
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFF000000),
      pageRouteBuilder: <T>(settings, builder) =>
          PageRouteBuilder<T>(settings: settings, pageBuilder: (context, _, _) => builder(context)),
      builder: (context, child) {
        Widget app = MeetifyyTheme(
          data: MeetifyyThemeData.of(brightness),
          child: ToastHost(controller: controller, child: child!),
        );
        if (keyboard != null) app = KeyboardInset(inset: keyboard, child: app);
        return app;
      },
      home: home,
    ),
  );
  return controller;
}

Finder _card(String text) => find.ancestor(of: find.text(text), matching: find.byType(DecoratedBox)).first;

Rect _rect(WidgetTester tester, String text) => tester.getRect(_card(text));

double _opacity(WidgetTester tester, String text) =>
    tester.widget<Opacity>(find.ancestor(of: find.text(text), matching: find.byType(Opacity)).first).opacity;

/// The bottom navigation's clearance while it is on screen (no gap).
const _nav = ToastClearance(bar: LayoutTokens.bottomNavHeight);

void main() {
  setUpAll(loadInter);

  group('placement (rig capture of the shipped bundle, 2026-11-19)', () {
    testWidgets('bottom, above the navigation: 369 x 54 at (12, 715.83), text after the tile', (tester) async {
      _phone(tester);
      final toasts = await _app(
        tester,
        home: const ToastClearanceRegion(clearance: _nav, child: SizedBox.expand()),
      );
      toasts.success('Post saved');
      await tester.pumpAndSettle();
      final card = _rect(tester, 'Post saved');
      expect(card.left, 12);
      expect(card.width, 369);
      expect(card.height, closeTo(54, 0.01));
      expect(card.top, closeTo(715.83 - _navGrowth, 0.02));
      final text = tester.getRect(find.text('Post saved'));
      expect(text.left, closeTo(65, 0.01));
      expect(text.width, closeTo(299, 0.01));
      // 20.16 px in Chrome: the engine rounds each line to a whole pixel (R-02).
      expect(text.height, 20);
      expect(text.top, closeTo(732.75 - _navGrowth, 0.1));
    });

    testWidgets('no navigation on the page: near the bottom edge instead', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.show('Copied');
      await tester.pumpAndSettle();
      final card = _rect(tester, 'Copied');
      // Text only: the 52 px minimum.
      expect(card.height, closeTo(52, 0.01));
      expect(card.bottom, closeTo(_height - _navBar - 12, 0.02));
      expect(tester.getRect(find.text('Copied')).left, closeTo(29, 0.01));
    });

    testWidgets('long text wraps to two lines and is clamped there (66.31 px; 66 here, R-02)', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      const long =
          'This is a much longer notice that keeps going so it has to wrap onto a second line and then be clamped after it';
      toasts.show(long);
      await tester.pumpAndSettle();
      expect(_rect(tester, long).height, closeTo(66.31, 0.32));
      final paragraph = tester.renderObject<RenderParagraph>(find.text(long));
      expect(paragraph.didExceedMaxLines, isTrue);
    });

    testWidgets('centred: as wide as its text, 52 px above the middle while the navigation shows', (tester) async {
      _phone(tester);
      final toasts = await _app(
        tester,
        home: const ToastClearanceRegion(clearance: _nav, child: SizedBox.expand()),
      );
      toasts.show("You're offline", position: ToastPosition.center, duration: const Duration(seconds: 2));
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      final card = _rect(tester, "You're offline");
      expect(card.width, closeTo(124.39, 1));
      expect(card.height, closeTo(52, 0.01));
      expect(card.center.dx, closeTo(_width / 2, 0.01));
      expect(card.top, closeTo(360 - _navGrowth, 0.02));
    });

    testWidgets('large screens: 360 px at the bottom-right corner', (tester) async {
      _phone(tester, width: 1024, height: 768, bottom: 0);
      final toasts = await _app(tester);
      toasts.show('Saved');
      await tester.pump();
      // It starts beyond the right edge.
      expect(_rect(tester, 'Saved').left, greaterThanOrEqualTo(1024 - 24));
      await tester.pumpAndSettle();
      final card = _rect(tester, 'Saved');
      expect(card.width, 360);
      expect(card.right, closeTo(1024 - 24, 0.01));
      expect(card.bottom, closeTo(768 - 24, 0.01));
    });
  });

  group('showing', () {
    testWidgets('the same text again within 1.5 s is ignored; after it, shown again', (tester) async {
      _phone(tester);
      final clock = _Clock();
      final toasts = await _app(tester, clock: clock);
      expect(toasts.show('Saved'), isTrue);
      final first = toasts.current;
      clock.advance(const Duration(milliseconds: 1400));
      expect(toasts.show('Saved'), isFalse);
      expect(toasts.current, same(first));
      clock.advance(const Duration(milliseconds: 100));
      expect(toasts.show('Saved'), isTrue);
      expect(toasts.current, isNot(same(first)));
      expect(toasts.show(''), isFalse);
      await tester.pumpAndSettle();
    });

    testWidgets('a new toast replaces the one on screen at once', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.show('First');
      await tester.pumpAndSettle();
      toasts.error('Second');
      await tester.pump();
      expect(find.text('First'), findsNothing);
      expect(find.text('Second'), findsOneWidget);
      // ...and enters from the start.
      expect(_opacity(tester, 'Second'), 0);
      await tester.pumpAndSettle();
    });

    testWidgets('stays for its duration, then leaves in 0.32 s', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.show('Hello');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2499));
      expect(_opacity(tester, 'Hello'), 1);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 160));
      final opacity = _opacity(tester, 'Hello');
      expect(opacity, inExclusiveRange(0, 1));
      await tester.pump(const Duration(milliseconds: 170));
      expect(find.text('Hello'), findsNothing);
      expect(toasts.current, isNull);
    });

    testWidgets('a custom duration; dismiss removes it at once', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.warning('Slow down', duration: const Duration(milliseconds: 4500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4000));
      expect(_opacity(tester, 'Slow down'), 1);
      toasts.dismiss();
      await tester.pump();
      expect(find.text('Slow down'), findsNothing);
    });
  });

  group('motion', () {
    testWidgets('rises 24 px and fades in: opacity done at 0.32 s, place at 0.42 s', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.show('Moving');
      await tester.pump();
      const settled = _height - _navBar - 12 - 52;
      expect(_rect(tester, 'Moving').top, closeTo(settled + 24, 0.01));
      expect(_opacity(tester, 'Moving'), 0);
      await tester.pump(const Duration(milliseconds: 100));
      // The curve is fast at first: well over half-way after a quarter.
      final early = _rect(tester, 'Moving').top - settled;
      expect(early, inExclusiveRange(0, 12));
      expect(_opacity(tester, 'Moving'), greaterThan(0.5));
      await tester.pump(const Duration(milliseconds: 220));
      expect(_opacity(tester, 'Moving'), 1);
      expect(_rect(tester, 'Moving').top, greaterThan(settled));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_rect(tester, 'Moving').top, closeTo(settled, 0.01));
    });

    testWidgets('a centred notice grows from 0.94 in place, text only, for 2 s', (tester) async {
      _phone(tester);
      final toasts = await _app(tester);
      toasts.notice('Copied');
      expect(toasts.current!.position, ToastPosition.center);
      expect(toasts.current!.duration, const Duration(seconds: 2));
      await tester.pump();
      final start = _rect(tester, 'Copied');
      await tester.pump(const Duration(milliseconds: 420));
      final end = _rect(tester, 'Copied');
      expect(start.width / end.width, closeTo(0.94, 0.001));
      expect(start.center.dy, closeTo(end.center.dy, 0.01));
      expect(find.byType(MeetifyyIcon), findsNothing);
      await tester.pump(const Duration(milliseconds: 1580));
      expect(find.text('Copied'), findsOneWidget);
      // Gone when its 0.32 s fade ends (on the frame after it).
      await tester.pump(const Duration(milliseconds: 340));
      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('reduced motion: in place at once, fading only', (tester) async {
      _phone(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final toasts = await _app(tester);
      toasts.show('Calm');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      const settled = _height - _navBar - 12 - 52;
      expect(_rect(tester, 'Calm').top, closeTo(settled, 0.01));
      expect(_opacity(tester, 'Calm'), closeTo(0.5, 0.01));
      await tester.pump(const Duration(milliseconds: 2400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_rect(tester, 'Calm').top, closeTo(settled, 0.01));
      await tester.pump(const Duration(milliseconds: 101));
      expect(find.text('Calm'), findsNothing);
    });
  });

  group('around it', () {
    testWidgets('holds presses on itself while shown; lets them through while leaving', (tester) async {
      _phone(tester);
      var underneath = 0;
      final toasts = await _app(
        tester,
        home: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => underneath++,
          child: const SizedBox.expand(),
        ),
      );
      toasts.show('Hold');
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      final at = _rect(tester, 'Hold').center;
      await tester.tapAt(at);
      expect(underneath, 0);
      await tester.tapAt(const Offset(200, 200));
      expect(underneath, 1);
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      expect(underneath, 2);
      await tester.pumpAndSettle();
    });

    testWidgets('stays above the keyboard, which covers the navigation', (tester) async {
      _phone(tester);
      final keyboard = ValueNotifier<double>(0);
      addTearDown(keyboard.dispose);
      final toasts = await _app(
        tester,
        keyboard: keyboard,
        home: const ToastClearanceRegion(clearance: _nav, child: SizedBox.expand()),
      );
      toasts.show('Typed');
      await tester.pumpAndSettle();
      expect(_rect(tester, 'Typed').bottom, closeTo(_height - _navBar - 12 - LayoutTokens.bottomNavHeight, 0.02));
      // A small keyboard still under the navigation's height: no change.
      keyboard.value = 80;
      await tester.pump();
      expect(_rect(tester, 'Typed').bottom, closeTo(_height - _navBar - 12 - LayoutTokens.bottomNavHeight, 0.02));
      keyboard.value = 328;
      await tester.pump();
      expect(_rect(tester, 'Typed').bottom, closeTo(_height - 328 - 12, 0.02));
      await tester.pumpAndSettle();
    });

    testWidgets("sits 8 px above a chat's composer", (tester) async {
      _phone(tester);
      final toasts = await _app(
        tester,
        home: const ToastClearanceRegion(clearance: ToastClearance(floor: 120), child: SizedBox.expand()),
      );
      toasts.show('Sent');
      await tester.pumpAndSettle();
      expect(_rect(tester, 'Sent').bottom, closeTo(_height - 128, 0.02));
    });

    testWidgets("follows the navigation's slide; a page covered by another stops counting", (tester) async {
      _phone(tester);
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      final navigator = GlobalKey<NavigatorState>();
      final toasts = await _app(
        tester,
        home: Navigator(
          key: navigator,
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            pageBuilder: (context, _, _) => ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (context, on, _) => ToastClearanceRegion(
                clearance: on ? _nav : ToastClearance.none,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(toasts.clearance.value, _nav);
      toasts.show('Riding', duration: const Duration(seconds: 10));
      await tester.pumpAndSettle();
      final up = _rect(tester, 'Riding').top;
      // Scrolling hides the navigation: the toast follows over 0.26 s.
      shown.value = false;
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 130));
      final midway = _rect(tester, 'Riding').top;
      expect(midway, inExclusiveRange(up, up + LayoutTokens.bottomNavHeight));
      await tester.pump(const Duration(milliseconds: 140));
      expect(_rect(tester, 'Riding').top, closeTo(up + LayoutTokens.bottomNavHeight, 0.01));
      shown.value = true;
      await tester.pumpAndSettle();
      // A full page over it: its region no longer counts.
      unawaited(
        navigator.currentState!.push(
          PageRouteBuilder<void>(
            transitionDuration: Duration.zero,
            pageBuilder: (context, _, _) => const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(toasts.clearance.value, ToastClearance.none);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(toasts.clearance.value, _nav);
    });

    testWidgets('a region leaving takes its clearance with it', (tester) async {
      _phone(tester);
      final mounted = ValueNotifier(true);
      addTearDown(mounted.dispose);
      final toasts = await _app(
        tester,
        home: ValueListenableBuilder<bool>(
          valueListenable: mounted,
          builder: (context, on, _) => on
              ? const ToastClearanceRegion(clearance: _nav, child: SizedBox.expand())
              : const SizedBox.expand(),
        ),
      );
      await tester.pump();
      expect(toasts.clearance.value, _nav);
      mounted.value = false;
      await tester.pump();
      await tester.pump();
      expect(toasts.clearance.value, ToastClearance.none);
    });

    testWidgets('a screen reader hears it (live region)', (tester) async {
      _phone(tester);
      final semantics = tester.ensureSemantics();
      final toasts = await _app(tester);
      toasts.error('Could not send the message');
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
      final node = tester.getSemantics(find.text('Could not send the message'));
      expect(node.flagsCollection.isLiveRegion, isTrue);
      expect(node.label, 'Could not send the message');
      semantics.dispose();
    });
  });

  group('looks', () {
    testWidgets('dark: #262626 with a faint white edge, tinted tiles', (tester) async {
      _phone(tester);
      final toasts = await _app(tester, brightness: Brightness.dark);
      toasts.success('Post saved');
      await tester.pumpAndSettle();
      final card = tester.widget<DecoratedBox>(_card('Post saved'));
      final decoration = card.decoration as BoxDecoration;
      expect(decoration.color, const Color(0xFF262626));
      expect((decoration.border! as Border).top.color, const Color.fromRGBO(255, 255, 255, 0.08));
      expect(decoration.borderRadius, BorderRadius.circular(14));
      final tile = tester.widget<DecoratedBox>(
        find.ancestor(of: find.byType(MeetifyyIcon), matching: find.byType(DecoratedBox)).first,
      );
      expect((tile.decoration as BoxDecoration).color, const Color.fromRGBO(34, 197, 94, 0.16));
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('text scale $scale: grows taller, never overflows', (tester) async {
        _phone(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final toasts = await _app(tester);
        toasts.warning('Your session expires in five minutes');
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final card = _rect(tester, 'Your session expires in five minutes');
        expect(card.height, greaterThan(54));
        expect(card.bottom, closeTo(_height - _navBar - 12, 0.02));
        toasts.show('Centred notice here', position: ToastPosition.center);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final centred = _rect(tester, 'Centred notice here');
        expect(centred.left, greaterThanOrEqualTo(16));
        expect(centred.right, lessThanOrEqualTo(_width - 16));
      });
    }
  });
}
