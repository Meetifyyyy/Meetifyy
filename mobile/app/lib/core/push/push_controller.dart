import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../feedback/toasts.dart';
import '../network/api_provider.dart';
import '../session/session_controller.dart';
import '../session/sign_out_tasks.dart';
import '../session/session_status.dart';
import '../storage/local_flags.dart';
import '../version/version_gate.dart';
import 'push_platform.dart';

const String pushFirstPromptDoneFlag = 'meetifyy:push-first-prompt-done';
const String pushOptInDismissedFlag = 'meetifyy:push-optin-dismissed';

enum PushUnavailableReason {
  notConfigured,
  serverDisabled,
}

@immutable
class PushState {
  const PushState({
    this.available = false,
    this.unavailableReason,
    this.permission = PushPermissionStatus.unsupported,
    this.preferences = const PushPreferences(),
    this.loading = false,
    this.syncing = false,
    this.optInDismissed = false,
    this.transientError = false,
  });

  final bool available;
  final PushUnavailableReason? unavailableReason;
  final PushPermissionStatus permission;
  final PushPreferences preferences;
  final bool loading;
  final bool syncing;
  final bool optInDismissed;
  final bool transientError;

  bool get shouldShowOptInCard =>
      available &&
      permission == PushPermissionStatus.prompt &&
      !preferences.enabled &&
      !optInDismissed;

  PushState copyWith({
    bool? available,
    PushUnavailableReason? unavailableReason,
    bool clearUnavailableReason = false,
    PushPermissionStatus? permission,
    PushPreferences? preferences,
    bool? loading,
    bool? syncing,
    bool? optInDismissed,
    bool? transientError,
  }) =>
      PushState(
        available: available ?? this.available,
        unavailableReason: clearUnavailableReason
            ? null
            : (unavailableReason ?? this.unavailableReason),
        permission: permission ?? this.permission,
        preferences: preferences ?? this.preferences,
        loading: loading ?? this.loading,
        syncing: syncing ?? this.syncing,
        optInDismissed: optInDismissed ?? this.optInDismissed,
        transientError: transientError ?? this.transientError,
      );
}

final pushControllerProvider =
    NotifierProvider<PushController, PushState>(PushController.new);

/// Manages native FCM availability, OS permission, account push preferences,
/// device token registration, and local sign-out cleanup (`pushRegistration.js`).
class PushController extends Notifier<PushState> {
  String? _lastRegisteredKey;
  String? _currentToken;

  PushPlatform get _platform => ref.read(pushPlatformProvider);
  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  PushState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _lastRegisteredKey = null;
    _currentToken = null;
    // The session runs this on sign-out (it cannot read this controller).
    final tasks = ref.read(signOutTasksProvider);
    Future<void> forget() => forgetThisDevice(server: false);
    tasks.register('push', forget);
    ref.onDispose(() => tasks.unregister('push', forget));
    return const PushState();
  }

  /// Reads native config + server push config + OS permission + server prefs.
  Future<PushState> refreshStatus({bool loadPreferences = true}) async {
    state = state.copyWith(loading: true, transientError: false);
    final flags = ref.read(localFlagsProvider);
    final dismissed =
        (await flags.readString(pushOptInDismissedFlag)) == '1';
    if (!ref.mounted) return state;

    final configured = await _platform.isConfigured();
    if (!ref.mounted) return state;
    if (!configured) {
      state = state.copyWith(
        available: false,
        unavailableReason: PushUnavailableReason.notConfigured,
        permission: PushPermissionStatus.unsupported,
        loading: false,
        optInDismissed: dismissed,
        transientError: false,
      );
      return state;
    }

    PushConfig config;
    try {
      config = await _api.push.config();
    } on ApiFailure {
      if (!ref.mounted) return state;
      state = state.copyWith(
        available: false,
        unavailableReason: PushUnavailableReason.serverDisabled,
        permission: PushPermissionStatus.unsupported,
        loading: false,
        optInDismissed: dismissed,
        transientError: true,
      );
      return state;
    }
    if (!ref.mounted) return state;

    if (!config.android) {
      state = state.copyWith(
        available: false,
        unavailableReason: PushUnavailableReason.serverDisabled,
        permission: PushPermissionStatus.unsupported,
        loading: false,
        optInDismissed: dismissed,
        transientError: false,
      );
      return state;
    }

    final permission = await _platform.getPermissionStatus();
    if (!ref.mounted) return state;

    var prefs = state.preferences;
    var prefsFailed = false;
    if (loadPreferences &&
        ref.read(sessionStatusProvider) == SessionStatus.signedIn) {
      try {
        prefs = await _api.push.preferences();
      } on ApiFailure {
        prefsFailed = true;
      }
    }
    if (!ref.mounted) return state;

    state = state.copyWith(
      available: true,
      clearUnavailableReason: true,
      permission: permission,
      preferences: prefs,
      loading: false,
      optInDismissed: dismissed,
      transientError: prefsFailed,
    );
    return state;
  }

  /// Syncs notification channels + token registration when OS permission is
  /// granted AND account preferences have push enabled (`syncIfEnabled`).
  Future<void> syncIfEnabled({String? forcedToken}) async {
    if (ref.read(sessionStatusProvider) != SessionStatus.signedIn) return;
    final userId = ref.read(sessionControllerProvider).user?.id;
    if (userId == null || userId.isEmpty) return;

    final status = await refreshStatus();
    if (!ref.mounted ||
        !status.available ||
        status.transientError ||
        status.permission != PushPermissionStatus.granted ||
        !status.preferences.enabled) {
      return;
    }

    state = state.copyWith(syncing: true);
    try {
      await _platform.ensureChannels();
      final token = (forcedToken != null && forcedToken.trim().isNotEmpty)
          ? forcedToken.trim()
          : await _platform.getToken();
      if (!ref.mounted || token == null || token.isEmpty) return;
      _currentToken = token;
      final dedupeKey = '$userId|$token';
      if (_lastRegisteredKey == dedupeKey) return;

      final appVersion = ref.read(appVersionProvider);
      await _api.push.registerDevice(token: token, appVersion: appVersion);
      if (!ref.mounted) return;
      _lastRegisteredKey = dedupeKey;
    } on ApiFailure {
      // Next launch or token refresh will retry.
    } finally {
      if (ref.mounted) state = state.copyWith(syncing: false);
    }
  }

  /// Prompts the user once per device (`1500 ms` after sign-in) if available,
  /// OS permission is still `'prompt'`, and server prefs are not yet enabled.
  Future<void> maybePromptFirstSignIn() async {
    if (ref.read(sessionStatusProvider) != SessionStatus.signedIn) return;
    final flags = ref.read(localFlagsProvider);
    if ((await flags.readString(pushFirstPromptDoneFlag)) == '1') return;
    if (!ref.mounted) return;

    final status = await refreshStatus();
    if (!ref.mounted || status.transientError) return;
    if (!status.available ||
        status.permission != PushPermissionStatus.prompt) {
      if (status.unavailableReason != PushUnavailableReason.notConfigured) {
        await flags.writeString(pushFirstPromptDoneFlag, '1');
      }
      return;
    }
    if (status.preferences.enabled) {
      await flags.writeString(pushFirstPromptDoneFlag, '1');
      return;
    }

    await flags.writeString(pushFirstPromptDoneFlag, '1');
    if (!ref.mounted) return;
    await enablePush(silent: true);
  }

  /// Requests OS notification permission, enables server preference, ensures
  /// channels, and registers the FCM token (`enablePush`).
  Future<bool> enablePush({bool silent = false}) async {
    final userId = ref.read(sessionControllerProvider).user?.id;
    if (userId == null || userId.isEmpty) return false;

    final status = state.available ? state : await refreshStatus();
    if (!ref.mounted || !status.available) return false;

    var perm = status.permission;
    if (perm == PushPermissionStatus.prompt) {
      perm = await _platform.requestPermission();
      if (!ref.mounted) return false;
      state = state.copyWith(permission: perm);
    }

    if (perm != PushPermissionStatus.granted) {
      if (!silent) {
        ref.read(toastsProvider).error('Notifications are blocked');
      }
      return false;
    }

    try {
      await _platform.ensureChannels();
      final token = await _platform.getToken();
      if (!ref.mounted) return false;
      if (token == null || token.isEmpty) {
        if (!silent) {
          ref.read(toastsProvider).error("Couldn't register this device for notifications.");
        }
        return false;
      }
      final updated =
          await _api.push.updatePreferences(const {'enabled': true});
      if (!ref.mounted) return false;
      state = state.copyWith(preferences: updated);
      _currentToken = token;
      await _api.push.registerDevice(
        token: token,
        appVersion: ref.read(appVersionProvider),
      );
      if (!ref.mounted) return false;
      _lastRegisteredKey = '$userId|$token';
      return true;
    } on ApiFailure {
      if (ref.mounted && !silent) {
        ref.read(toastsProvider).error('Could not turn on notifications.');
      }
      return false;
    }
  }

  /// Disables account push notifications and unregisters this device.
  Future<void> disablePush() async {
    final prev = state;
    state = state.copyWith(
      preferences: state.preferences.copyWith(enabled: false),
    );
    try {
      final updated =
          await _api.push.updatePreferences(const {'enabled': false});
      if (!ref.mounted) return;
      state = state.copyWith(preferences: updated);
      await forgetThisDevice(server: true);
    } on ApiFailure {
      if (!ref.mounted) return;
      state = prev;
      ref.read(toastsProvider).error('Could not update notification settings.');
    }
  }

  /// Updates an individual push category optimistically.
  Future<void> setCategory(String key, bool enabled) async {
    final prev = state.preferences;
    state = state.copyWith(
      preferences: prev.copyWith(
        categories: prev.categories.withKey(key, enabled),
      ),
    );
    try {
      final updated = await _api.push.updatePreferences({key: enabled});
      if (!ref.mounted) return;
      state = state.copyWith(preferences: updated);
    } on ApiFailure {
      if (!ref.mounted) return;
      state = state.copyWith(preferences: prev);
      ref.read(toastsProvider).error('Could not update notification settings.');
    }
  }

  Future<void> dismissOptInCard() async {
    state = state.copyWith(optInDismissed: true);
    await ref.read(localFlagsProvider).writeString(pushOptInDismissedFlag, '1');
  }

  Future<void> openSystemSettings() => _platform.openSettings();

  /// Removes device registration locally and (when [server] is true) on the
  /// backend before session revocation.
  Future<void> forgetThisDevice({required bool server}) async {
    var knownToken = _currentToken;
    _lastRegisteredKey = null;
    _currentToken = null;
    if (server && (knownToken == null || knownToken.isEmpty)) {
      if (await _platform.isConfigured()) {
        knownToken = await _platform.getToken();
      }
    }
    if (server && knownToken != null && knownToken.isNotEmpty) {
      try {
        await _api.push.unregisterDevice(knownToken);
      } on ApiFailure {
        // Best-effort unregistration.
      }
    }
    await _platform.deleteToken();
    await _platform.clearDelivered();
  }
}
