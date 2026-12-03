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

  /// The server's push config once it said yes: it only changes with a
  /// deployment, so it is asked for once per session.
  bool _serverReady = false;

  /// The refresh in flight, shared by everyone who asks meanwhile.
  Future<PushState>? _refreshing;

  /// Bumped by every change to [PushState.preferences] made here and by every
  /// save that ends. An answer read before the latest one is stale and must
  /// not move a switch back.
  int _edits = 0;
  int _saving = 0;

  /// The latest tap on the master switch; only that one may move it back.
  int _taps = 0;

  Future<PushPermissionStatus>? _asking;

  /// On and off run one after the other, in the order they were tapped.
  Future<void> _switching = Future<void>.value();

  PushPlatform get _platform => ref.read(pushPlatformProvider);
  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  PushState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _lastRegisteredKey = null;
    _currentToken = null;
    _refreshing = null;
    _serverReady = false;
    _edits++;
    _taps++;
    // The session runs this on sign-out (it cannot read this controller).
    final tasks = ref.read(signOutTasksProvider);
    tasks.register('push', forgetThisDevice);
    ref.onDispose(() => tasks.unregister('push', forgetThisDevice));
    return const PushState();
  }

  /// Reads native config + server push config + OS permission + server prefs,
  /// all at once.
  Future<PushState> refreshStatus({bool loadPreferences = true}) {
    if (!loadPreferences) return _refresh(loadPreferences: false);
    final running = _refreshing;
    if (running != null) return running;
    late final Future<PushState> next;
    next = _refresh(loadPreferences: true).whenComplete(() {
      if (identical(_refreshing, next)) _refreshing = null;
    });
    return _refreshing = next;
  }

  Future<PushState> _refresh({required bool loadPreferences}) async {
    // Returned when disposed meanwhile: `state` cannot be read then.
    final started = state = state.copyWith(loading: true, transientError: false);
    final edits = _edits;
    final (dismissedFlag, configured) = await (
      ref.read(localFlagsProvider).readString(pushOptInDismissedFlag),
      _platform.isConfigured(),
    ).wait;
    if (!ref.mounted) return started;
    final dismissed = dismissedFlag == '1' || state.optInDismissed;

    PushState unavailable(PushUnavailableReason reason, {bool transient = false}) =>
        state = state.copyWith(
          available: false,
          unavailableReason: reason,
          permission: PushPermissionStatus.unsupported,
          loading: false,
          optInDismissed: dismissed,
          transientError: transient,
        );

    if (!configured) return unavailable(PushUnavailableReason.notConfigured);

    final wantPreferences =
        loadPreferences && ref.read(sessionStatusProvider) == SessionStatus.signedIn;
    final (android, permission, prefs) = await (
      _serverReady ? Future<bool?>.value(true) : _serverHasPush(),
      _platform.getPermissionStatus(),
      wantPreferences ? _readPreferences() : Future<PushPreferences?>.value(),
    ).wait;
    if (!ref.mounted) return started;
    if (android != true) {
      return unavailable(PushUnavailableReason.serverDisabled, transient: android == null);
    }
    _serverReady = true;

    final fresh = _saving == 0 && edits == _edits;
    return state = state.copyWith(
      available: true,
      clearUnavailableReason: true,
      permission: permission,
      preferences: fresh ? prefs : null,
      loading: false,
      optInDismissed: dismissed,
      transientError: wantPreferences && prefs == null,
    );
  }

  /// Null when the server could not be asked.
  Future<bool?> _serverHasPush() async {
    try {
      return (await _api.push.config()).android;
    } on ApiFailure {
      return null;
    }
  }

  Future<PushPreferences?> _readPreferences() async {
    try {
      return await _api.push.preferences();
    } on ApiFailure {
      return null;
    }
  }

  /// Runs [step] after the on/off steps already asked for.
  Future<T> _inTurn<T>(Future<T> Function() step) {
    final result = _switching.then((_) => step());
    _switching = result.then<void>((_) {}, onError: (Object _) {});
    return result;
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
      // Turned off, or another account signed in, while the token was fetched.
      if (!state.preferences.enabled || !_isUser(userId)) return;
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

  /// Requests OS notification permission, then turns the switch on at once
  /// and finishes behind it: channels, FCM token, server preference and device
  /// registration (`enablePush`). False when any of it failed.
  Future<bool> enablePush({bool silent = false}) async {
    final userId = ref.read(sessionControllerProvider).user?.id;
    if (userId == null || userId.isEmpty) return false;

    final status = state.available ? state : await refreshStatus();
    if (!ref.mounted || !status.available) return false;

    var perm = status.permission;
    if (perm == PushPermissionStatus.prompt) {
      // A second tap waits for the same system dialog.
      perm = await (_asking ??=
          _platform.requestPermission().whenComplete(() => _asking = null));
      if (!ref.mounted) return false;
      state = state.copyWith(permission: perm);
    }

    if (perm != PushPermissionStatus.granted) {
      if (!silent) {
        ref.read(toastsProvider).error('Notifications are blocked');
      }
      return false;
    }

    return _switchTo(
      true,
      () => _turnOn(userId),
      onError: silent ? null : 'Could not turn on notifications.',
    );
  }

  /// Turns the account's push notifications off at once, then saves it and
  /// unregisters this device. The FCM token is kept (nothing is sent to an
  /// unregistered device): deleting it made turning push back on wait for
  /// Google to issue a new one. Signing out still deletes it.
  Future<void> disablePush() => _switchTo(
        false,
        _turnOff,
        onError: 'Could not update notification settings.',
      );

  /// Moves the switch now and runs [work] behind it. Moves it back only when
  /// [work] fails and nobody has tapped since.
  Future<bool> _switchTo(
    bool on,
    Future<PushPreferences?> Function() work, {
    required String? onError,
  }) async {
    final before = state.preferences.enabled;
    final tap = ++_taps;
    final edit = ++_edits;
    _saving++;
    state = state.copyWith(preferences: state.preferences.copyWith(enabled: on));
    PushPreferences? saved;
    try {
      saved = await _inTurn(work);
    } on ApiFailure {
      saved = null;
    } finally {
      _saving--;
    }
    if (!ref.mounted) return false;
    final latest = edit == _edits;
    _edits++;
    if (saved != null) {
      if (latest) state = state.copyWith(preferences: saved);
      return true;
    }
    if (tap == _taps) {
      state = state.copyWith(preferences: state.preferences.copyWith(enabled: before));
      if (onError != null) ref.read(toastsProvider).error(onError);
      // Part of it may have been saved: show what the server has.
      unawaited(refreshStatus());
    }
    return false;
  }

  bool _isUser(String userId) => ref.read(sessionControllerProvider).user?.id == userId;

  Future<PushPreferences?> _turnOn(String userId) async {
    final (token, _) = await (_platform.getToken(), _platform.ensureChannels()).wait;
    if (!ref.mounted || token == null || token.isEmpty || !_isUser(userId)) return null;
    _currentToken = token;
    final results = await Future.wait<Object>([
      _api.push.updatePreferences(const {'enabled': true}),
      _api.push.registerDevice(token: token, appVersion: ref.read(appVersionProvider)),
    ]);
    if (!ref.mounted || !_isUser(userId)) return null;
    _lastRegisteredKey = '$userId|$token';
    return results.first as PushPreferences;
  }

  Future<PushPreferences?> _turnOff() async {
    final saved = await _api.push.updatePreferences(const {'enabled': false});
    _lastRegisteredKey = null;
    final token = _currentToken ?? await _platform.getToken();
    if (token != null && token.isNotEmpty) {
      try {
        await _api.push.unregisterDevice(token);
      } on ApiFailure {
        // Best effort: the account's switch is off, so nothing is sent.
      }
    }
    await _platform.clearDelivered();
    return saved;
  }

  /// Updates an individual push category optimistically.
  Future<void> setCategory(String key, bool enabled) async {
    void show(bool value) => state = state.copyWith(
          preferences: state.preferences.copyWith(
            categories: state.preferences.categories.withKey(key, value),
          ),
        );
    show(enabled);
    final edit = ++_edits;
    _saving++;
    try {
      final saved = await _api.push.updatePreferences({key: enabled});
      // A newer tap is already showing something this answer does not know.
      if (ref.mounted && edit == _edits) state = state.copyWith(preferences: saved);
    } on ApiFailure {
      if (!ref.mounted) return;
      show(!enabled);
      ref.read(toastsProvider).error('Could not update notification settings.');
    } finally {
      _saving--;
      _edits++;
    }
  }

  Future<void> dismissOptInCard() async {
    state = state.copyWith(optInDismissed: true);
    await ref.read(localFlagsProvider).writeString(pushOptInDismissedFlag, '1');
  }

  Future<void> openSystemSettings() => _platform.openSettings();

  /// Forgets this device on sign-out. The server drops its registration with
  /// the session.
  Future<void> forgetThisDevice() async {
    _lastRegisteredKey = null;
    _currentToken = null;
    await _platform.deleteToken();
    await _platform.clearDelivered();
  }
}
