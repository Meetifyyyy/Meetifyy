import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/theme/theme_controller.dart';
import 'package:meetifyy/core/theme/theme_reveal.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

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
    tester.view.physicalSize = const Size(1080.75, 2409);
    tester.view.devicePixelRatio = 2.75;
    tester.view.padding = const FakeViewPadding(top: 30 * 2.75, bottom: 48 * 2.75);
    addTearDown(tester.view.reset);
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
    await tester.pump();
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

  testWidgets('a second press turns it round; the last press stays', (tester) async {
    await pump(tester);
    press();
    await tester.pump();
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
    await tester.pump();
    now += const Duration(milliseconds: 20);
    expect(press(), isFalse);
    expect(container.read(themeControllerProvider), ThemePreference.dark);
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('reduced motion switches at once', (tester) async {
    await pump(tester, reduceMotion: true);
    press();
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
  });
}
