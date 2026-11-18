import 'package:flutter/services.dart';

/// System bar styles.
///
/// The bars are transparent for the app's whole life and the page paints the
/// area under them (the Capacitor app's model, mobile/docs/01-inventory/
/// native-and-platform.md §3). The only per-screen choice is the icon
/// brightness. Contrast enforcement is off: the system must not add a scrim.
/// Verified on the I2208 (spike S1): with these values and the NormalTheme
/// window colours, both bars show the page colour.
abstract final class SystemOverlays {
  /// Icons readable on a dark ([dark] = true) or light page.
  static SystemUiOverlayStyle forBackground({required bool dark}) => dark ? onDark : onLight;

  /// Dark icons for a light page.
  static const onLight = SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.dark,
    statusBarBrightness: Brightness.light,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarDividerColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.dark,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  );

  /// Light icons for a dark page or imagery.
  static const onDark = SystemUiOverlayStyle(
    statusBarColor: Color(0x00000000),
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: Color(0x00000000),
    systemNavigationBarDividerColor: Color(0x00000000),
    systemNavigationBarIconBrightness: Brightness.light,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarContrastEnforced: false,
  );
}
