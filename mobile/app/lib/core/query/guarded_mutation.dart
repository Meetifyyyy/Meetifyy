import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tracks the latest active mutation ID and synchronous toggle intent per
/// entity (`shared/utils/mutationRegistry.js`).
class MutationRegistry {
  MutationRegistry({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const staleIntentDuration = Duration(seconds: 15);

  final DateTime Function() _clock;
  final _activeMutations = <String, String>{};
  final _latestIntents = <String, ({bool value, DateTime ts})>{};
  int _seq = 0;

  /// Registers a new mutation intent for [entityKey] and returns a unique
  /// mutation token to pass to [clearIfLatest].
  String? register(String entityKey, [bool? intentState]) {
    if (entityKey.isEmpty) return null;
    final now = _clock();
    final id = '${now.millisecondsSinceEpoch}_${++_seq}';
    _activeMutations[entityKey] = id;
    if (intentState != null) {
      _latestIntents[entityKey] = (value: intentState, ts: now);
    }
    return id;
  }

  /// Returns the pending intent while it is active and fresh; otherwise
  /// returns [fallbackState].
  bool getLatestIntent(String entityKey, bool fallbackState) {
    if (entityKey.isEmpty || !_activeMutations.containsKey(entityKey)) {
      return fallbackState;
    }
    final entry = _latestIntents[entityKey];
    if (entry == null) return fallbackState;
    if (_clock().difference(entry.ts) > staleIntentDuration) {
      clear(entityKey);
      return fallbackState;
    }
    return entry.value;
  }

  /// Computes the next target state for a toggle by negating [getLatestIntent].
  bool getNextToggleIntent(String entityKey, bool currentPropState) =>
      !getLatestIntent(entityKey, currentPropState);

  bool isPending(String entityKey) {
    if (entityKey.isEmpty || !_activeMutations.containsKey(entityKey)) return false;
    final entry = _latestIntents[entityKey];
    if (entry != null && _clock().difference(entry.ts) > staleIntentDuration) {
      clear(entityKey);
      return false;
    }
    return true;
  }

  bool isLatest(String entityKey, String? mutationId) =>
      entityKey.isNotEmpty && mutationId != null && _activeMutations[entityKey] == mutationId;

  bool clearIfLatest(String entityKey, String? mutationId) {
    if (isLatest(entityKey, mutationId)) {
      clear(entityKey);
      return true;
    }
    return false;
  }

  void begin(String entityKey, [bool? intentState]) {
    register(entityKey, intentState);
  }

  void end(String entityKey) => clear(entityKey);

  void clear([String? entityKey]) {
    if (entityKey == null) {
      _activeMutations.clear();
      _latestIntents.clear();
      return;
    }
    _activeMutations.remove(entityKey);
    _latestIntents.remove(entityKey);
  }
}

final mutationRegistryProvider = Provider<MutationRegistry>((ref) => MutationRegistry());

/// Like/unlike state for posts and comments: instant on screen, ordered on the
/// server, and immune to out-of-order responses or realtime events
/// (`shared/utils/likeSync.js`).
@immutable
class LikeSnapshot {
  const LikeSnapshot({required this.liked, required this.count});

  final bool liked;
  final int count;

  @override
  bool operator ==(Object other) =>
      other is LikeSnapshot && other.liked == liked && other.count == count;

  @override
  int get hashCode => Object.hash(liked, count);
}

class LikeSyncResponse {
  const LikeSyncResponse({this.liked, this.likeCount, this.version});

  final bool? liked;
  final int? likeCount;
  final int? version;
}

class LikeSync {
  LikeSync({this.settleGrace = const Duration(seconds: 5)});

  static const int maxVersionMemory = 2000;

  final Duration settleGrace;
  final _entries = <String, _LikeEntry>{};
  final _versions = <String, int>{};

  void _rememberVersion(String key, int? version) {
    if (version == null) return;
    _versions.remove(key);
    _versions[key] = version;
    if (_versions.length > maxVersionMemory) {
      _versions.remove(_versions.keys.first);
    }
  }

  int _newestVersion(String key) => _versions[key] ?? 0;

  LikeSnapshot _shownOf(_LikeEntry entry) {
    final count =
        entry.serverCount + (entry.desired ? 1 : 0) - (entry.serverLiked ? 1 : 0);
    return LikeSnapshot(liked: entry.desired, count: count < 0 ? 0 : count);
  }

  void _publish(_LikeEntry entry) {
    entry.write?.call(_shownOf(entry));
  }

  void _settle(String key, _LikeEntry entry) {
    entry.graceTimer?.cancel();
    entry.graceTimer = Timer(settleGrace, () {
      if (identical(_entries[key], entry) &&
          !entry.inFlight &&
          entry.desired == entry.serverLiked) {
        _entries.remove(key);
      }
    });
  }

  bool _acceptServer(
    String key,
    _LikeEntry entry, {
    required bool liked,
    required int count,
    int? version,
  }) {
    if (version != null) {
      if (version < entry.serverVersion) return false;
      _rememberVersion(key, version);
    }
    entry
      ..serverLiked = liked
      ..serverCount = count < 0 ? 0 : count
      ..serverVersion = version ?? entry.serverVersion;
    return true;
  }

  void _pump(String key, _LikeEntry entry) {
    if (entry.inFlight) return;
    if (entry.desired == entry.serverLiked) {
      _settle(key, entry);
      return;
    }
    entry.graceTimer?.cancel();
    entry.inFlight = true;
    final target = entry.desired;
    final beforeLiked = entry.serverLiked;
    final beforeCount = entry.serverCount;

    unawaited(
      Future<LikeSyncResponse>.sync(() => entry.send!(target)).then(
        (res) {
          entry.inFlight = false;
          final liked = res.liked ?? target;
          final count = res.likeCount ??
              (beforeCount + (liked ? 1 : 0) - (beforeLiked ? 1 : 0));
          _acceptServer(key, entry, liked: liked, count: count, version: res.version);
          _publish(entry);
          _pump(key, entry);
        },
        onError: (Object err) {
          entry
            ..inFlight = false
            ..desired = entry.serverLiked;
          _publish(entry);
          _settle(key, entry);
          entry.onError?.call(err);
        },
      ),
    );
  }

  /// Flips the desired like state for [key] (`post:<id>` or `comment:<id>`),
  /// publishes the optimistic [LikeSnapshot] immediately, and serialises the
  /// server calls.
  LikeSnapshot toggleLike(
    String key,
    LikeSnapshot snapshot, {
    required Future<LikeSyncResponse> Function(bool liked) send,
    required void Function(LikeSnapshot shown) write,
    void Function(Object error)? onError,
  }) {
    final entry = _entries.putIfAbsent(
      key,
      () => _LikeEntry(
        serverLiked: snapshot.liked,
        serverCount: snapshot.count < 0 ? 0 : snapshot.count,
        serverVersion: _newestVersion(key),
        desired: snapshot.liked,
      ),
    );
    entry
      ..send = send
      ..write = write
      ..onError = onError
      ..desired = !entry.desired;
    _publish(entry);
    _pump(key, entry);
    return _shownOf(entry);
  }

  /// Returns the tracked [LikeSnapshot] while a toggle is pending or inside
  /// its settle grace window, otherwise [fallback].
  LikeSnapshot readLike(String key, LikeSnapshot fallback) {
    final entry = _entries[key];
    return entry != null ? _shownOf(entry) : fallback;
  }

  /// Applies a remote like change (realtime event). Returns the snapshot to
  /// write to caches, or `null` when stale.
  ({bool? liked, int count})? applyRemoteLike(
    String key, {
    required int count,
    int? version,
    bool? liked,
    bool byMe = false,
  }) {
    if (version != null && version <= _newestVersion(key)) return null;
    final entry = _entries[key];
    if (entry == null) {
      _rememberVersion(key, version);
      return (
        liked: byMe ? liked : null,
        count: count < 0 ? 0 : count,
      );
    }
    if (version == null) return null;
    _acceptServer(
      key,
      entry,
      liked: byMe && liked != null ? liked : entry.serverLiked,
      count: count,
      version: version,
    );
    if (byMe && !entry.inFlight && entry.desired != entry.serverLiked) {
      entry.desired = entry.serverLiked;
    }
    final shown = _shownOf(entry);
    if (!entry.inFlight) _settle(key, entry);
    return (liked: shown.liked, count: shown.count);
  }

  void reset() {
    for (final e in _entries.values) {
      e.graceTimer?.cancel();
    }
    _entries.clear();
    _versions.clear();
  }

  void clear() => reset();
}

class _LikeEntry {
  _LikeEntry({
    required this.serverLiked,
    required this.serverCount,
    required this.serverVersion,
    required this.desired,
  });

  bool serverLiked;
  int serverCount;
  int serverVersion;
  bool desired;
  bool inFlight = false;
  Timer? graceTimer;
  Future<LikeSyncResponse> Function(bool liked)? send;
  void Function(LikeSnapshot shown)? write;
  void Function(Object error)? onError;
}

final likeSyncProvider = Provider<LikeSync>((ref) {
  final sync = LikeSync();
  ref.onDispose(sync.reset);
  return sync;
});
