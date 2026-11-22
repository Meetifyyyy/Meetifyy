import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/meetifyy_app.dart';
import '../core/config/app_config.dart';
import '../core/dev/dev_tools.dart';
import '../core/lifecycle/first_frame_gate.dart';
import '../core/lifecycle/frame_report.dart';
import '../core/lifecycle/launch_marks.dart';
import '../core/network/api_provider.dart';
import '../core/query/query_retry.dart';
import '../core/realtime/realtime_service.dart';
import '../core/session/session_controller.dart';
import '../core/session/session_store.dart';
import '../core/session/session_vault.dart';
import '../core/storage/app_directories.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';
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
/// as the app starts (UpdateGate); realtime starts after the first frame;
/// error reporting joins as it is built.
Future<void> bootstrap() async {
  LaunchMarks.start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final gate = FirstFrameGate.hold(binding);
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

  final container = ProviderContainer(
    // The web's retry rule, not Riverpod's (which retries 4xx ten times).
    retry: queryRetry,
    overrides: [
      appConfigProvider.overrideWithValue(config),
      devToolsProvider.overrideWithValue(devToolsFor(config)),
      initialThemePreferenceProvider.overrideWithValue(preference),
      sessionStoreProvider.overrideWithValue(store),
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
  });
}

