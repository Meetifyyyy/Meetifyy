import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app/meetifyy_app.dart';
import '../core/config/app_config.dart';
import '../core/network/api_provider.dart';
import '../core/session/session_controller.dart';
import '../core/session/session_store.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';

/// Ordered start-up (mobile/docs/03-architecture.md §7), then `runApp`.
///
/// Before the first frame (the native splash holds until Flutter draws, D-038):
/// build config (a misconfigured build fails here, naming the bad keys); then,
/// in parallel, the stored theme (so the first frame matches the splash), the
/// installed version (User-Agent) and the stored session (local-first: a saved
/// account is signed in on its very first frame). After the first frame: the
/// launch refresh, in the foreground. Error reporting and the version gate
/// join this sequence as they are built.
Future<void> bootstrap() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment();
  final store = SecureSessionStore();
  final (preference, package, session) = await (
    const SystemThemeStore().read(),
    PackageInfo.fromPlatform(),
    readStoredSession(store),
  ).wait;
  await SystemBars.enableEdgeToEdge();
  SystemBars.applyInitial(preference.resolve(binding.platformDispatcher.platformBrightness));

  final container = ProviderContainer(
    overrides: [
      appConfigProvider.overrideWithValue(config),
      initialThemePreferenceProvider.overrideWithValue(preference),
      sessionStoreProvider.overrideWithValue(store),
      initialSessionProvider.overrideWithValue(session),
      userAgentProvider.overrideWithValue('Meetifyy/${package.version} (Linux; Android)'),
    ],
  );
  runApp(UncontrolledProviderScope(container: container, child: const MeetifyyApp()));

  binding.addPostFrameCallback((_) {
    // Fire-and-forget: the app is usable with the cached account meanwhile;
    // the controller applies whatever the refresh decides.
    unawaited(
      container.read(sessionControllerProvider.notifier).refreshOnLaunch().catchError((Object error) {
        debugPrint('Launch refresh failed: $error');
      }),
    );
  });
}
