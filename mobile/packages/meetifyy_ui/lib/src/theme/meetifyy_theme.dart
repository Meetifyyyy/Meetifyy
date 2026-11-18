import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../tokens/colors.dart';
import '../tokens/typography.dart';
import 'system_overlay.dart';

/// Everything a widget needs to look like the website in one theme.
///
/// A plain data class carried by [MeetifyyTheme] rather than a Material
/// `ThemeExtension`: the design system is not Material (D-018), and Flutter
/// 3.47+ deprecates the bundled Material library anyway.
@immutable
class MeetifyyThemeData {
  MeetifyyThemeData._(this.colors) : text = MeetifyyTextStyles.forColors(colors);

  /// Light and dark, built once.
  static final light = MeetifyyThemeData._(MeetifyyColors.light);
  static final dark = MeetifyyThemeData._(MeetifyyColors.dark);

  /// The theme for [brightness].
  static MeetifyyThemeData of(Brightness brightness) => brightness == Brightness.dark ? dark : light;

  final MeetifyyColors colors;
  final MeetifyyTextStyles text;

  bool get isDark => colors.isDark;
  Brightness get brightness => colors.brightness;

  /// Transparent system bars with icons readable on this theme's page.
  SystemUiOverlayStyle get systemOverlay => SystemOverlays.forBackground(dark: isDark);
}

/// Provides [MeetifyyThemeData] to the subtree, together with the defaults a
/// page inherits from `body` on the web: the base text style and the inactive
/// icon colour.
class MeetifyyTheme extends StatelessWidget {
  const MeetifyyTheme({super.key, required this.data, required this.child});

  final MeetifyyThemeData data;
  final Widget child;

  /// The nearest theme. Falls back to light outside a [MeetifyyTheme] (tests
  /// and previews), and asserts in debug so that is never an accident in the app.
  static MeetifyyThemeData of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_MeetifyyThemeScope>();
    assert(scope != null, 'No MeetifyyTheme above this widget.');
    return scope?.data ?? MeetifyyThemeData.light;
  }

  /// Like [of], but returns null when there is no theme (for optional reads).
  static MeetifyyThemeData? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MeetifyyThemeScope>()?.data;

  @override
  Widget build(BuildContext context) {
    return _MeetifyyThemeScope(
      data: data,
      child: DefaultTextStyle(
        style: data.text.base,
        child: IconTheme(
          data: IconThemeData(color: data.colors.iconBase, size: 24),
          child: child,
        ),
      ),
    );
  }
}

class _MeetifyyThemeScope extends InheritedWidget {
  const _MeetifyyThemeScope({required this.data, required super.child});

  final MeetifyyThemeData data;

  @override
  bool updateShouldNotify(_MeetifyyThemeScope oldWidget) => !identical(data, oldWidget.data);
}
