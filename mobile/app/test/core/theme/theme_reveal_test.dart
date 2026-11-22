import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/theme/theme_controller.dart';
import 'package:meetifyy/core/theme/theme_reveal.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';
import 'package:meetifyy_test_support/phone.dart';

class _MemoryStore extends SystemThemeStore {
  _MemoryStore() : super(const MethodChannel('test/unused'));

  @override
  Future<void> write(ThemePreference preference) async {}
}

/// The page the reveal runs over: the theme's screen colour, edge to edge.
class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) => ColoredBox(color: context.colors.surfaceScreenCompact, child: const SizedBox.expand());
}

void main() {
  late Duration now;
  late ProviderContainer container;

  setUp(() {
    now = const Duration(seconds: 10);
    container = ProviderContainer.test(
      overrides: [
        initialThemePreferenceProvider.overrideWithValue(ThemePreference.light),
        systemThemeStoreProvider.overrideWithValue(_MemoryStore()),
        monotonicClockProvider.overrideWithValue(() => now),
      ],
    );
  });

  /// The app root's arrangement (meetifyy_app.dart): the host outside, the
  /// theme chosen inside from the reveal or the preference.
  Future<void> pump(WidgetTester tester, {bool reduceMotion = false}) async {
    usePhone(tester, top: 30, bottom: 48);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            final preference = ref.watch(themeControllerProvider);
            final reveal = ref.read(themeRevealProvider);
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: ThemeRevealHost(
                  child: ListenableBuilder(
                    listenable: reveal,
                    builder: (context, _) => MeetifyyTheme(
                      data: MeetifyyThemeData.of(reveal.displayedBrightness ?? preference.resolve(Brightness.light)),
                      child: const _Page(),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  ThemeRevealController reveal() => container.read(themeRevealProvider);

  /// The snapshot is taken after the current frame on its own raster task:
  /// let that frame run and the picture arrive, then build the switch.
  Future<void> captured(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
  }
  bool press() => reveal().toggle(origin: const Offset(40, 800), platformBrightness: Brightness.light);
  Color page(WidgetTester tester) =>
      tester.widget<ColoredBox>(find.descendant(of: find.byType(_Page), matching: find.byType(ColoredBox))).color;

  /// The overlay's bar annotations: (status bar dark?, navigation bar dark?).
  (bool, bool) bars(WidgetTester tester) {
    final regions = tester
        .widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>))
        .map((r) => r.value.statusBarIconBrightness == Brightness.light)
        .toList();
    return (regions.first, regions.last);
  }

  testWidgets('the new theme grows from the toggle over 0.8 s', (tester) async {
    await pump(tester);
    expect(page(tester), MeetifyyColors.light.surfaceScreenCompact);
    expect(press(), isTrue);
    // Nothing switches until the old theme has been captured.
    expect(container.read(themeControllerProvider), ThemePreference.light);
    await captured(tester);
    expect(container.read(themeControllerProvider), ThemePreference.dark);
    expect(reveal().running, isTrue);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact, reason: 'the app draws the new theme under the snapshot');

    // The circle starts at the toggle (bottom left): the navigation bar turns
    // first, the status bar later.
    // At 150 ms the radius is 204: past the navigation bar's centre (165
    // away), short of the status bar's (800 away).
    await tester.pump(const Duration(milliseconds: 150));
    expect(bars(tester), (false, true));
    await tester.pump(const Duration(milliseconds: 600));
    expect(bars(tester), (true, true));
    expect(reveal().running, isTrue);
    // Done on the first frame past 800 ms.
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(reveal().displayedBrightness, isNull);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsNothing);
  });

  testWidgets('every reveal runs, not only the first after launch', (tester) async {
    await pump(tester);
    for (final expected in [ThemePreference.dark, ThemePreference.light, ThemePreference.dark]) {
      now += const Duration(seconds: 2);
      expect(press(), isTrue);
      await captured(tester);
      expect(container.read(themeControllerProvider), expected);
      // Restarting the controller from its finished state must not end the
      // new reveal: the old theme stays on screen while the circle grows.
      expect(reveal().running, isTrue);
      expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsWidgets);
      await tester.pump(const Duration(milliseconds: 400));
      expect(reveal().running, isTrue);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(reveal().running, isFalse);
    }
  });

  testWidgets('a second press turns it round; the last press stays', (tester) async {
    await pump(tester);
    press();
    await captured(tester);
    await tester.pump(const Duration(milliseconds: 300));
    now += const Duration(milliseconds: 300);
    expect(press(), isTrue);
    await tester.pump();
    expect(container.read(themeControllerProvider), ThemePreference.light);
    // Still drawing dark under the shrinking circle: no flash.
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
    expect(reveal().running, isTrue);
    // Shrinks back at the same speed: 300 ms.
    await tester.pump(const Duration(milliseconds: 310));
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(page(tester), MeetifyyColors.light.surfaceScreenCompact);
  });

  testWidgets('presses closer than 50 ms are one', (tester) async {
    await pump(tester);
    press();
    now += const Duration(milliseconds: 20);
    expect(press(), isFalse);
    await captured(tester);
    expect(container.read(themeControllerProvider), ThemePreference.dark);
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('a press while the snapshot is taken cancels the switch', (tester) async {
    await pump(tester);
    press();
    now += const Duration(milliseconds: 60);
    expect(press(), isTrue);
    await captured(tester);
    expect(container.read(themeControllerProvider), ThemePreference.light);
    expect(reveal().running, isFalse);
    expect(page(tester), MeetifyyColors.light.surfaceScreenCompact);
  });

  testWidgets('reduced motion switches at once', (tester) async {
    await pump(tester, reduceMotion: true);
    press();
    // No snapshot: the switch is immediate.
    expect(container.read(themeControllerProvider), ThemePreference.dark);
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
  });

  testWidgets('originOverlay mounts over dual-snapshot reveal and updates target on reversal', (tester) async {
    await pump(tester);
    final seenTargets = <Brightness>[];
    final started = reveal().toggle(
      origin: const Offset(40, 800),
      platformBrightness: Brightness.light,
      originOverlaySize: const Size(40, 40),
      originOverlay: (context, from, target) {
        seenTargets.add(target);
        return SizedBox.square(dimension: 40, key: ValueKey('toggle-$from-$target'));
      },
    );
    expect(started, isTrue);
    await captured(tester);
    // Let async newSnapshot capture settle so originOverlay mounts.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('toggle-Brightness.light-Brightness.dark')), findsOneWidget);

    // Reverse mid-reveal: target flips back to light while still running.
    now += const Duration(milliseconds: 200);
    expect(press(), isTrue);
    await tester.pump();
    expect(find.byKey(const ValueKey('toggle-Brightness.light-Brightness.light')), findsOneWidget);
    expect(seenTargets, containsAllInOrder([Brightness.dark, Brightness.light]));

    // Finish reversal and ensure overlay unmounts cleanly.
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(find.byKey(const ValueKey('toggle-Brightness.light-Brightness.light')), findsNothing);
  });
}
