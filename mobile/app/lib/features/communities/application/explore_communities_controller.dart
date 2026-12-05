import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';

const int exploreCommunitiesPageSize = 30;

@immutable
class ExploreCommunitiesState {
  const ExploreCommunitiesState({
    this.communities = const <CommunitySummary>[],
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.hasFetched = false,
    this.loadedAt,
    this.error,
  });

  final List<CommunitySummary> communities;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final bool hasFetched;
  final DateTime? loadedAt;
  final Object? error;
}

final exploreCommunitiesProvider =
    NotifierProvider<ExploreCommunitiesController, ExploreCommunitiesState>(
  ExploreCommunitiesController.new,
);

class ExploreCommunitiesController extends Notifier<ExploreCommunitiesState> {
  static const Duration staleAfter = Duration(minutes: 1);
  Future<void>? _inFlight;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  ExploreCommunitiesState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.listen<bool>(onlineProvider, (prev, next) {
      if (prev == false &&
          next == true &&
          (state.communities.isEmpty || _isStale)) {
        unawaited(refresh());
      }
    });
    _inFlight = null;
    return const ExploreCommunitiesState();
  }

  bool get _isStale {
    final loaded = state.loadedAt;
    return loaded == null || DateTime.now().difference(loaded) >= staleAfter;
  }

  Future<void> ensureLoaded() {
    if (!ref.mounted) return Future.value();
    if (state.hasFetched && !_isStale) return Future.value();
    return _inFlight ??= _fetchFirstPage().whenComplete(() => _inFlight = null);
  }

  Future<void> refresh() {
    if (!ref.mounted) return Future.value();
    return _inFlight ??= _fetchFirstPage().whenComplete(() => _inFlight = null);
  }

  Future<void> _fetchFirstPage() async {
    // A failure on screen stays up while it is retried: no skeleton between.
    if (state.communities.isEmpty && state.error == null) {
      state = ExploreCommunitiesState(
        communities: state.communities,
        loading: true,
        hasMore: state.hasMore,
        hasFetched: state.hasFetched,
      );
    }
    try {
      final list = await _api.communities.explore(
        limit: exploreCommunitiesPageSize,
        offset: 0,
      );
      if (!ref.mounted) return;
      state = ExploreCommunitiesState(
        communities: List.unmodifiable(list),
        loading: false,
        loadingMore: false,
        hasMore: list.length >= exploreCommunitiesPageSize,
        hasFetched: true,
        loadedAt: DateTime.now(),
      );
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = ExploreCommunitiesState(
        communities: state.communities,
        loading: false,
        loadingMore: false,
        hasMore: state.hasMore,
        hasFetched: state.hasFetched,
        loadedAt: state.loadedAt,
        error: error,
      );
    }
  }

  Future<void> loadMore() async {
    if (!ref.mounted || state.loadingMore || !state.hasMore || state.loading) {
      return;
    }
    state = ExploreCommunitiesState(
      communities: state.communities,
      loading: false,
      loadingMore: true,
      hasMore: state.hasMore,
      hasFetched: state.hasFetched,
    );
    try {
      final page = await _api.communities.explore(
        limit: exploreCommunitiesPageSize,
        offset: state.communities.length,
      );
      if (!ref.mounted) return;
      final seen = <String>{for (final c in state.communities) c.id};
      final merged = <CommunitySummary>[
        ...state.communities,
        for (final c in page)
          if (seen.add(c.id)) c,
      ];
      state = ExploreCommunitiesState(
        communities: List.unmodifiable(merged),
        loading: false,
        loadingMore: false,
        hasMore: page.length >= exploreCommunitiesPageSize,
        hasFetched: true,
      );
    } on Object {
      if (!ref.mounted) return;
      state = ExploreCommunitiesState(
        communities: state.communities,
        loading: false,
        loadingMore: false,
        hasMore: state.hasMore,
        hasFetched: state.hasFetched,
      );
    }
  }

  void patchCommunity(String id, Map<String, Object?> patch) {
    final idx = state.communities.indexWhere((c) => c.id == id);
    if (idx < 0) return;
    final next = [...state.communities];
    next[idx] = next[idx].copyWithPatch(patch);
    state = ExploreCommunitiesState(
      communities: List.unmodifiable(next),
      loading: state.loading,
      loadingMore: state.loadingMore,
      hasMore: state.hasMore,
      hasFetched: state.hasFetched,
    );
  }

  void removeCommunity(String id) {
    if (!state.communities.any((c) => c.id == id)) return;
    state = ExploreCommunitiesState(
      communities: List.unmodifiable([
        for (final c in state.communities)
          if (c.id != id) c,
      ]),
      loading: state.loading,
      loadingMore: state.loadingMore,
      hasMore: state.hasMore,
      hasFetched: state.hasFetched,
    );
  }
}

final communityRecommendationsProvider =
    FutureProvider<List<CommunitySummary>>((ref) async {
  final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
  if (userId == null) return const <CommunitySummary>[];
  try {
    return await ref.read(apiProvider).communities.recommendations(limit: 20);
  } on Object {
    return const <CommunitySummary>[];
  }
});
