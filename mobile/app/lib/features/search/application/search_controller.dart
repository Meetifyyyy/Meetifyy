import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../posts/posts.dart';

enum SearchResultKind { user, activity, community, post }

@immutable
sealed class SearchFeedEntry {
  const SearchFeedEntry(this.kind);
  final SearchResultKind kind;
}

final class SearchUserEntry extends SearchFeedEntry {
  const SearchUserEntry(this.user) : super(SearchResultKind.user);
  final SearchUserResult user;
}

final class SearchActivityEntry extends SearchFeedEntry {
  const SearchActivityEntry(this.activity) : super(SearchResultKind.activity);
  final SearchActivityResult activity;
}

final class SearchCommunityEntry extends SearchFeedEntry {
  const SearchCommunityEntry(this.community) : super(SearchResultKind.community);
  final SearchCommunityResult community;
}

final class SearchPostEntry extends SearchFeedEntry {
  const SearchPostEntry(this.post) : super(SearchResultKind.post);
  final Post post;
}

/// Quick filter chips on `/search` (`SearchResultsRoute.jsx` `QUICK_CHIPS`).
const List<({String id, String label})> searchFilterChips = [
  (id: 'all', label: 'All'),
  (id: 'people', label: 'People'),
  (id: 'activities', label: 'Activities'),
  (id: 'communities', label: 'Communities'),
  (id: 'posts', label: 'Posts'),
];

String normalizeSearchType(String? raw) => switch (raw?.trim()) {
      'people' || 'activities' || 'communities' || 'posts' => raw!.trim(),
      _ => 'all',
    };

class _CachedSearchBucket {
  const _CachedSearchBucket({
    required this.users,
    required this.communities,
    required this.posts,
    required this.activities,
    required this.nextCursor,
    required this.cachedAt,
  });

  final List<SearchUserResult> users;
  final List<SearchCommunityResult> communities;
  final List<Post> posts;
  final List<SearchActivityResult> activities;
  final String? nextCursor;
  final DateTime cachedAt;
}

@immutable
class GlobalSearchState {
  const GlobalSearchState({
    this.inputQuery = '',
    this.activeQuery = '',
    this.type = 'all',
    this.users = const <SearchUserResult>[],
    this.communities = const <SearchCommunityResult>[],
    this.posts = const <Post>[],
    this.activities = const <SearchActivityResult>[],
    this.nextCursor,
    this.loading = false,
    this.searching = false,
    this.showUpdating = false,
    this.loadingMore = false,
    this.error,
    this.hasFetched = false,
  });

  final String inputQuery;
  final String activeQuery;
  final String type;
  final List<SearchUserResult> users;
  final List<SearchCommunityResult> communities;
  final List<Post> posts;
  final List<SearchActivityResult> activities;
  final String? nextCursor;
  final bool loading;
  final bool searching;
  final bool showUpdating;
  final bool loadingMore;
  final Object? error;
  final bool hasFetched;

  bool get hasQuery => inputQuery.trim().isNotEmpty;
  bool get hasMore => nextCursor != null && nextCursor!.isNotEmpty;

  /// Interleaves `User → Activity → Community → Post` round-robin for `'all'`
  /// and filters by active chip (`SearchResultsRoute.jsx` `activeFeed`).
  List<SearchFeedEntry> get feedEntries {
    final maxLen = [
      users.length,
      activities.length,
      communities.length,
      posts.length,
    ].fold<int>(0, math.max);

    final interleaved = <SearchFeedEntry>[];
    for (var i = 0; i < maxLen; i++) {
      if (i < users.length) interleaved.add(SearchUserEntry(users[i]));
      if (i < activities.length) {
        interleaved.add(SearchActivityEntry(activities[i]));
      }
      if (i < communities.length) {
        interleaved.add(SearchCommunityEntry(communities[i]));
      }
      if (i < posts.length) interleaved.add(SearchPostEntry(posts[i]));
    }

    if (type == 'all') return List.unmodifiable(interleaved);
    return List.unmodifiable([
      for (final entry in interleaved)
        if ((type == 'people' && entry.kind == SearchResultKind.user) ||
            (type == 'activities' && entry.kind == SearchResultKind.activity) ||
            (type == 'communities' && entry.kind == SearchResultKind.community) ||
            (type == 'posts' && entry.kind == SearchResultKind.post))
          entry,
    ]);
  }

  GlobalSearchState copyWith({
    String? inputQuery,
    String? activeQuery,
    String? type,
    List<SearchUserResult>? users,
    List<SearchCommunityResult>? communities,
    List<Post>? posts,
    List<SearchActivityResult>? activities,
    String? nextCursor,
    bool clearNextCursor = false,
    bool? loading,
    bool? searching,
    bool? showUpdating,
    bool? loadingMore,
    Object? error,
    bool clearError = false,
    bool? hasFetched,
  }) =>
      GlobalSearchState(
        inputQuery: inputQuery ?? this.inputQuery,
        activeQuery: activeQuery ?? this.activeQuery,
        type: type ?? this.type,
        users: users ?? this.users,
        communities: communities ?? this.communities,
        posts: posts ?? this.posts,
        activities: activities ?? this.activities,
        nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
        loading: loading ?? this.loading,
        searching: searching ?? this.searching,
        showUpdating: showUpdating ?? this.showUpdating,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        hasFetched: hasFetched ?? this.hasFetched,
      );
}

final _searchCacheProvider =
    Provider<Map<(String query, String type), _CachedSearchBucket>>((ref) {
  ref.watch(sessionControllerProvider.select((s) => s.user?.id));
  return <(String, String), _CachedSearchBucket>{};
});

final globalSearchProvider = NotifierProvider.autoDispose
    .family<GlobalSearchController, GlobalSearchState, String>(
  GlobalSearchController.new,
);

/// Controls `/search`: `200 ms` debounce, Dio `CancelToken` cancellation of
/// superseded requests, `300 ms` delayed inline spinner, 5-minute memory cache
/// (`staleTime`), `keepPreviousData` during non-empty refinement, and cursor
/// pagination (`limit: 30`). Scoped per route instance via [scopeId].
class GlobalSearchController extends Notifier<GlobalSearchState> {
  GlobalSearchController(this.scopeId);

  final String scopeId;

  static const int pageSize = 30;
  static const Duration debounceDuration = Duration(milliseconds: 200);
  static const Duration delayedSpinnerDuration = Duration(milliseconds: 300);
  static const Duration staleDuration = Duration(minutes: 5);

  Timer? _debounce;
  Timer? _spinnerDelay;
  CancelToken? _inFlight;
  int _requestEpoch = 0;

  MeetifyyApi get _api => ref.read(apiProvider);
  Map<(String query, String type), _CachedSearchBucket> get _cache =>
      ref.read(_searchCacheProvider);

  @override
  GlobalSearchState build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    ref.listen<Set<String>>(deletedPostIdsProvider, (_, deletedIds) {
      if (deletedIds.isEmpty || state.posts.isEmpty) return;
      final remaining = [
        for (final p in state.posts)
          if (!deletedIds.contains(p.id)) p,
      ];
      if (remaining.length != state.posts.length) {
        state = state.copyWith(posts: List.unmodifiable(remaining));
      }
    });
    _debounce?.cancel();
    _spinnerDelay?.cancel();
    _inFlight?.cancel();
    ref.onDispose(() {
      _debounce?.cancel();
      _spinnerDelay?.cancel();
      _inFlight?.cancel();
    });
    return const GlobalSearchState(loading: true);
  }

  /// Syncs initial route params without dropping scroll if already loaded.
  void initRouteParams({required String query, required String type}) {
    final cleanQ = query.trim();
    final cleanType = normalizeSearchType(type);
    if (state.hasFetched &&
        state.activeQuery == cleanQ &&
        state.type == cleanType) {
      return;
    }
    state = state.copyWith(
      inputQuery: cleanQ,
      activeQuery: cleanQ,
      type: cleanType,
    );
    unawaited(_execute(cleanQ, cleanType));
  }

  /// Called on every keystroke (`200 ms` debounce, drops back to `'all'` type
  /// only when the trimmed query actually changes, matching `SearchResultsRoute.jsx`).
  void onQueryChanged(String value) {
    final trimmed = value.trim();
    final queryChanged = trimmed != state.activeQuery;
    state = state.copyWith(
      inputQuery: value,
      type: queryChanged ? 'all' : state.type,
    );
    _debounce?.cancel();
    if (!queryChanged && state.hasFetched) return;
    if (trimmed.length > 100) return;

    final nextType = queryChanged ? 'all' : state.type;
    _debounce = Timer(debounceDuration, () {
      if (!ref.mounted) return;
      unawaited(_execute(trimmed, nextType));
    });
  }

  /// Removes a deleted post from current search results & cached buckets.
  void removePost(String postId) {
    if (postId.isEmpty) return;
    final nextPosts = List<Post>.unmodifiable([
      for (final p in state.posts)
        if (p.id != postId) p,
    ]);
    if (nextPosts.length != state.posts.length) {
      state = state.copyWith(posts: nextPosts);
    }
    for (final entry in _cache.entries.toList()) {
      final filtered = entry.value.posts.where((p) => p.id != postId).toList();
      if (filtered.length != entry.value.posts.length) {
        _cache[entry.key] = _CachedSearchBucket(
          users: entry.value.users,
          communities: entry.value.communities,
          posts: List.unmodifiable(filtered),
          activities: entry.value.activities,
          nextCursor: entry.value.nextCursor,
          cachedAt: entry.value.cachedAt,
        );
      }
    }
  }

  /// Immediate query run (chip tap / clearing / submitting Enter).
  void setImmediateQuery(String value, {String? type}) {
    _debounce?.cancel();
    final trimmed = value.trim();
    final nextType =
        trimmed.isEmpty ? 'all' : normalizeSearchType(type ?? state.type);
    state = state.copyWith(inputQuery: value, type: nextType);
    if (trimmed.length > 100) return;
    unawaited(_execute(trimmed, nextType));
  }

  void setFilterType(String type) {
    final normalized = normalizeSearchType(type);
    if (state.type == normalized) return;
    _debounce?.cancel();
    state = state.copyWith(type: normalized);
    unawaited(_execute(state.inputQuery.trim(), normalized));
  }

  Future<void> retry() =>
      _execute(state.inputQuery.trim(), state.type, bypassCache: true);

  Future<void> _execute(
    String query,
    String type, {
    bool bypassCache = false,
  }) async {
    final key = (query, type);
    final cached = bypassCache ? null : _cache[key];
    if (cached != null &&
        DateTime.now().difference(cached.cachedAt) < staleDuration) {
      _spinnerDelay?.cancel();
      _inFlight?.cancel();
      final deletedIds = ref.read(deletedPostIdsProvider);
      final cachedPosts = List<Post>.unmodifiable([
        for (final p in cached.posts)
          if (!deletedIds.contains(p.id)) p,
      ]);
      if (cachedPosts.isNotEmpty) {
        ref.read(postCacheControllerProvider).putAll(cachedPosts);
      }
      state = state.copyWith(
        activeQuery: query,
        users: cached.users,
        communities: cached.communities,
        posts: cachedPosts,
        activities: cached.activities,
        nextCursor: cached.nextCursor,
        clearNextCursor: cached.nextCursor == null,
        loading: false,
        searching: false,
        showUpdating: false,
        clearError: true,
        hasFetched: true,
      );
      return;
    }

    _inFlight?.cancel();
    final cancel = CancelToken();
    _inFlight = cancel;
    final epoch = ++_requestEpoch;

    // `keepPreviousData: cleanQuery ? true : false`
    final keepPrevious = query.isNotEmpty && state.hasFetched;
    // Try Again on a failure on screen: the failure stays up until the answer.
    final retrying = bypassCache && state.error != null;
    _spinnerDelay?.cancel();
    if (!keepPrevious) {
      state = state.copyWith(
        activeQuery: query,
        users: const <SearchUserResult>[],
        communities: const <SearchCommunityResult>[],
        posts: const <Post>[],
        activities: const <SearchActivityResult>[],
        clearNextCursor: true,
        loading: !retrying,
        searching: true,
        showUpdating: false,
        clearError: !retrying,
      );
    } else {
      state = state.copyWith(
        activeQuery: query,
        loading: false,
        searching: true,
        showUpdating: false,
        clearError: !retrying,
      );
      _spinnerDelay = Timer(delayedSpinnerDuration, () {
        if (!ref.mounted || epoch != _requestEpoch) return;
        if (state.searching && !state.loading) {
          state = state.copyWith(showUpdating: true);
        }
      });
    }

    try {
      final page = await _api.search.globalSearch(
        query: query,
        type: type,
        limit: pageSize,
        cancelToken: cancel,
      );
      if (!ref.mounted || epoch != _requestEpoch || cancel.isCancelled) return;
      _spinnerDelay?.cancel();

      final filteredUsers = _filterSelf(page.users);
      final deletedIds = ref.read(deletedPostIdsProvider);
      final filteredPosts = List<Post>.unmodifiable([
        for (final p in page.posts)
          if (!deletedIds.contains(p.id)) p,
      ]);
      if (filteredPosts.isNotEmpty) {
        ref.read(postCacheControllerProvider).putAll(filteredPosts);
      }
      _cache[key] = _CachedSearchBucket(
        users: filteredUsers,
        communities: page.communities,
        posts: filteredPosts,
        activities: page.activities,
        nextCursor: page.nextCursor,
        cachedAt: DateTime.now(),
      );

      state = state.copyWith(
        activeQuery: query,
        users: filteredUsers,
        communities: page.communities,
        posts: filteredPosts,
        activities: page.activities,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        loading: false,
        searching: false,
        showUpdating: false,
        clearError: true,
        hasFetched: true,
      );
    } on ApiFailure catch (failure) {
      if (!ref.mounted || epoch != _requestEpoch || cancel.isCancelled) return;
      _spinnerDelay?.cancel();
      if (failure is CancelledFailure) return;
      state = state.copyWith(
        loading: false,
        searching: false,
        showUpdating: false,
        error: failure,
        hasFetched: true,
      );
    } on Object catch (error) {
      if (!ref.mounted || epoch != _requestEpoch || cancel.isCancelled) return;
      _spinnerDelay?.cancel();
      state = state.copyWith(
        loading: false,
        searching: false,
        showUpdating: false,
        error: error,
        hasFetched: true,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore || state.loading) return;
    final query = state.activeQuery;
    final type = state.type;
    final cursor = state.nextCursor;
    state = state.copyWith(loadingMore: true);

    try {
      final page = await _api.search.globalSearch(
        query: query,
        type: type,
        limit: pageSize,
        cursor: cursor,
      );
      if (!ref.mounted ||
          state.activeQuery != query ||
          state.type != type) {
        return;
      }

      final deletedIds = ref.read(deletedPostIdsProvider);
      final freshPosts = [
        for (final p in page.posts)
          if (!deletedIds.contains(p.id)) p,
      ];
      if (freshPosts.isNotEmpty) {
        ref.read(postCacheControllerProvider).putAll(freshPosts);
      }

      final seenPosts = {for (final p in state.posts) p.id};
      final mergedPosts = List<Post>.unmodifiable([
        ...state.posts,
        for (final p in freshPosts)
          if (seenPosts.add(p.id)) p,
      ]);

      final seenActivities = {for (final a in state.activities) a.id};
      final mergedActivities = List<SearchActivityResult>.unmodifiable([
        ...state.activities,
        for (final a in page.activities)
          if (seenActivities.add(a.id)) a,
      ]);

      _cache[(query, type)] = _CachedSearchBucket(
        users: state.users,
        communities: state.communities,
        posts: mergedPosts,
        activities: mergedActivities,
        nextCursor: page.nextCursor,
        cachedAt: DateTime.now(),
      );

      state = state.copyWith(
        posts: mergedPosts,
        activities: mergedActivities,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMore: false);
    }
  }

  List<SearchUserResult> _filterSelf(List<SearchUserResult> raw) {
    final self = ref.read(sessionControllerProvider).user;
    if (self == null) return raw;
    return List.unmodifiable([
      for (final u in raw)
        if (u.id != self.id &&
            (self.username.isEmpty || u.username != self.username))
          u,
    ]);
  }
}
