import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/meetifyy_app.dart';
import '../core/config/app_config.dart';
import '../core/system_ui/system_bars.dart';
import '../core/theme/theme_controller.dart';

/// Ordered start-up (mobile/docs/03-architecture.md §7), then `runApp`.
///
/// Done so far: bindings, build config (a misconfigured build fails here,
/// naming the bad keys), the stored theme (one platform-channel read, so the
/// first frame matches the native splash), edge-to-edge bars. The session,
/// error reporting and first-frame gate join this sequence as they are built.
Future<void> bootstrap() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final config = AppConfig.fromEnvironment();
  final preference = await const SystemThemeStore().read();
  await SystemBars.enableEdgeToEdge();
  SystemBars.applyInitial(preference.resolve(binding.platformDispatcher.platformBrightness));
  runApp(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(config),
        initialThemePreferenceProvider.overrideWithValue(preference),
      ],
      child: const MeetifyyApp(),
    ),
  );
}
