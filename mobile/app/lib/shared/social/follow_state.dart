import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../core/feedback/toasts.dart';
import '../../core/network/api_provider.dart';
import '../../core/network/connectivity.dart';
import '../../core/query/guarded_mutation.dart';
import '../../core/query/serial_toggle.dart';
import '../../core/session/session_controller.dart';
import 'profile_cache.dart';

/// Tri-state follow relationship (`shared/utils/followState.js`).
enum FollowStatus {
  notFollowing,
  following,
  requested;

  bool get isOn => this == following || this == requested;
}

@immutable
class _FollowEntry {
  const _FollowEntry({
    required this.status,
    required this.generatedAtMs,
  });

  final FollowStatus status;
  final int generatedAtMs;
}

/// Single authoritative client-side follow graph (`followState.js` +
/// `useFollowMutation.js`).
///
/// Resets automatically whenever the signed-in user changes or signs out.
final followGraphProvider =
    NotifierProvider<FollowGraphController, Map<String, FollowStatus>>(
  FollowGraphController.new,
);

/// Watches the follow status of [username], or null if unknown yet.
final followStatusProvider =
    Provider.family<FollowStatus?, String>((ref, username) {
  final key = username.trim().toLowerCase();
  if (key.isEmpty) return null;
  return ref.watch(followGraphProvider.select((m) => m[key]));
});

class FollowGraphController extends Notifier<Map<String, FollowStatus>> {
  final Map<String, _FollowEntry> _entries = <String, _FollowEntry>{};
  final Map<String, int> _accountWriteAt = <String, int>{};
  final Map<String, FollowStatus> _burstOrigin = <String, FollowStatus>{};
  final SerialToggles _serial = SerialToggles();

  MeetifyyApi get _api => ref.read(apiProvider);
  MutationRegistry get _registry => ref.read(mutationRegistryProvider);

  @override
  Map<String, FollowStatus> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _entries.clear();
    _accountWriteAt.clear();
    _burstOrigin.clear();
    return const <String, FollowStatus>{};
  }

  static String _norm(String username) => username.trim().toLowerCase();
  static String _entityKey(String key) => 'follow:$key';

  /// Seeds from a freshly fetched [UserProfile].
  void seedFromProfile(UserProfile profile, {int? generatedAtMs}) {
    final status = profile.isFollowing
        ? FollowStatus.following
        : (profile.followRequested
            ? FollowStatus.requested
            : FollowStatus.notFollowing);
    writeServerState(
      profile.username,
      status,
      generatedAtMs: generatedAtMs ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// Seeds from a list payload (followers/following/search/suggestions).
  /// Rows with `isFollowing == null` are skipped so missing fields never
  /// downgrade known state (`followState.js` `seedFollowStateFromList`).
  void seedFromList(List<UserListItem> users, {int? generatedAtMs}) {
    final ts = generatedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    for (final u in users) {
      if (u.username.isEmpty || u.isFollowing == null) continue;
      final status = u.isFollowing!
          ? FollowStatus.following
          : (u.followRequested
              ? FollowStatus.requested
              : FollowStatus.notFollowing);
      writeServerState(u.username, status, generatedAtMs: ts);
    }
  }

  /// Writes server-derived follow state unless a toggle is in flight or the
  /// user already modified this account more recently than [generatedAtMs].
  void writeServerState(
    String username,
    FollowStatus status, {
    int? generatedAtMs,
  }) {
    final key = _norm(username);
    if (key.isEmpty) return;
    if (_registry.isPending(_entityKey(key))) return;

    final changedAt = _accountWriteAt[key];
    if (changedAt != null) {
      final isProvablyNewer = generatedAtMs != null && generatedAtMs > changedAt;
      if (!isProvablyNewer) return;
    }

    final current = _entries[key];
    if (status == FollowStatus.notFollowing &&
        current?.status == FollowStatus.requested) {
      final isNewer =
          generatedAtMs != null && generatedAtMs > current!.generatedAtMs;
      if (!isNewer) return;
    }

    final ts = generatedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    if (current != null &&
        current.status == status &&
        current.generatedAtMs >= ts) {
      return;
    }
    _entries[key] = _FollowEntry(status: status, generatedAtMs: ts);
    if (state[key] != status) {
      state = {...state, key: status};
    }
  }

  /// Toggles follow/unfollow for [username] with instant optimistic UI and
  /// serialized per-account network writes (`useFollowMutation.js`).
  Future<void> toggle(String username, {required bool desiredOn}) async {
    final key = _norm(username);
    if (key.isEmpty) return;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }

    final entityKey = _entityKey(key);
    final currentStatus = state[key] ?? FollowStatus.notFollowing;
    if (!_registry.isPending(entityKey)) {
      _burstOrigin[key] = currentStatus;
    }

    final cachedTarget =
        ref.read(userProfileCacheProvider.notifier).getByUsername(key);
    final isPrivateTarget = cachedTarget?.isPrivate ?? false;
    final optimistic = desiredOn
        ? (isPrivateTarget ? FollowStatus.requested : FollowStatus.following)
        : FollowStatus.notFollowing;

    final mutationId = _registry.register(entityKey, desiredOn);
    _applyOptimistic(key, optimistic);

    _serial.request<FollowResult>(
      entityKey,
      desiredOn,
      ToggleIo<FollowResult>(
        send: (target) => target
            ? _api.users.follow(username)
            : _api.users.unfollow(username),
        onConfirmed: (target, result, isFinal) {
          if (!isFinal || !ref.mounted) return;
          _burstOrigin.remove(key);
          _registry.clearIfLatest(entityKey, mutationId);
          final serverStatus = _resolveServerStatus(target, result);
          if (state[key] != serverStatus) {
            _applyOptimistic(key, serverStatus);
          }
          if (result.followersCount != null) {
            ref.read(userProfileCacheProvider.notifier).patch(
                  key,
                  (p) => p.copyWith(
                    isFollowing: serverStatus == FollowStatus.following,
                    followRequested: serverStatus == FollowStatus.requested,
                    stats: (p.stats ?? const UserProfileStats()).copyWith(
                      followers: math.max(0, result.followersCount!),
                    ),
                  ),
                );
          }
          _confirm(key, serverStatus);
        },
        onFailed: (error, info) {
          if (!ref.mounted) return;
          _registry.clearIfLatest(entityKey, mutationId);
          final origin = _burstOrigin.remove(key) ?? FollowStatus.notFollowing;
          final held = info.confirmed
              ? (info.lastResponse != null
                  ? _resolveServerStatus(true, info.lastResponse!)
                  : (origin == FollowStatus.requested
                      ? FollowStatus.requested
                      : FollowStatus.following))
              : FollowStatus.notFollowing;
          if (state[key] != held) {
            _applyOptimistic(key, held);
          }
          ref.read(toastsProvider).error('Action failed');
        },
      ),
    );
  }

  FollowStatus _resolveServerStatus(bool targetOn, FollowResult res) {
    if (res.requested) return FollowStatus.requested;
    if (res.isFollowing != null) {
      return res.isFollowing!
          ? FollowStatus.following
          : FollowStatus.notFollowing;
    }
    return targetOn ? FollowStatus.following : FollowStatus.notFollowing;
  }

  void _confirm(String key, FollowStatus status) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _accountWriteAt[key] = now;
    _entries[key] = _FollowEntry(status: status, generatedAtMs: now);
    if (state[key] != status) {
      state = {...state, key: status};
    }
  }

  void _applyOptimistic(String key, FollowStatus next) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final previous = state[key] ?? FollowStatus.notFollowing;
    final wasFollowing = previous == FollowStatus.following;
    final isFollowing = next == FollowStatus.following;
    final isRequested = next == FollowStatus.requested;
    final delta = (isFollowing ? 1 : 0) - (wasFollowing ? 1 : 0);

    _accountWriteAt[key] = now;
    _entries[key] = _FollowEntry(status: next, generatedAtMs: now);
    state = {...state, key: next};

    // Patch target cached profile immediately.
    final profileCache = ref.read(userProfileCacheProvider.notifier);
    profileCache.patch(key, (p) {
      final currentFollowers = p.stats?.followers ?? 0;
      final nextFollowers = math.max(0, currentFollowers + delta);
      return p.copyWith(
        isFollowing: isFollowing,
        followRequested: isRequested,
        stats: (p.stats ?? const UserProfileStats())
            .copyWith(followers: nextFollowers),
      );
    });

    // Patch signed-in user's following count in both profile cache & session
    // (so AppDrawer and own profile stay in sync immediately).
    if (delta != 0) {
      final sessionUser = ref.read(sessionControllerProvider).user;
      if (sessionUser != null && sessionUser.username.isNotEmpty) {
        final ownKey = _norm(sessionUser.username);
        final nextFollowing = math.max(0, sessionUser.followingCount + delta);
        profileCache.patch(ownKey, (p) {
          final currentOwn = p.stats?.following ?? sessionUser.followingCount;
          return p.copyWith(
            stats: (p.stats ?? const UserProfileStats())
                .copyWith(following: math.max(0, currentOwn + delta)),
          );
        });
        unawaited(
          ref.read(sessionControllerProvider.notifier).patchProfile({
            'followingCount': nextFollowing,
          }),
        );
      }
    }
  }
}
