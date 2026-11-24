import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/guarded_mutation.dart';
import '../../../core/session/session_controller.dart';

/// The communities the user has joined (`useMyCommunities`): fetched once the
/// app is idle, or sooner when the drawer's box / `/communities` screen mounts
/// ([prime]); fresh for two minutes, after which [prime] fetches again.
@immutable
class MyCommunitiesState {
  const MyCommunitiesState({
    this.communities = const [],
    this.loading = false,
    this.loadedAt,
    this.hasFetched = false,
    this.error,
  });

  final List<CommunitySummary> communities;

  /// True during the initial load when nothing cached is at hand yet.
  final bool loading;
  final DateTime? loadedAt;
  final bool hasFetched;
  final Object? error;
}

final myCommunitiesProvider =
    NotifierProvider<MyCommunities, MyCommunitiesState>(MyCommunities.new);

class MyCommunities extends Notifier<MyCommunitiesState> {
  static const staleAfter = Duration(minutes: 2);

  Future<void>? _inFlight;

  @override
  MyCommunitiesState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false &&
          next == true &&
          ref.read(sessionControllerProvider).user != null) {
        unawaited(refresh());
      }
    });
    _inFlight = null;
    if (userId == null) return const MyCommunitiesState();
    unawaited(ref.read(appIdleProvider.future).then((_) => prime()));
    return const MyCommunitiesState();
  }

  /// Fetches unless a fresh answer is at hand or one is on its way.
  Future<void> prime() {
    if (!ref.mounted) return Future.value();
    final loadedAt = state.loadedAt;
    if (loadedAt != null &&
        DateTime.now().difference(loadedAt) < staleAfter) {
      return Future.value();
    }
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  /// Forces a refetch (used on pull-to-refresh or Retry) without discarding
  /// existing cached items while the request is in flight.
  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    return _inFlight ??= _fetch().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetch() async {
    if (state.loadedAt == null && state.communities.isEmpty) {
      state = MyCommunitiesState(
        communities: state.communities,
        loading: true,
        hasFetched: state.hasFetched,
      );
    }
    try {
      final list = await ref.read(apiProvider).communities.mine();
      if (!ref.mounted) return;
      final registry = ref.read(mutationRegistryProvider);
      state = MyCommunitiesState(
        communities: List.unmodifiable([
          for (final c in list)
            if (registry.getLatestIntent('joinCommunity:${c.id}', c.isJoined)) c,
        ]),
        loading: false,
        loadedAt: DateTime.now(),
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = MyCommunitiesState(
        communities: state.communities,
        loading: false,
        loadedAt: state.loadedAt,
        hasFetched: state.hasFetched,
        error: error,
      );
    }
  }

  void applyJoinLeave(
    String id, {
    required bool joined,
    int? memberCount,
    CommunitySummary? seed,
  }) {
    final current = state.communities;
    if (!joined) {
      final next = [
        for (final c in current)
          if (c.id != id) c,
      ];
      state = MyCommunitiesState(
        communities: List.unmodifiable(next),
        loading: state.loading,
        loadedAt: state.loadedAt,
        hasFetched: state.hasFetched,
      );
      return;
    }

    final idx = current.indexWhere((c) => c.id == id);
    if (idx >= 0) {
      final next = [...current];
      next[idx] = next[idx].copyWithPatch({
        'isJoined': true,
        'memberCount': ?memberCount,
      });
      state = MyCommunitiesState(
        communities: List.unmodifiable(next),
        loading: state.loading,
        loadedAt: state.loadedAt,
        hasFetched: state.hasFetched,
      );
      return;
    }

    if (seed != null) {
      final added = seed.copyWithPatch({
        'isJoined': true,
        'hasPendingRequest': false,
        'memberCount': memberCount ?? seed.memberCount + 1,
      });
      state = MyCommunitiesState(
        communities: List.unmodifiable([added, ...current]),
        loading: state.loading,
        loadedAt: state.loadedAt,
        hasFetched: state.hasFetched,
      );
    }
  }

  void patchCommunity(String id, Map<String, Object?> patch) {
    final idx = state.communities.indexWhere((c) => c.id == id);
    if (idx < 0) return;
    final next = [...state.communities];
    next[idx] = next[idx].copyWithPatch(patch);
    state = MyCommunitiesState(
      communities: List.unmodifiable(next),
      loading: state.loading,
      loadedAt: state.loadedAt,
      hasFetched: state.hasFetched,
    );
  }

  void removeCommunity(String id) {
    if (!state.communities.any((c) => c.id == id)) return;
    state = MyCommunitiesState(
      communities: List.unmodifiable([
        for (final c in state.communities)
          if (c.id != id) c,
      ]),
      loading: state.loading,
      loadedAt: state.loadedAt,
      hasFetched: state.hasFetched,
    );
  }
}
