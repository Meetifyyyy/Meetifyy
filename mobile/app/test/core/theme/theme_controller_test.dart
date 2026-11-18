import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meetifyy/core/theme/theme_controller.dart';

/// Records writes instead of calling the platform.
class _RecordingStore extends SystemThemeStore {
  _RecordingStore() : super(const MethodChannel('test/unused'));

  final writes = <ThemePreference>[];

  @override
  Future<void> write(ThemePreference preference) async => writes.add(preference);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingStore store;
  late Duration now;

  ProviderContainer container(ThemePreference initial) => ProviderContainer.test(
        overrides: [
          initialThemePreferenceProvider.overrideWithValue(initial),
          systemThemeStoreProvider.overrideWithValue(store),
          monotonicClockProvider.overrideWithValue(() => now),
        ],
      );

  setUp(() {
    store = _RecordingStore();
    now = const Duration(seconds: 10);
  });

  test('resolve: an explicit choice wins, system follows the device', () {
    expect(ThemePreference.system.resolve(Brightness.dark), Brightness.dark);
    expect(ThemePreference.system.resolve(Brightness.light), Brightness.light);
    expect(ThemePreference.light.resolve(Brightness.dark), Brightness.light);
    expect(ThemePreference.dark.resolve(Brightness.light), Brightness.dark);
  });

  test('wire values match the native store', () {
    expect(ThemePreference.fromWire('dark'), ThemePreference.dark);
    expect(ThemePreference.fromWire('light'), ThemePreference.light);
    expect(ThemePreference.fromWire('system'), ThemePreference.system);
    expect(ThemePreference.fromWire(null), ThemePreference.system);
    expect(ThemePreference.fromWire('bogus'), ThemePreference.system);
  });

  test('toggle flips what the user sees and records it as a choice', () {
    final c = container(ThemePreference.system);
    final controller = c.read(themeControllerProvider.notifier);
    // Following a dark device: the first press chooses light.
    expect(controller.toggle(platformBrightness: Brightness.dark), isTrue);
    expect(c.read(themeControllerProvider), ThemePreference.light);
    now += const Duration(milliseconds: 400);
    expect(controller.toggle(platformBrightness: Brightness.dark), isTrue);
    expect(c.read(themeControllerProvider), ThemePreference.dark);
    expect(store.writes, [ThemePreference.light, ThemePreference.dark]);
  });

  test('presses within 50 ms are one press', () {
    final c = container(ThemePreference.light);
    final controller = c.read(themeControllerProvider.notifier);
    expect(controller.toggle(platformBrightness: Brightness.light), isTrue);
    now += const Duration(milliseconds: 30);
    expect(controller.toggle(platformBrightness: Brightness.light), isFalse);
    expect(c.read(themeControllerProvider), ThemePreference.dark);
    now += const Duration(milliseconds: 30);
    expect(controller.toggle(platformBrightness: Brightness.light), isTrue);
    expect(c.read(themeControllerProvider), ThemePreference.light);
  });

  test('the stored preference is the starting state', () {
    expect(container(ThemePreference.dark).read(themeControllerProvider), ThemePreference.dark);
  });
}
