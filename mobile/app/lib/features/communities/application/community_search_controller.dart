import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import 'explore_communities_controller.dart';

class CommunitySearchState {
  const CommunitySearchState({
    this.query = '',
    this.debouncedQuery = '',
    this.results = const <CommunitySummary>[],
    this.loading = false,
    this.searching = false,
    this.showUpdating = false,
    this.loadingMore = false,
    this.hasMore = false,
    this.hasFetched = false,
    this.error,
  });

  final String query;
  final String debouncedQuery;
  final List<CommunitySummary> results;
  final bool loading;
  final bool searching;
  final bool showUpdating;
  final bool loadingMore;
  final bool hasMore;
  final bool hasFetched;
  final Object? error;

  bool get isSearching => debouncedQuery.trim().isNotEmpty;

  CommunitySearchState copyWith({
    String? query,
    String? debouncedQuery,
    List<CommunitySummary>? results,
    bool? loading,
    bool? searching,
    bool? showUpdating,
    bool? loadingMore,
    bool? hasMore,
    bool? hasFetched,
    Object? error,
    bool clearError = false,
  }) =>
      CommunitySearchState(
        query: query ?? this.query,
        debouncedQuery: debouncedQuery ?? this.debouncedQuery,
        results: results ?? this.results,
        loading: loading ?? this.loading,
        searching: searching ?? this.searching,
        showUpdating: showUpdating ?? this.showUpdating,
        loadingMore: loadingMore ?? this.loadingMore,
        hasMore: hasMore ?? this.hasMore,
        hasFetched: hasFetched ?? this.hasFetched,
        error: clearError ? null : (error ?? this.error),
      );
}

final communitySearchControllerProvider = NotifierProvider.autoDispose
    .family<CommunitySearchController, CommunitySearchState, String>(
  CommunitySearchController.new,
);

class CommunitySearchController extends Notifier<CommunitySearchState> {
  CommunitySearchController(this.initialQuery);

  final String initialQuery;
  Timer? _debounce;
  Timer? _updatingTimer;
  int _seq = 0;

  MeetifyyApi get _api => ref.read(apiProvider);

  @override
  CommunitySearchState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.onDispose(() {
      _debounce?.cancel();
      _updatingTimer?.cancel();
    });
    final trimmed = initialQuery.trim();
    if (trimmed.isNotEmpty) {
      unawaited(Future.microtask(() => _runSearch(trimmed, fresh: true)));
      return CommunitySearchState(
        query: initialQuery,
        debouncedQuery: trimmed,
        loading: true,
        searching: true,
      );
    }
    return const CommunitySearchState();
  }

  void onQueryChanged(String next) {
    _debounce?.cancel();
    final trimmed = next.trim();
    if (trimmed.isEmpty) {
      _seq++;
      _updatingTimer?.cancel();
      state = const CommunitySearchState();
      return;
    }
    state = state.copyWith(query: next, clearError: true);
    _debounce = Timer(const Duration(milliseconds: 250), () {
      if (!ref.mounted) return;
      unawaited(
        _runSearch(
          trimmed,
          fresh: !state.hasFetched && state.results.isEmpty,
        ),
      );
    });
  }

  void submit(String next) {
    _debounce?.cancel();
    final trimmed = next.trim();
    if (trimmed.isEmpty) {
      clear();
      return;
    }
    state = state.copyWith(query: next, clearError: true);
    unawaited(_runSearch(trimmed, fresh: state.results.isEmpty));
  }

  void clear() {
    _debounce?.cancel();
    _updatingTimer?.cancel();
    _seq++;
    state = const CommunitySearchState();
  }

  Future<void> retry() async {
    final trimmed = state.query.trim();
    if (trimmed.isEmpty) {
      ref.invalidate(communityRecommendationsProvider);
      await ref.read(exploreCommunitiesProvider.notifier).refresh();
      return;
    }
    await _runSearch(trimmed, fresh: true);
  }

  Future<void> _runSearch(String trimmed, {required bool fresh}) async {
    final token = ++_seq;
    _updatingTimer?.cancel();
    // A failure on screen stays up while it is retried: no skeleton between.
    final retrying = state.error != null && state.results.isEmpty && trimmed == state.debouncedQuery;
    state = state.copyWith(
      debouncedQuery: trimmed,
      loading: fresh && state.results.isEmpty && !retrying,
      searching: true,
      showUpdating: false,
      clearError: !retrying,
    );
    if (state.results.isNotEmpty) {
      _updatingTimer = Timer(const Duration(milliseconds: 300), () {
        if (!ref.mounted || token != _seq || !state.searching) return;
        state = state.copyWith(showUpdating: true);
      });
    }
    try {
      final list = await _api.communities.explore(
        limit: exploreCommunitiesPageSize,
        offset: 0,
        search: trimmed,
      );
      if (!ref.mounted || token != _seq) return;
      _updatingTimer?.cancel();
      state = state.copyWith(
        results: List.unmodifiable(list),
        loading: false,
        searching: false,
        showUpdating: false,
        loadingMore: false,
        hasMore: list.length >= exploreCommunitiesPageSize,
        hasFetched: true,
        clearError: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || token != _seq) return;
      _updatingTimer?.cancel();
      state = state.copyWith(
        results: const <CommunitySummary>[],
        loading: false,
        searching: false,
        showUpdating: false,
        loadingMore: false,
        hasMore: false,
        hasFetched: true,
        error: error,
      );
    }
  }

  Future<void> loadMore() async {
    if (!ref.mounted ||
        !state.isSearching ||
        state.loadingMore ||
        !state.hasMore ||
        state.loading) {
      return;
    }
    final q = state.debouncedQuery.trim();
    if (q.isEmpty) return;
    final token = _seq;
    state = state.copyWith(loadingMore: true);
    try {
      final page = await _api.communities.explore(
        limit: exploreCommunitiesPageSize,
        offset: state.results.length,
        search: q,
      );
      if (!ref.mounted || token != _seq) return;
      final seen = <String>{for (final c in state.results) c.id};
      final merged = <CommunitySummary>[
        ...state.results,
        for (final c in page)
          if (seen.add(c.id)) c,
      ];
      state = state.copyWith(
        results: List.unmodifiable(merged),
        loadingMore: false,
        hasMore: page.length >= exploreCommunitiesPageSize,
        hasFetched: true,
      );
    } on Object {
      if (!ref.mounted || token != _seq) return;
      state = state.copyWith(loadingMore: false);
    }
  }
}
