import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Edge-to-edge with transparent system bars for the app's whole life
/// (D-019, mobile/installSystemBars.js). The window themes already declare the
/// bars transparent, so the first frame is right before this runs.
abstract final class SystemBars {
  /// Draw under both bars. Called once by bootstrap.
  static Future<void> enableEdgeToEdge() => SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  /// Bar icons for a page in [brightness], applied before the first frame so
  /// the splash hand-over never shows the wrong icon colour.
  static void applyInitial(Brightness brightness) =>
      SystemChrome.setSystemUIOverlayStyle(SystemOverlays.forBackground(dark: brightness == Brightness.dark));
}

/// Sets the bar icon brightness for the screen under it (useSystemBars.js):
/// light icons when [dark] is true. Defaults to the theme's page brightness.
class SystemBarsRegion extends StatelessWidget {
  const SystemBarsRegion({super.key, this.dark, required this.child});

  final bool? dark;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = dark ?? context.meetifyy.isDark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemOverlays.forBackground(dark: isDark),
      child: child,
    );
  }
}
