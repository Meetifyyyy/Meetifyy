import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/query_snapshots.dart';
import '../../../core/query/entity_cache.dart';
import '../../../core/session/session_controller.dart';
import '../../posts/posts.dart';
import 'feed_scroll_memory.dart';
import 'feed_warm_up.dart';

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

  /// The page after the one on screen, fetched ahead (see [_prefetchNext]):
  /// reaching the end of the list finds it already here.
  FeedPage? _ahead;
  String? _aheadFor;
  bool _prefetching = false;
  FeedWarmUp? _warmUp;

  MeetifyyApi get _api => ref.read(apiProvider);
  PostCacheController get _cache => ref.read(postCacheControllerProvider);
  FeedSnapshotStore get _snapshots => ref.read(feedSnapshotStoreProvider);
  String? get _userId => ref.read(sessionControllerProvider).user?.id;

  @override
  HomeFeedState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _generation++;
    // A new account (or none): nothing fetched ahead or queued for the last one.
    _ahead = null;
    _aheadFor = null;
    _prefetching = false;
    _warmUp?.cancel();
    ref.onDispose(() => _warmUp?.cancel());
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
    final restoredPosts = _withoutGone(await _snapshots.restore(userId));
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
    _ahead = null;
    _aheadFor = null;

    // A failure on screen stays up while it is retried: no skeleton between.
    final retrying = state.postIds.isEmpty && state.error != null;
    state = state.copyWith(
      loading: state.postIds.isEmpty && !retrying,
      refreshing: state.postIds.isNotEmpty,
      clearError: !retrying,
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
        _afterHeadLoaded(page, gen);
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
      _afterHeadLoaded(page, gen);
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
      final cursor = state.nextCursor;
      // The page fetched ahead, when it is the one asked for: no wait at the
      // end of the list. Otherwise (or when it failed) the usual request.
      final ahead = _aheadFor == cursor ? _ahead : null;
      _ahead = null;
      _aheadFor = null;
      final page = ahead ?? await _api.posts.getFeed(cursor: cursor, limit: pageSize);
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
      _afterHeadLoaded(page, gen, head: false);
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

  /// Posts the person deleted on this device never come back from the saved
  /// copy (CLAUDE.md 5c): what was deleted here, and what a deleted community
  /// took with it, is dropped before anything is shown.
  List<Post> _withoutGone(List<Post> posts) {
    final gone = _api.client.gone;
    return [
      for (final post in posts)
        if (!gone.contains(post.id) && !(post.communityId != null && gone.contains(post.communityId!))) post,
    ];
  }

  /// After a page has landed: its pictures go to disk, and the page after it
  /// is fetched ahead, once the app is idle (never competing with the first
  /// screen). [head]: it is the first page of a fresh feed, so the saved copy
  /// also gets what is fetched ahead (the second page), and the pictures of
  /// both are kept for a launch with no connection.
  void _afterHeadLoaded(FeedPage page, int gen, {bool head = true}) {
    _warm(page.posts);
    if (!page.hasMore || page.nextCursor == null) return;
    final cursor = page.nextCursor!;
    unawaited(
      ref.read(appIdleProvider.future).then((_) async {
        if (!ref.mounted || gen != _generation) return;
        await _prefetchNext(cursor, gen, head ? page.posts : null);
      }),
    );
  }

  void _warm(Iterable<Post> posts) {
    if (!ref.read(onlineProvider)) return;
    try {
      final warmUp = _warmUp ??= FeedWarmUp(ref.read(mediaLoaderProvider));
      warmUp.enqueue(posts);
    } on Object {
      // Pictures for later must never break the feed that is on screen.
    }
  }

  Future<void> _prefetchNext(String cursor, int gen, List<Post>? headPosts) async {
    if (_prefetching || _aheadFor == cursor || !ref.read(onlineProvider)) return;
    _prefetching = true;
    try {
      final page = await _api.posts.getFeed(cursor: cursor, limit: pageSize);
      if (!ref.mounted || gen != _generation) return;
      _ahead = page;
      _aheadFor = cursor;
      _cache.putAll(page.posts);
      _warm(page.posts);
      final userId = _userId;
      if (headPosts != null && userId != null) {
        // The saved copy holds both pages, so a launch with no connection can
        // scroll past the first screen.
        unawaited(_snapshots.recordFirstPage(userId, [...headPosts, ...page.posts]));
      }
    } on Object {
      // Fetched ahead is only an optimisation: the end of the list asks again.
    } finally {
      _prefetching = false;
    }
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
