import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../media/audio_playback.dart';
import '../media/voice_recorder.dart';
import '../network/api_provider.dart';
import '../network/saved_copies.dart';
import '../push/push_platform.dart';
import '../query/guarded_mutation.dart';
import '../query/query_snapshots.dart';
import '../storage/drafts_store.dart';
import '../storage/local_flags.dart';
import '../storage/messages_store.dart';
import '../storage/response_vault.dart';
import 'redirect_intent.dart';
import 'session_status.dart';
import 'session_store.dart';
import 'sign_out_flow.dart';
import 'sign_out_tasks.dart';
import 'verification_state.dart';

/// Who is signed in (AuthContext.jsx).
@immutable
class SessionState {
  const SessionState._(this.status, this.user, {this.fromCache = false});

  const SessionState.signedIn(CurrentUser user, {bool fromCache = false})
      : this._(SessionStatus.signedIn, user, fromCache: fromCache);

  static const signedOut = SessionState._(SessionStatus.signedOut, null);
  static const initializing = SessionState._(SessionStatus.initializing, null);

  final SessionStatus status;

  /// The signed-in user; null unless [status] is signed in.
  final CurrentUser? user;

  /// True when loaded from disk cache before `/api/auth/me` has answered.
  final bool fromCache;
}

/// The state decided by bootstrap from what is stored, before the first frame.
final initialSessionProvider = Provider<SessionState>((ref) => SessionState.signedOut);

/// The device's IANA time zone for the "new sign-in" email; null if unknown.
final timezoneProvider = Provider<Future<String?> Function()>((ref) => () async {
      try {
        return (await FlutterTimezone.getLocalTimezone()).identifier;
      } on PlatformException {
        return null;
      } on MissingPluginException {
        return null;
      }
    });

final sessionControllerProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// The session status the router guards read.
final sessionStatusProvider = Provider<SessionStatus>((ref) => ref.watch(sessionControllerProvider).status);

/// Owns sign-in state (mobile/docs/03-architecture.md §7).
///
/// - **Local-first launch:** a stored token pair and saved profile sign the
///   user in at once (bootstrap); [refreshOnLaunch] then replaces the saved
///   profile with the server's, renewing the session first if it has run out.
///   Offline keeps the cached account; a refusal signs out.
/// - **Login** stores the tokens (inside the API call) and the profile before
///   the state changes, so a kill right after never loses the session.
/// - **Logout** ends the session server-side when it can and always ends it
///   locally.
class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() => ref.watch(initialSessionProvider);

  MeetifyyApi get _api => ref.read(apiProvider);

  /// The launch refresh, after the first frame. A session that is still good
  /// is not renewed: each renewal is a moment a kill can interrupt. With a saved profile the user
  /// is already signed in; without one ([SessionState.initializing]) this
  /// decides.
  Future<void> refreshOnLaunch() async {
    final starting = state.status;
    if (starting == SessionStatus.signedOut) return;
    final stored = await ref.read(sessionStoreProvider).read();
    final usable = (stored?.isAccessUsable(DateTime.now()) ?? false) ||
        await _api.auth.refresh(includeProfile: true) == RefreshOutcome.renewed;
    if (usable) {
      try {
        final profile = await _api.auth.session();
        // Signed out while it was on its way.
        if (state.status == SessionStatus.signedOut) return;
        await _adopt(profile.user);
        return;
      } on ApiFailure {
        // Keep the cached account; the next request or launch tries again.
      }
    }
    // Expired already signed out (sessionRefused). Unavailable: a cached
    // account stays; an undecided launch with nothing to show signs out
    // locally but keeps the tokens for the next attempt.
    if (state.status == SessionStatus.initializing) state = SessionState.signedOut;
  }

  /// `POST /api/auth/login`. Throws the [ApiFailure] for the screen to show.
  Future<void> login({required String identifier, required String password}) async {
    final timezone = await ref.read(timezoneProvider)();
    final profile = await _api.auth.login(identifier: identifier, password: password, timezone: timezone);
    await _adopt(profile.user);
  }

  /// Sign-up's hand-over after the emailed code (AuthContext.jsx
  /// `verifySignupOtp`): the provider session becomes this app's session
  /// (`session/adopt`, authorised by the provider's own access token) and the
  /// person is signed in. Nothing signs in unless the adopt succeeded.
  Future<void> adoptSignup({required String refreshToken, required String bearer, String password = ''}) async {
    final profile = await _api.auth.adoptSession(refreshToken: refreshToken, bearer: bearer, password: password);
    await _adopt(profile.user);
  }

  /// The signed-in profile changed (the sign-up photo, a settings save).
  Future<void> profileUpdated(CurrentUser user) async {
    if (state.status != SessionStatus.signedIn) return;
    // A profile save answers without the introduction's status: keep it.
    final introduction = state.user?.json['introduction'];
    await _adopt(
      user.introduction == null && introduction != null && state.user?.id == user.id
          ? user.copyWithJson({'introduction': introduction})
          : user,
    );
  }

  /// Patches top-level fields on the signed-in profile and persists them.
  Future<void> patchProfile(Map<String, Object?> patch) async {
    final current = state.user;
    if (state.status != SessionStatus.signedIn || current == null) return;
    final patched = current.copyWithJson(patch);
    await ref.read(sessionStoreProvider).saveProfile(patched.json);
    // A patch fixes the fields it names, not the rest: a saved profile stays
    // "from cache" (unconfirmed) until the server's answer replaces it.
    state = SessionState.signedIn(patched, fromCache: state.fromCache);
  }

  /// Refetches the profile when this account is not (known to be) verified.
  /// A verification that finished while the socket was down (the app in the
  /// background, offline) sent its event to nobody; this catches it up on
  /// reconnect. Does nothing for a verified account, so it costs one request
  /// only for the people who could be behind.
  Future<void> refreshProfileIfNotVerified() async {
    if (state.status != SessionStatus.signedIn) return;
    if (verificationOfSession(state).isVerified) return;
    final userId = state.user?.id;
    try {
      final profile = await _api.auth.session();
      // Only into the session that asked: a sign-out or account switch while
      // the request was out must not get the earlier account's profile.
      if (state.status == SessionStatus.signedIn &&
          state.user?.id == userId &&
          profile.user.id == userId) {
        await _adopt(profile.user);
      }
    } on ApiFailure {
      // Best effort: the saved profile stays, and shows no verify box.
    }
  }

  bool _loggingOut = false;

  /// Signs out (AuthContext.jsx `logout`): the "Logging out" cover goes up
  /// ([SignOutFlow]), the server is told (waited for at most
  /// [SignOutFlow.serverWaitCap], so an offline or slow network never holds
  /// the cover), then this device is cleared: tokens, profile, caches, drafts,
  /// push registration, playback. The cover's host then opens /login.
  ///
  /// A second call while one is running does nothing (a double tap on
  /// Log Out sent two revocations).
  Future<void> logout() async {
    if (_loggingOut) return;
    _loggingOut = true;
    final flow = ref.read(signOutFlowProvider.notifier);
    try {
      await flow.begin();
      // Started before the clean-up, so it is built with the tokens in hand.
      final revocation = _api.auth.logout().then<void>(
        (_) {},
        // The server session lapses on its own; the device signs out anyway.
        onError: (Object _) {},
      );
      final capped = Completer<void>();
      final cap = Timer(SignOutFlow.serverWaitCap, capped.complete);
      await Future.any<void>([revocation, capped.future]);
      cap.cancel();
      await _resetLocal();
    } finally {
      _loggingOut = false;
      flow.cleared();
    }
  }

  /// The API refused the refresh token: the session is over (credentials
  /// are already cleared by the client).
  void sessionRefused() {
    // Fire-and-forget: called from inside the API client, which must not wait
    // on the reset it triggers. State flips synchronously below; the profile
    // removal only finishes the cleanup.
    state = SessionState.signedOut;
    unawaited(_resetLocal());
  }

  Future<void> _adopt(CurrentUser user) async {
    await ref.read(sessionStoreProvider).saveProfile(user.json);
    state = SessionState.signedIn(user);
  }

  Future<void> _resetLocal() async {
    final uid = state.user?.id;
    final store = ref.read(sessionStoreProvider);
    ref.read(redirectIntentProvider).clear();
    ref.read(likeSyncProvider).clear();
    ref.read(mutationRegistryProvider).clear();
    ref.invalidate(savedCopiesProvider);
    final flags = ref.read(localFlagsProvider);
    await Future.wait<void>([
      store.clear(),
      store.clearProfile(),
      ref.read(feedSnapshotStoreProvider).clear(),
      ref.read(responseVaultProvider).clearAll(),
      ref.read(draftsStoreProvider).clearAll(),
      ref.read(messagesLocalStoreProvider).clear(),
      ref.read(outboxStoreProvider).clearAll(),
      flags.remove('meetifyy_recent_searches'),
      flags.remove('meetifyy_saved_activities'),
      flags.remove('meetifyy_last_cover_pick'),
      flags.remove('read_invitations'),
      flags.remove('meetify_muted_communities'),
      flags.remove('meetifyy_muted_communities'),
      if (uid != null && uid.isNotEmpty) ...[
        flags.remove('meetifyy:confessions:has-profile:$uid'),
        flags.remove('meetifyy:confessions:deck-seen:$uid'),
      ],
      // Registered by PushController while it lives; reading that controller
      // from here would be a dependency cycle (it watches the session).
      (ref.read(signOutTasksProvider)['push'] ?? _clearUnmountedPushDevice)(),
      ref.read(audioPlaybackProvider.exists)
          ? ref.read(audioPlaybackProvider).stopAll()
          : Future<void>.value(),
      ref.read(videoMetadataProvider.exists)
          ? ref.read(videoMetadataProvider).clearCache()
          : Future<void>.value(),
    ]);
    // The clean-up awaits storage; the controller may be gone by then (a
    // disposed container), and a state write after that throws.
    if (ref.mounted) state = SessionState.signedOut;
  }

  Future<void> _clearUnmountedPushDevice() async {
    try {
      final push = ref.read(pushPlatformProvider);
      await Future.wait<void>([
        push.deleteToken(),
        push.clearDelivered(),
      ]);
    } on Object {
      // Uninitialized Flutter binding in pure VM tests.
    }
  }
}

/// What bootstrap knows from storage: signed in with the saved profile,
/// undecided (tokens without a profile), or signed out.
Future<SessionState> readStoredSession(SessionStore store) async {
  // Both keys in one round trip: each platform-channel call waits for the
  // Android main thread, which is busiest exactly now (start-up).
  final (tokens, profile) = await (store.read(), store.readProfile()).wait;
  if (tokens == null) {
    // A profile left without tokens (an interrupted sign-out) is removed.
    if (profile != null) await store.clearProfile();
    return SessionState.signedOut;
  }
  if (profile != null) {
    try {
      return SessionState.signedIn(CurrentUser.fromJson(profile), fromCache: true);
    } on FormatException {
      await store.clearProfile();
    }
  }
  return SessionState.initializing;
}
