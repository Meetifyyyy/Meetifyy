import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The user's theme choice, as the web stores it (`theme` +
/// `theme_preference_set`, shared/context/ThemeContext.jsx): [system] until
/// the user toggles, then the explicit choice for good.
enum ThemePreference {
  system,
  light,
  dark;

  /// The value the native side stores ("light", "dark", "system").
  String get wire => name;

  static ThemePreference fromWire(String? value) => switch (value) {
        'light' => ThemePreference.light,
        'dark' => ThemePreference.dark,
        _ => ThemePreference.system,
      };

  /// The brightness this preference shows when the device is [platform]
  /// (core/theme/resolveTheme.js: an explicit choice wins, otherwise follow
  /// the device).
  Brightness resolve(Brightness platform) => switch (this) {
        ThemePreference.light => Brightness.light,
        ThemePreference.dark => Brightness.dark,
        ThemePreference.system => platform,
      };
}

/// Reads and writes the preference where the native launch theme reads it
/// (`meetifyy.systemui` SharedPreferences, D-037), so the next cold start's
/// splash already has the right colours and a Capacitor user's choice carries
/// over the in-place update.
class SystemThemeStore {
  const SystemThemeStore([this._channel = const MethodChannel('app.meetifyy/system_ui')]);

  final MethodChannel _channel;

  /// The stored preference; [ThemePreference.system] if none or unreadable.
  Future<ThemePreference> read() async {
    try {
      return ThemePreference.fromWire(await _channel.invokeMethod<String>('getThemeMode'));
    } on PlatformException {
      return ThemePreference.system;
    } on MissingPluginException {
      return ThemePreference.system;
    }
  }

  Future<void> write(ThemePreference preference) => _channel.invokeMethod<void>('setThemeMode', preference.wire);
}

final systemThemeStoreProvider = Provider<SystemThemeStore>((ref) => const SystemThemeStore());

/// The stored preference, read by bootstrap before the first frame.
final initialThemePreferenceProvider = Provider<ThemePreference>((ref) => ThemePreference.system);

/// A monotonic clock for the press gap (overridable in tests).
final monotonicClockProvider = Provider<Duration Function()>((ref) {
  final stopwatch = Stopwatch()..start();
  return () => stopwatch.elapsed;
});

final themeControllerProvider = NotifierProvider<ThemeController, ThemePreference>(ThemeController.new);

/// Owns the theme preference (ThemeContext.jsx). The shown brightness is the
/// preference resolved against the device's, so a user who has not chosen
/// follows the device automatically.
class ThemeController extends Notifier<ThemePreference> {
  Duration? _lastPress;

  @override
  ThemePreference build() => ref.watch(initialThemePreferenceProvider);

  /// The toggle in the drawer: flips the theme the user currently sees (or
  /// last asked for) and records it as their choice. Presses closer together
  /// than [Motion.themeRevealPressGap] are one press, as on the web, so a
  /// bouncing tap cannot turn the switch round within a frame.
  ///
  /// Returns whether the press was taken.
  bool toggle({required Brightness platformBrightness}) {
    final now = ref.read(monotonicClockProvider)();
    final last = _lastPress;
    if (last != null && now - last < Motion.themeRevealPressGap) return false;
    _lastPress = now;
    final next = state.resolve(platformBrightness) == Brightness.light ? ThemePreference.dark : ThemePreference.light;
    state = next;
    // Fire-and-forget on purpose: the choice applies now, and the store only
    // feeds the next cold start's splash. If the write fails, that one splash
    // shows the previous theme; nothing else depends on it.
    unawaited(ref.read(systemThemeStoreProvider).write(next).catchError((Object error) {
      debugPrint('Theme preference not saved for the next launch: $error');
    }));
    return true;
  }
}
