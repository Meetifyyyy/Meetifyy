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
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer.test(
      overrides: [
        initialThemePreferenceProvider.overrideWithValue(ThemePreference.light),
        systemThemeStoreProvider.overrideWithValue(_MemoryStore()),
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
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduceMotion),
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: ThemeRevealHost(
                  child: MeetifyyTheme(
                    data: MeetifyyThemeData.of(preference.resolve(Brightness.light)),
                    child: const _Page(),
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

  /// Lets the two pictures arrive (each after a frame, on its own raster
  /// task); the circle starts after the second.
  Future<void> captured(WidgetTester tester) async {
    for (var i = 0; i < 2; i++) {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    await tester.pump();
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

  testWidgets('the new theme grows from the toggle to the farthest corner, then the app is back', (tester) async {
    await pump(tester);
    expect(press(), isTrue);
    // Nothing switches until the old theme has been pictured.
    expect(container.read(themeControllerProvider), ThemePreference.light);
    await captured(tester);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
    expect(reveal().running, isTrue);
    // However long the pictures took, the circle starts from nothing.
    expect(bars(tester), (false, false));

    // From the bottom left: the navigation bar turns first (165 away), the
    // status bar later (800 away).
    await tester.pump(const Duration(milliseconds: 150));
    expect(bars(tester), (false, true));
    for (var i = 0; i < 50 && reveal().running; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(page(tester), MeetifyyColors.dark.surfaceScreenCompact);
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsNothing);
  });

  testWidgets('a press during a switch is ignored, from the first press to the last frame', (tester) async {
    await pump(tester);
    expect(press(), isTrue);
    expect(press(), isFalse, reason: 'while the first picture is taken');
    await captured(tester);
    for (var i = 0; i < 80 && reveal().running; i++) {
      expect(press(), isFalse);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump();
    expect(reveal().running, isFalse);
    expect(container.read(themeControllerProvider), ThemePreference.dark);
  });

  testWidgets('every switch runs, not only the first after launch', (tester) async {
    await pump(tester);
    for (final expected in [ThemePreference.dark, ThemePreference.light, ThemePreference.dark]) {
      expect(press(), isTrue);
      await captured(tester);
      expect(container.read(themeControllerProvider), expected);
      expect(reveal().running, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(reveal().running, isTrue);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(reveal().running, isFalse);
    }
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

  testWidgets('the live toggle is drawn over the pictures, and goes with them', (tester) async {
    await pump(tester);
    reveal().toggle(
      origin: const Offset(40, 800),
      platformBrightness: Brightness.light,
      originOverlaySize: const Size(40, 40),
      originOverlay: const SizedBox.square(key: ValueKey('toggle'), dimension: 40),
    );
    await captured(tester);
    expect(tester.getCenter(find.byKey(const ValueKey('toggle'))), const Offset(40, 800));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.byKey(const ValueKey('toggle')), findsNothing);
  });
}
