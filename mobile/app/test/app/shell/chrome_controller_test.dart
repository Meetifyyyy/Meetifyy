import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/app/shell/bottom_nav.dart';
import 'package:meetifyy/shared/chrome/chrome_controller.dart';
import 'package:meetifyy/app/shell/nav_chrome.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

// The cases of frontend/src/shared/hooks/__tests__/autoHideChrome.test.js.
const tall = 5000.0;
ChromeState start({
  double lastY = 0,
  double downTravel = 0,
  bool hidden = false,
}) => ChromeState(lastY: lastY, downTravel: downTravel, hidden: hidden);
ChromeState scrollTo(ChromeState s, double y, [double scrollable = tall]) =>
    s.next(y: y, scrollable: scrollable);
ChromeState withKeyboard(ChromeState s, double y, [double scrollable = tall]) =>
    s.next(y: y, scrollable: scrollable, keyboardOpen: true);
ChromeState scrollDownBy(ChromeState s, double px, [double from = 200]) =>
    scrollTo(s, from + px);

void main() {
  group('the decision (nextChromeState)', () {
    test('the top always shows, however the user got there', () {
      final hidden = start(lastY: 800, hidden: true, downTravel: 100);
      expect(scrollTo(hidden, 10).hidden, isFalse);
      expect(scrollTo(hidden, ChromeState.topZone - 1).hidden, isFalse);
      expect(scrollTo(hidden, 10).downTravel, 0);
    });

    test('jitter is ignored entirely and slow drift is not lost', () {
      final s = start(lastY: 300);
      expect(identical(scrollTo(s, 300 + ChromeState.jitter - 1), s), isTrue);
      var drift = start(lastY: 300);
      for (final y in [302.0, 304.0, 305.0]) {
        drift = scrollTo(drift, y);
      }
      expect(drift.lastY, 300);
    });

    test(
      'hiding needs sustained downward travel, accumulated across scrolls',
      () {
        expect(
          scrollDownBy(start(lastY: 200), ChromeState.hideAfter - 10).hidden,
          isFalse,
        );
        expect(
          scrollDownBy(start(lastY: 200), ChromeState.hideAfter + 1).hidden,
          isTrue,
        );
        var s = start(lastY: 200);
        for (final y in [230.0, 260.0, 290.0]) {
          s = scrollTo(s, y);
        }
        expect(s.hidden, isTrue);
      },
    );

    test('the first real upward movement reveals and clears travel', () {
      final hidden = start(lastY: 800, hidden: true, downTravel: 200);
      final revealed = scrollTo(hidden, 800 - ChromeState.jitter - 1);
      expect(revealed.hidden, isFalse);
      expect(revealed.downTravel, 0);
      expect(scrollDownBy(revealed, 10, 700).hidden, isFalse);
    });

    test(
      'a page with nowhere to scroll never hides, and reveals if it shrank',
      () {
        var s = start(lastY: 100);
        for (final y in [200.0, 300.0, 400.0]) {
          s = scrollTo(s, y, 100);
        }
        expect(s.hidden, isFalse);
        expect(
          scrollTo(start(lastY: 400, hidden: true), 500, 50).hidden,
          isFalse,
        );
      },
    );

    test(
      'the keyboard is not a gesture: no hide, reveals, adopts the position',
      () {
        final jumped = withKeyboard(
          start(lastY: 200),
          200 + ChromeState.hideAfter * 4,
        );
        expect(jumped.hidden, isFalse);
        expect(jumped.downTravel, 0);
        expect(
          withKeyboard(
            start(lastY: 400, hidden: true, downTravel: 64),
            420,
          ).hidden,
          isFalse,
        );
        final after = withKeyboard(start(lastY: 200), 900);
        expect(after.lastY, 900);
        final resumed = scrollTo(after, 905);
        expect(resumed.hidden, isFalse);
        expect(resumed.downTravel, 0);
        final typed = withKeyboard(start(lastY: 200), 600);
        expect(
          scrollTo(
            typed,
            600 + ChromeState.hideAfter + ChromeState.jitter,
          ).hidden,
          isTrue,
        );
        expect(withKeyboard(start(lastY: 200), 900, 0).hidden, isFalse);
      },
    );

    test('is stable: the same position changes nothing', () {
      final s = scrollTo(start(lastY: 200), 400);
      expect(identical(scrollTo(s, 400), s), isTrue);
    });
  });

  group('ChromeController', () {
    testWidgets(
      'slides over 260 ms, retargets mid-flight, and settles on navigation',
      (tester) async {
        var now = Duration.zero;
        final chrome = ChromeController(
          vsync: const TestVSync(),
          clock: () => now,
        );
        addTearDown(chrome.dispose);

        chrome.onScroll(y: 200, scrollable: tall);
        chrome.onScroll(y: 300, scrollable: tall);
        expect(chrome.hidden, isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 130));
        final mid = chrome.progress.value;
        expect(
          mid,
          greaterThan(0.5),
          reason: 'the curve front-loads the motion',
        );
        expect(mid, lessThan(1));

        chrome.onScroll(y: 280, scrollable: tall);
        expect(chrome.hidden, isFalse);
        await tester.pump();
        expect(
          chrome.progress.value,
          closeTo(mid, 0.02),
          reason: 'continues from where it was',
        );
        await tester.pump(const Duration(milliseconds: 260));
        expect(chrome.progress.value, 0);

        chrome.onScroll(y: 400, scrollable: tall);
        expect(chrome.hidden, isTrue);
        chrome.settle();
        expect(chrome.hidden, isFalse);
        expect(chrome.progress.value, 0, reason: 'placed, not slid');
        chrome.onScroll(y: 900, scrollable: tall);
        expect(chrome.hidden, isFalse, reason: 'the page is settling');
        now += ChromeController.settleWindow;
        chrome.onScroll(y: 1000, scrollable: tall);
        expect(chrome.hidden, isTrue);
      },
    );
  });

  testWidgets('scrolling a page down slides the bottom nav off and back', (
    tester,
  ) async {
    usePhone(tester, top: 0, bottom: 48);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      ProviderScope(
        child: WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, _) => MeetifyyTheme(
            data: MeetifyyThemeData.light,
            child: NavChrome(
              activeIndex: 0,
              onTab: (_) {},
              child: ListView(
                controller: scroll,
                children: [
                  for (var i = 0; i < 60; i++) const SizedBox(height: 100),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final navTop = tester.getTopLeft(find.byType(BottomNav)).dy;
    expect(navTop, closeTo(876 - LayoutTokens.bottomNavHeight - 48, 0.01));

    // No router here, so nothing settles: scroll well past the threshold.
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byType(BottomNav)).dy,
      closeTo(navTop + LayoutTokens.bottomNavHeight + 48 + 24, 0.01),
    );

    await tester.drag(find.byType(ListView), const Offset(0, 40));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byType(BottomNav)).dy, closeTo(navTop, 0.01));
  });

  testWidgets('a bar still on screen takes taps even once it is marked hidden', (tester) async {
    usePhone(tester);
    final chrome = ChromeController(vsync: const TestVSync());
    addTearDown(chrome.dispose);
    var barTaps = 0;
    var pageTaps = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ChromeScope(
          controller: chrome,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => pageTaps++),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 60,
                child: ChromeSlide(
                  distance: 84,
                  child: GestureDetector(
                    key: const Key('bar'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => barTaps++,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    // Marked hidden, but the slide has not moved it yet (the start of the
    // slide-out, or a slide stalled while its ticker was muted).
    chrome.onScroll(y: 200, scrollable: tall);
    chrome.onScroll(y: 300, scrollable: tall);
    expect(chrome.hidden, isTrue);
    await tester.pump();
    expect(chrome.progress.value, lessThan(0.5));
    await tester.tapAt(tester.getCenter(find.byKey(const Key('bar'))));
    expect(barTaps, 1, reason: 'a visible bar must take the tap');
    expect(pageTaps, 0, reason: 'the tap must not fall through to the page');

    // Once it has slid away, the page under it gets the touches.
    await tester.pump(const Duration(milliseconds: 400));
    expect(chrome.progress.value, 1);
    await tester.tapAt(Offset(10, tester.view.physicalSize.height / tester.view.devicePixelRatio - 20));
    expect(pageTaps, 1);
  });
}
