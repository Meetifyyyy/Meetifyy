import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../app/error_fallback.dart';
import '../app/meetifyy_app.dart';
import '../app/router/app_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart' show ResponseVault;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../shared/errors/error_screens.dart';
import '../core/config/app_config.dart';
import '../core/dev/dev_tools.dart';
import '../core/lifecycle/first_frame_gate.dart';
import '../core/lifecycle/frame_report.dart';
import '../core/lifecycle/launch_marks.dart';
import '../core/network/api_provider.dart';
import '../core/observability/error_reporting.dart';
import '../core/query/query_retry.dart';
import '../core/realtime/realtime_service.dart';
import '../core/session/session_controller.dart';
import '../core/session/session_store.dart';
import '../core/session/session_vault.dart';
import '../core/storage/app_directories.dart';
import '../core/storage/response_vault.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';
import '../core/updates/patch_updater.dart';
import '../core/version/version_gate.dart';

/// Ordered start-up (mobile/docs/03-architecture.md §7), then `runApp`.
///
/// Before the first frame (the native splash holds until Flutter draws, D-038):
/// build config (a misconfigured build fails here, naming the bad keys); then
/// one launch read of the stored theme (so the first frame matches the
/// splash), the stored session (local-first: a saved account is signed in on
/// its very first frame) and the installed version (User-Agent), decrypted
/// natively while the engine started and answered off the main thread. After the first frame: the
/// launch refresh, in the foreground. The first frame itself is held until the
/// first screen has its essentials (FirstFrameGate). The version gate checks
/// as the app starts (UpdateGate); realtime starts after the first frame.
///
/// Errors: every uncaught error is held from the first line and reported to
/// Sentry once it starts, after the first frame (ErrorReporting). A start-up
/// that fails shows the critical error screen instead of a frozen splash.
Future<void> bootstrap() async {
  LaunchMarks.start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  ErrorReporting.errorWidgetFor = errorFallback;
  ErrorReporting.installEarly();
  final gate = FirstFrameGate.hold(binding);
  try {
    await _start(binding, gate);
  } catch (error, stack) {
    // Named in the device log too: Sentry has not started yet at this point.
    debugPrint('Start-up failed: $error\n$stack');
    ErrorReporting.report(error, stack);
    runApp(const _CriticalErrorApp(onRetry: bootstrap));
    gate.firstBuildDone();
  }
}

/// The launch itself; any failure here lands on the critical error screen.
Future<void> _start(WidgetsBinding binding, FirstFrameGate gate) async {
  final config = AppConfig.fromEnvironment();
  // One call, answered off the main thread from values decrypted while the
  // engine started (SessionVault): theme, session, profile, version.
  final launch = await const SessionVault().launch();
  LaunchMarks.mark('launch-read');
  final preference = ThemePreference.fromWire(launch.theme);
  final store = SecureSessionStore(preloaded: launch);
  final session = await readStoredSession(store);
  LaunchMarks.mark('auth-decided');
  // Not awaited: a platform call answered on the main thread would hold the
  // first frame for as long as the activity is busy starting. The window is
  // already edge-to-edge from its theme; this keeps the mode as Flutter's.
  unawaited(SystemBars.enableEdgeToEdge());
  SystemBars.applyInitial(preference.resolve(binding.platformDispatcher.platformBrightness));
  final version = launch.version;

  // What the first screen paints from the last session (the account's joined
  // communities): read into memory now, beside the other launch reads, so the
  // first frame has it. A missing, stale or unreadable file is just skipped.
  final filesDir = launch.filesDir;
  late final ProviderContainer container;
  final vault = FileResponseVault(
    directory: () async => filesDir != null && filesDir.isNotEmpty ? Directory(filesDir) : getApplicationSupportDirectory(),
    ownerOf: () => container.read(sessionControllerProvider).user?.id,
  );
  final signedInId = session.user?.id;
  if (signedInId != null && filesDir != null && filesDir.isNotEmpty) {
    await vault.preload(signedInId, [ResponseVault.keyFor('/api/communities/mine', null)]);
  }
  LaunchMarks.mark('kept-answers-read');

  container = ProviderContainer(
    // The web's retry rule, not Riverpod's (which retries 4xx ten times).
    retry: queryRetry,
    overrides: [
      appConfigProvider.overrideWithValue(config),
      devToolsProvider.overrideWithValue(devToolsFor(config)),
      initialThemePreferenceProvider.overrideWithValue(preference),
      sessionStoreProvider.overrideWithValue(store),
      responseVaultProvider.overrideWithValue(vault),
      initialSessionProvider.overrideWithValue(session),
      if (version != null) userAgentProvider.overrideWithValue('Meetifyy/$version (Linux; Android)'),
      appVersionProvider.overrideWithValue(version),
      if (launch.cacheDir != null && launch.cacheDir!.isNotEmpty)
        appCacheDirectoryProvider.overrideWithValue(() async => Directory(launch.cacheDir!)),
      if (launch.filesDir != null && launch.filesDir!.isNotEmpty)
        appSupportDirectoryProvider.overrideWithValue(() async => Directory(launch.filesDir!)),
    ],
  );
  runApp(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));

  binding.addPostFrameCallback((_) {
    LaunchMarks.mark('surface');
    FrameReport.start(refreshRate: binding.platformDispatcher.views.first.display.refreshRate);
    gate.firstBuildDone();
    // Fire-and-forget: the app is usable with the cached account meanwhile;
    // the controller applies whatever the refresh decides.
    unawaited(
      container.read(sessionControllerProvider.notifier).refreshOnLaunch().catchError((Object error) {
        debugPrint('Launch refresh failed: $error');
      }),
    );
    // Realtime for as long as the app runs: connected while someone is signed
    // in, from after the first frame (the web loads it after the session too).
    container.listen(realtimeProvider, (_, _) {});
    // Silent code-push patches (D3): read the installed patch, tag Sentry,
    // download a newer one in the background. Applies on the next cold start.
    container.listen(patchUpdaterProvider, (_, _) {});
    // Error reporting, off the launch path (docs/OBSERVABILITY.md): the
    // signed-in account's id only, kept current.
    final setup = SentrySetup.decide(
      config,
      version: version,
      commit: const String.fromEnvironment('MEETIFYY_COMMIT'),
      off: (reason) => debugPrint('[sentry] off: $reason'),
    );
    if (setup != null) {
      unawaited(Future<void>.delayed(const Duration(seconds: 2), () async {
        ErrorReporting.currentPath = () => container.read(appRouterProvider).routerDelegate.currentConfiguration.uri.path;
        await ErrorReporting.start(setup);
        ErrorReporting.setUser(container.read(sessionControllerProvider).user?.id);
        container.listen(sessionControllerProvider.select((s) => s.user?.id), (_, id) => ErrorReporting.setUser(id));
      }));
    }
  });
}

/// The app when it could not start (CriticalErrorScreen.jsx): Try Again and
/// Go Home both start it again from the beginning.
class _CriticalErrorApp extends StatelessWidget {
  const _CriticalErrorApp({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final brightness = WidgetsBinding.instance.platformDispatcher.platformBrightness;
    return WidgetsApp(
      color: const Color(0xFF2563EB),
      debugShowCheckedModeBanner: false,
      builder: (context, _) => MeetifyyTheme(
        data: MeetifyyThemeData.of(brightness),
        child: CriticalErrorView(onRetry: () => unawaited(onRetry()), onHome: () => unawaited(onRetry())),
      ),
    );
  }
}

