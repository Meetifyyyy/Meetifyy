import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' show DefaultMaterialLocalizations;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../core/dev/dev_tools.dart';
import '../core/feedback/toasts.dart';
import '../core/lifecycle/raster_warm_up.dart';
import '../core/network/connectivity.dart';
import '../core/system_ui/keyboard_motion.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';
import '../core/theme/theme_reveal.dart';
import '../features/instant_match/instant_match.dart';
import '../features/messages/messages.dart';
import '../shared/gates/gate_host.dart';
import '../shared/island/notification_island.dart';
import '../shared/share/share_sheet.dart';
import 'navigation/intent_router_host.dart';
import 'router/app_router.dart';
import 'sign_out_cover.dart';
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
    // The theme preference is read inside the builder, not here: watching it
    // here rebuilt WidgetsApp, its Router and every page on each switch.
    return WidgetsApp.router(
      routerConfig: router,
      title: 'Meetifyy',
      color: MeetifyyColors.light.primary,
      debugShowCheckedModeBanner: false,
      // Text selection handles and the copy/paste toolbar (D-018) read
      // Material's strings; nothing else of Material is used.
      localizationsDelegates: const [DefaultMaterialLocalizations.delegate, DefaultWidgetsLocalizations.delegate],
      // Touches that miss every control reach the nearest one whose 48 dp
      // touch area holds them (TouchTarget; P12 accessibility pass).
      builder: (context, child) => TouchTargetScope(
        child: KeyboardMotionHost(
          child: _LabTextScale(
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: maxTextScale,
              // The reveal snapshots everything below it and draws over it.
              child: ThemeRevealHost(
                child: _ThemedApp(child: RasterWarmUp(child: child ?? const SizedBox.shrink())),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Component Lab's text size over the whole app, sheets included (dev
/// builds only; nothing is set otherwise).
class _LabTextScale extends ConsumerWidget {
  const _LabTextScale({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scale = ref.watch(labTextScaleProvider);
    if (scale == null) return child;
    return MediaQuery.withClampedTextScaling(minScaleFactor: scale, maxScaleFactor: scale, child: child);
  }
}

/// The theme, chosen from the running reveal or the preference: the device's
/// setting is followed live while the user has not chosen; a running reveal
/// holds the theme it is revealing. Only this subtree rebuilds on a switch.
/// Toasts are drawn here, over the navigator (every page and sheet) and
/// inside the theme.
class _ThemedApp extends ConsumerWidget {
  const _ThemedApp({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reveal = ref.watch(themeRevealProvider);
    final preference = ref.watch(themeControllerProvider);
    final toasts = ref.watch(toastsProvider);
    final appChrome = IntentRouterHost(
      router: ref.read(appRouterProvider),
      child: Stack(
        children: [
          Positioned.fill(
            child: ToastHost(
              controller: toasts,
              child: OfflineNotice(
                child: UpdateGate(
                  child: GateHost(
                    navigatorKey: rootNavigatorKey,
                    router: ref.read(appRouterProvider),
                    child: InstantMatchHost(
                      router: ref.read(appRouterProvider),
                      child: BackdropCaptureScope(child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const NotificationIsland(),
          SignOutCover(router: ref.read(appRouterProvider)),
        ],
      ),
    );
    return ListenableBuilder(
      listenable: reveal,
      child: appChrome,
      builder: (context, appChrome) {
        final brightness = reveal.displayedBrightness ?? preference.resolve(MediaQuery.platformBrightnessOf(context));
        final theme = MeetifyyThemeData.of(brightness);
        return MeetifyyTheme(
          data: theme,
          child: ShareChatsSectionScope(
            builder: _buildShareChatsSection,
            child: ScrollConfiguration(
              behavior: const MeetifyyScrollBehavior(),
              child: SystemBarsRegion(
                dark: theme.isDark,
                child: appChrome!,
              ),
            ),
          ),
        );
      },
    );
  }
}

Widget _buildShareChatsSection({
  String? customText,
  Map<String, Object?>? customInviteData,
  Widget? idleFooter,
  String? emptySelectionNote,
  VoidCallback? onSent,
}) =>
    ShareSheetChatsSection(
      customText: customText,
      customInviteData: customInviteData,
      idleFooter: idleFooter,
      emptySelectionNote: emptySelectionNote,
      onSent: onSent,
    );

/// Announces connectivity transitions via [toastsProvider] (`OfflineNotice.jsx`):
/// silent on initial launch when online, `"You're offline"` on drop, and
/// `"Back online"` on reconnect.
class OfflineNotice extends ConsumerWidget {
  const OfflineNotice({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen<bool>(onlineProvider, (previous, online) {
      if (previous == null || previous == online) return;
      final toasts = ref.read(toastsProvider);
      if (!online) {
        toasts.notice(
          offlineMessage,
          duration: const Duration(milliseconds: 4500),
        );
      } else {
        toasts.success(
          'Back online',
          duration: const Duration(milliseconds: 2000),
        );
      }
    });
    return child;
  }
}
