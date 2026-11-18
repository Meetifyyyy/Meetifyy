import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';
import '../core/theme/theme_reveal.dart';
import 'router/app_router.dart';
import 'update_gate.dart';

/// The largest system text scale the app follows (D-022). The scaler stays
/// non-linear (Android 14 grows small text more than large), only capped.
const double maxTextScale = 2.0;

/// The app root: router, theme, text scaling and system bars.
///
/// Built on `WidgetsApp`, not `MaterialApp` (D-018): the design system is its
/// own, and the Material library is deprecated in Flutter 3.50.
class MeetifyyApp extends ConsumerWidget {
  const MeetifyyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final preference = ref.watch(themeControllerProvider);
    return WidgetsApp.router(
      routerConfig: router,
      title: 'Meetifyy',
      color: MeetifyyColors.light.primary,
      debugShowCheckedModeBanner: false,
      // Text selection handles and the copy/paste toolbar (D-018) read
      // Material's strings; nothing else of Material is used.
      localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
      builder: (context, child) {
        final reveal = ref.read(themeRevealProvider);
        return MediaQuery.withClampedTextScaling(
          maxScaleFactor: maxTextScale,
          // The reveal snapshots everything below it and draws over it.
          child: ThemeRevealHost(
            child: ListenableBuilder(
              listenable: reveal,
              builder: (context, _) {
                // The device's setting is followed live while the user has not
                // chosen; a running reveal holds the theme it is revealing.
                final brightness =
                    reveal.displayedBrightness ?? preference.resolve(MediaQuery.platformBrightnessOf(context));
                final theme = MeetifyyThemeData.of(brightness);
                return MeetifyyTheme(
                  data: theme,
                  child: ScrollConfiguration(
                    behavior: const MeetifyyScrollBehavior(),
                    child: SystemBarsRegion(
                      dark: theme.isDark,
                      child: UpdateGate(child: child ?? const SizedBox.shrink()),
                    ),
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}
