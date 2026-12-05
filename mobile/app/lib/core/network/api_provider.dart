import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../storage/local_flags.dart';
import 'connectivity.dart';
import '../storage/response_vault.dart';
import '../config/app_config.dart';
import '../session/foreground_gate.dart';
import '../session/session_controller.dart';
import '../session/session_store.dart';
import '../session/session_vault.dart';
import 'api_error_hooks.dart';
import 'saved_copies.dart';
import '../feedback/toasts.dart';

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
    ),
    credentials: ref.watch(sessionStoreProvider),
    onSessionExpired: () => ref.read(sessionControllerProvider.notifier).sessionRefused(),
    onForbiddenCode: (code) => handleForbiddenCode(ref, code),
    beforeRotate: gate.wait,
    prove: const SessionVault().prove,
    vault: ref.watch(responseVaultProvider),
    onConnectionFailure: () {
      final toasts = ref.read(toastsProvider);
      if (ref.mounted && toasts is AppToasts) toasts.connectionFailed(deviceOffline: !ref.read(onlineProvider));
    },
    onAnswer: (path, {required saved}) {
      // Answers can land after the provider is gone (sign-out, tests).
      if (ref.mounted) ref.read(savedCopiesProvider.notifier).answered(path, saved: saved);
    },
  );
  unawaited(_rememberDeletions(client.gone, ref.watch(localFlagsProvider)));
  return MeetifyyApi(client);
});

/// Keeps the ids of what was deleted on this device across restarts: a chat
/// saved on disk can still hold a copy of a deleted post.
Future<void> _rememberDeletions(GoneContent gone, LocalFlagsStore flags) async {
  const key = 'deleted_here';
  const max = 200;
  final ids = <String>[];
  Future<void> save() async {
    try {
      await flags.writeString(key, ids.join(','));
    } on Object {
      // Best effort: the server's answer hides it too.
    }
  }

  gone.onDeletedHere = (id) {
    ids
      ..remove(id)
      ..add(id);
    if (ids.length > max) ids.removeAt(0);
    unawaited(save());
  };
  try {
    final saved = (await flags.readString(key) ?? '').split(',').where((id) => id.isNotEmpty);
    ids.insertAll(0, saved);
    saved.forEach(gone.add);
  } on Object {
    // As above.
  }
}

final supabaseAuthProvider = Provider<SupabaseAuthApi>((ref) {
  final config = ref.watch(appConfigProvider);
  return SupabaseAuthApi(baseUrl: config.supabaseUrl, anonKey: config.supabaseAnonKey);
});
