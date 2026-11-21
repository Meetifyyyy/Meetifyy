import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../config/app_config.dart';
import '../session/foreground_gate.dart';
import '../session/session_controller.dart';
import '../session/session_store.dart';
import 'api_error_hooks.dart';

/// `Meetifyy/<version> (Linux; Android)`: built by bootstrap from the
/// installed version. It must contain "Android": the Devices screen labels
/// the session "Meetifyy app on Android" from it.
final userAgentProvider = Provider<String>((ref) => 'Meetifyy (Linux; Android)');

final sessionStoreProvider = Provider<SessionStore>((ref) => SecureSessionStore());

final foregroundGateProvider = Provider<ForegroundGate>((ref) => ForegroundGate());

/// The API client (shared/api/apiClient.js), wired to the session: a refused
/// refresh signs out, rotation waits for the foreground.
final apiProvider = Provider<MeetifyyApi>((ref) {
  final config = ref.watch(appConfigProvider);
  final gate = ref.watch(foregroundGateProvider);
  final client = ApiClient(
    config: ApiConfig(
      baseUrl: config.apiUrl,
      userAgent: ref.watch(userAgentProvider),
      idempotencyKeys: config.idempotencyKeys,
    ),
    credentials: ref.watch(sessionStoreProvider),
    onSessionExpired: () => ref.read(sessionControllerProvider.notifier).sessionRefused(),
    onForbiddenCode: (code) => handleForbiddenCode(ref, code),
    beforeRotate: gate.wait,
  );
  return MeetifyyApi(client);
});

final supabaseAuthProvider = Provider<SupabaseAuthApi>((ref) {
  final config = ref.watch(appConfigProvider);
  return SupabaseAuthApi(baseUrl: config.supabaseUrl, anonKey: config.supabaseAnonKey);
});
