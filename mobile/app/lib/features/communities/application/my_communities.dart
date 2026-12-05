import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/guarded_mutation.dart';
import '../../../core/realtime/realtime_service.dart';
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
    final realtime = ref.watch(realtimeProvider);
    if (realtime != null) {
      final sub = realtime.events.listen(_onSocketEvent);
      ref.onDispose(() => unawaited(sub.cancel()));
    }
    unawaited(ref.read(appIdleProvider.future).then((_) => prime()));
    // The last session's answer, read from memory (loaded before the first
    // frame): the box paints at once, with no skeleton and nothing moving when
    // the answer arrives. Not fresh (`loadedAt` stays empty), so the idle fetch
    // below still asks the server and replaces it.
    final kept = ref.read(apiProvider).communities.keptMine();
    if (kept == null) return const MyCommunitiesState();
    return MyCommunitiesState(communities: kept, hasFetched: true);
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
    // A failure on screen stays up while it is retried: no skeleton between.
    if (state.loadedAt == null && state.communities.isEmpty && state.error == null) {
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

  /// Keeps the list as it is now for the next launch's first paint.
  void _remember() => ref.read(apiProvider).communities.rememberMine(state.communities);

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
      _remember();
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
      _remember();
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
      _remember();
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
    _remember();
  }

  /// Communities appearing or disappearing elsewhere (`useGlobalSocketSync`).
  /// Cheaper than the web, which refetches its lists on every such event: a
  /// new community refetches only for its creator (their other devices), and a
  /// deleted one is dropped in place.
  void _onSocketEvent(SocketEvent event) {
    if (!ref.mounted || event.name != 'domainEvent') return;
    final raw = event.data;
    if (raw is! Map) return;
    final data = raw['data'] is Map ? raw['data'] as Map : const <Object?, Object?>{};
    switch (raw['type']) {
      case 'community.created':
        final creatorId = data['creatorId']?.toString();
        final me = ref.read(sessionControllerProvider).user?.id;
        if (creatorId != null && creatorId.isNotEmpty && creatorId == me) {
          unawaited(refresh());
        }
      case 'community.deleted':
        final id = (data['communityId'] ?? data['id'])?.toString();
        if (id != null && id.isNotEmpty) removeCommunity(id);
    }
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
    _remember();
  }
}
