import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app/meetifyy_app.dart';
import '../core/config/app_config.dart';
import '../core/lifecycle/first_frame_gate.dart';
import '../core/lifecycle/frame_report.dart';
import '../core/lifecycle/launch_marks.dart';
import '../core/network/api_provider.dart';
import '../core/realtime/realtime_service.dart';
import '../core/session/session_controller.dart';
import '../core/session/session_store.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';
import '../core/version/version_gate.dart';

/// Ordered start-up (mobile/docs/03-architecture.md §7), then `runApp`.
///
/// Before the first frame (the native splash holds until Flutter draws, D-038):
/// build config (a misconfigured build fails here, naming the bad keys); then,
/// in parallel, the stored theme (so the first frame matches the splash), the
/// installed version (User-Agent) and the stored session (local-first: a saved
/// account is signed in on its very first frame). After the first frame: the
/// launch refresh, in the foreground. The first frame itself is held until the
/// first screen has its essentials (FirstFrameGate). The version gate checks
/// as the app starts (UpdateGate); realtime starts after the first frame;
/// error reporting joins as it is built.
Future<void> bootstrap() async {
  LaunchMarks.start();
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final gate = FirstFrameGate.hold(binding);
  final config = AppConfig.fromEnvironment();
  final store = SecureSessionStore();
  final (preference, package, session) = await (
    _marked('theme-read', const SystemThemeStore().read()),
    _marked('package-read', PackageInfo.fromPlatform()),
    _marked('session-read', readStoredSession(store)),
  ).wait;
  LaunchMarks.mark('auth-decided');
  await SystemBars.enableEdgeToEdge();
  SystemBars.applyInitial(preference.resolve(binding.platformDispatcher.platformBrightness));

  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(config),
      initialThemePreferenceProvider.overrideWithValue(preference),
      sessionStoreProvider.overrideWithValue(store),
      initialSessionProvider.overrideWithValue(session),
      userAgentProvider.overrideWithValue('Meetifyy/${package.version} (Linux; Android)'),
      appVersionProvider.overrideWithValue(package.version),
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

/// [future], with a start-up mark when it completes.
Future<T> _marked<T>(String name, Future<T> future) => future.whenComplete(() => LaunchMarks.mark(name));
