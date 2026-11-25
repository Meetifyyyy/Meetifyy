import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/query/query_snapshots.dart';
import '../../../core/query/entity_cache.dart';
import '../../../core/session/session_controller.dart';
import '../../posts/posts.dart';
import 'feed_scroll_memory.dart';

@immutable
class HomeFeedState {
  const HomeFeedState({
    this.postIds = const <String>[],
    this.nextCursor,
    this.hasMore = false,
    this.loading = true,
    this.refreshing = false,
    this.loadingMore = false,
    this.loadingMoreQuietly = false,
    this.fromSnapshot = false,
    this.error,
    this.loadMoreError,
  });

  final List<String> postIds;
  final String? nextCursor;
  final bool hasMore;
  final bool loading;
  final bool refreshing;
  final bool loadingMore;

  /// The next page is loading to fill a list too short to scroll: no spinner
  /// under the posts for it (only a scroll to the end shows one).
  final bool loadingMoreQuietly;
  final bool fromSnapshot;
  final Object? error;
  final Object? loadMoreError;

  HomeFeedState copyWith({
    List<String>? postIds,
    String? nextCursor,
    bool clearCursor = false,
    bool? hasMore,
    bool? loading,
    bool? refreshing,
    bool? loadingMore,
    bool? loadingMoreQuietly,
    bool? fromSnapshot,
    Object? error,
    bool clearError = false,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
  }) {
    return HomeFeedState(
      postIds: postIds ?? this.postIds,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      hasMore: hasMore ?? this.hasMore,
      loading: loading ?? this.loading,
      refreshing: refreshing ?? this.refreshing,
      loadingMore: loadingMore ?? this.loadingMore,
      loadingMoreQuietly: loadingMoreQuietly ?? this.loadingMoreQuietly,
      fromSnapshot: fromSnapshot ?? this.fromSnapshot,
      error: clearError ? null : (error ?? this.error),
      loadMoreError:
          clearLoadMoreError ? null : (loadMoreError ?? this.loadMoreError),
    );
  }
}

final homeFeedProvider =
    NotifierProvider<HomeFeedController, HomeFeedState>(HomeFeedController.new);

class HomeFeedController extends Notifier<HomeFeedState> {
  static const int pageSize = 10;

  /// A saved first page younger than this is not reordered at launch
  /// (feedQuery.js `FEED_STALE_MS`).
  static const Duration savedCopyFreshFor = Duration(seconds: 60);

  /// Scrolled further than this when the launch fetch lands, the person keeps
  /// the order they are reading (`FEED_HEAD_REFRESH_MAX_Y`).
  static const double keepPlaceBelow = 600;

  /// Most requests one refresh makes to fill its first page (see [_firstPages]).
  static const int maxFillRequests = 3;
  int _generation = 0;

  MeetifyyApi get _api => ref.read(apiProvider);
  PostCacheController get _cache => ref.read(postCacheControllerProvider);
  FeedSnapshotStore get _snapshots => ref.read(feedSnapshotStoreProvider);
  String? get _userId => ref.read(sessionControllerProvider).user?.id;

  @override
  HomeFeedState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _generation++;
    // Every post the feed lists stays in the cache while it is listed.
    final retained = EntityRetainer<String>(ref, postEntityProvider.call);
    listenSelf((_, next) => retained.hold(next.postIds));

    ref.listen<List<String>>(newlyCreatedPostsProvider, (_, createdIds) {
      if (createdIds.isEmpty) return;
      final deleted = ref.read(deletedPostIdsProvider);
      final currentIds = state.postIds;
      final merged = <String>[
        for (final id in createdIds)
          if (!deleted.contains(id)) id,
        for (final id in currentIds)
          if (!createdIds.contains(id) && !deleted.contains(id)) id,
      ];
      state = state.copyWith(postIds: merged);
    });

    ref.listen<Set<String>>(deletedPostIdsProvider, (_, deletedIds) {
      if (deletedIds.isEmpty) return;
      if (state.postIds.any(deletedIds.contains)) {
        state = state.copyWith(
          postIds: [
            for (final id in state.postIds)
              if (!deletedIds.contains(id)) id,
          ],
        );
      }
    });

    if (userId == null) {
      return const HomeFeedState(loading: false);
    }

    unawaited(Future.microtask(() => _bootstrap(userId, _generation)));
    return const HomeFeedState(loading: true);
  }

  Future<void> _bootstrap(String userId, int gen) async {
    // 1. Restore warm launch snapshot first if available (`feedSnapshot.js`).
    final restoredPosts = await _snapshots.restore(userId);
    if (!ref.mounted || gen != _generation) return;
    if (restoredPosts.isNotEmpty) {
      final ids = _cache.putAll(restoredPosts);
      if (ids.isNotEmpty) {
        state = state.copyWith(
          postIds: ids,
          loading: false,
          fromSnapshot: true,
          clearError: true,
        );
      }
    }
    // 2. Fetch fresh head page from network. The feed is ranked, so this is a
    // new order: over a saved copy fetched under a minute ago it only updates
    // the posts and the cursor (a relaunch Android made while the app was in
    // the background otherwise reshuffled a feed the person was reading).
    var savedCopyFresh = false;
    if (restoredPosts.isNotEmpty) {
      final fetchedAt = await _snapshots.fetchedAt(userId);
      if (!ref.mounted || gen != _generation) return;
      savedCopyFresh = fetchedAt != null && DateTime.now().difference(fetchedAt) < savedCopyFreshFor;
    }
    await refresh(overSavedCopy: true, savedCopyFresh: savedCopyFresh);
  }

  /// Head-only refresh (`feedQuery.js` `refreshFeedHead`): fetches page 1
  /// while keeping any currently displayed posts visible until the response
  /// arrives.
  ///
  /// [overSavedCopy]: the launch's fetch, over the restored snapshot. It keeps
  /// the order on screen when the snapshot is fresh or the person has already
  /// scrolled away from the top (`refreshStaleFeedHead`); a pull or the logo
  /// always takes the new order.
  Future<void> refresh({bool overSavedCopy = false, bool savedCopyFresh = false}) async {
    final userId = _userId;
    if (userId == null || !ref.mounted) return;
    final gen = _generation;

    state = state.copyWith(
      loading: state.postIds.isEmpty,
      refreshing: state.postIds.isNotEmpty,
      clearError: true,
      clearLoadMoreError: true,
    );

    try {
      final page = await _firstPages();
      if (!ref.mounted || gen != _generation) return;
      final fetchedIds = _cache.putAll(page.posts);
      final keepOrder = overSavedCopy &&
          state.fromSnapshot &&
          state.postIds.isNotEmpty &&
          (savedCopyFresh || ref.read(feedScrollMemoryProvider).lastOffset > keepPlaceBelow);
      if (keepOrder) {
        // The posts on screen were updated by putAll; their order stays.
        state = state.copyWith(
          nextCursor: page.nextCursor,
          clearCursor: page.nextCursor == null,
          hasMore: page.hasMore,
          loading: false,
          refreshing: false,
          fromSnapshot: false,
        );
        return;
      }
      final createdIds = ref.read(newlyCreatedPostsProvider);
      final deletedIds = ref.read(deletedPostIdsProvider);

      final seen = <String>{};
      final combined = <String>[
        for (final id in createdIds)
          if (!deletedIds.contains(id) && seen.add(id)) id,
        for (final id in fetchedIds)
          if (!deletedIds.contains(id) && seen.add(id)) id,
      ];

      state = HomeFeedState(
        postIds: combined,
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
        loading: false,
        refreshing: false,
        fromSnapshot: false,
      );

      unawaited(_snapshots.recordFirstPage(userId, page.posts));
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        loading: false,
        refreshing: false,
        error: error,
      );
    }
  }

  /// Appends the next page of posts (`useInfiniteQuery.fetchNextPage`).
  /// [quiet]: filling a list too short to scroll, so no spinner under the
  /// posts, and never again after a failure (the Retry button is shown).
  Future<void> loadMore({bool quiet = false}) async {
    if (state.loading ||
        state.refreshing ||
        state.loadingMore ||
        !state.hasMore ||
        state.nextCursor == null ||
        (quiet && state.loadMoreError != null)) {
      return;
    }
    final gen = _generation;
    state = state.copyWith(
      loadingMore: true,
      loadingMoreQuietly: quiet,
      clearLoadMoreError: true,
    );

    try {
      final page = await _api.posts.getFeed(
        cursor: state.nextCursor,
        limit: pageSize,
      );
      if (!ref.mounted || gen != _generation) return;
      final newIds = _cache.putAll(page.posts);
      final seen = <String>{...state.postIds};
      final merged = <String>[
        ...state.postIds,
        for (final id in newIds)
          if (seen.add(id)) id,
      ];
      state = state.copyWith(
        postIds: merged,
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        hasMore: page.hasMore,
        loadingMore: false,
        loadingMoreQuietly: false,
      );
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(
        loadingMore: false,
        loadingMoreQuietly: false,
        loadMoreError: error,
      );
    }
  }

  /// The feed's first page, filled to [pageSize] posts. The ranked feed's
  /// first page can be short: on 2026-11-25 it held one post (the head of
  /// For You) and a cursor to the rest. Swapping that in left Home with one
  /// post and nothing to scroll, so nothing loaded the rest. The web refetches
  /// every page it had before it updates (useInfiniteQuery); this keeps
  /// fetching until there is a page's worth, so a refresh replaces the feed
  /// once, already full. A failed fill keeps what it has, with the cursor at
  /// the page that failed, for the next load to retry.
  Future<FeedPage> _firstPages() async {
    final first = await _api.posts.getFeed(limit: pageSize);
    final posts = <Post>[...first.posts];
    final seen = <String>{for (final p in posts) p.id};
    var cursor = first.nextCursor;
    var requests = 1;
    while (posts.length < pageSize && cursor != null && requests < maxFillRequests) {
      if (!ref.mounted) break;
      requests++;
      final FeedPage next;
      try {
        next = await _api.posts.getFeed(cursor: cursor, limit: pageSize);
      } on Object {
        break;
      }
      for (final p in next.posts) {
        if (seen.add(p.id)) posts.add(p);
      }
      cursor = next.nextCursor;
      if (next.posts.isEmpty) break;
    }
    return FeedPage(posts: List.unmodifiable(posts), nextCursor: cursor);
  }

  /// Marks [postId] as viewed for ≥ 600 ms so the launch snapshot rotates
  /// seen posts out on the next save (`useViewedPosts.js`).
  void notePostViewed(String postId) {
    final userId = _userId;
    if (userId == null) return;
    final post = ref.read(postEntityProvider(postId));
    if (post == null) return;
    final order = state.postIds.indexOf(postId);
    unawaited(
      _snapshots.notePostViewed(
        userId,
        post,
        order: order >= 0 ? order : 0,
      ),
    );
  }
}
