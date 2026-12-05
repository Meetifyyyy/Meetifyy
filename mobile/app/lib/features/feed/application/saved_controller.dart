import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/query/entity_cache.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/storage/local_flags.dart';
import '../../posts/posts.dart';

/// Saved posts display mode (`SavedPage.jsx` `viewMode`).
enum SavedViewMode {
  expanded('expanded'),
  compact('compact');

  const SavedViewMode(this.storageValue);
  final String storageValue;

  static SavedViewMode fromStorage(String? raw) =>
      raw == 'compact' ? SavedViewMode.compact : SavedViewMode.expanded;
}

final savedViewModeProvider =
    NotifierProvider<SavedViewModeController, SavedViewMode>(
  SavedViewModeController.new,
);

class SavedViewModeController extends Notifier<SavedViewMode> {
  static const String _flagKey = 'saved:view_mode';

  @override
  SavedViewMode build() {
    unawaited(Future.microtask(_restore));
    return SavedViewMode.expanded;
  }

  Future<void> _restore() async {
    final stored = await ref.read(localFlagsProvider).readString(_flagKey);
    if (!ref.mounted || stored == null) return;
    state = SavedViewMode.fromStorage(stored);
  }

  void toggle() {
    final next = state == SavedViewMode.expanded
        ? SavedViewMode.compact
        : SavedViewMode.expanded;
    state = next;
    unawaited(ref.read(localFlagsProvider).writeString(_flagKey, next.storageValue));
  }
}

@immutable
class SavedPostsState {
  const SavedPostsState({
    this.postIds = const <String>[],
    this.nextCursor,
    this.hasMore = false,
    this.loading = true,
    this.loadingMore = false,
    this.error,
  });

  final List<String> postIds;
  final String? nextCursor;
  final bool hasMore;
  final bool loading;
  final bool loadingMore;
  final Object? error;

  SavedPostsState copyWith({
    List<String>? postIds,
    String? nextCursor,
    bool clearCursor = false,
    bool? hasMore,
    bool? loading,
    bool? loadingMore,
    Object? error,
    bool clearError = false,
  }) {
    return SavedPostsState(
      postIds: postIds ?? this.postIds,
      nextCursor: clearCursor ? null : (nextCursor ?? this.nextCursor),
      hasMore: hasMore ?? this.hasMore,
      loading: loading ?? this.loading,
      loadingMore: loadingMore ?? this.loadingMore,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final savedPostsProvider =
    NotifierProvider<SavedPostsController, SavedPostsState>(
  SavedPostsController.new,
);

class SavedPostsController extends Notifier<SavedPostsState> {
  static const int pageSize = 15;
  int _generation = 0;

  MeetifyyApi get _api => ref.read(apiProvider);
  PostCacheController get _cache => ref.read(postCacheControllerProvider);

  @override
  SavedPostsState build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    _generation++;
    // Every saved post listed stays in the cache while it is listed.
    final retained = EntityRetainer<String>(ref, postEntityProvider.call);
    listenSelf((_, next) => retained.hold(next.postIds));

    ref.listen<({String postId, bool isBookmarked, int tick})?>(
      bookmarkChangeProvider,
      (_, change) {
        if (change == null) return;
        if (change.isBookmarked) {
          if (!state.postIds.contains(change.postId)) {
            state = state.copyWith(
              postIds: [change.postId, ...state.postIds],
            );
          }
        } else {
          if (state.postIds.contains(change.postId)) {
            state = state.copyWith(
              postIds: [
                for (final id in state.postIds)
                  if (id != change.postId) id,
              ],
            );
          }
        }
      },
    );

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
      return const SavedPostsState(loading: false);
    }

    unawaited(Future.microtask(refresh));
    return const SavedPostsState(loading: true);
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    final gen = _generation;
    // A failure on screen stays up while it is retried (no skeleton between).
    if (state.postIds.isEmpty && state.error == null) {
      state = state.copyWith(loading: true, clearError: true);
    }

    try {
      final page = await _api.posts.getBookmarks(limit: pageSize);
      if (!ref.mounted || gen != _generation) return;
      final ids = _cache.putAll(page.posts);
      state = SavedPostsState(
        postIds: ids,
        nextCursor: page.nextCursor,
        hasMore: page.hasMore,
        loading: false,
      );
    } on Object catch (error) {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loading: false, error: error);
    }
  }

  Future<void> loadMore() async {
    if (state.loading ||
        state.loadingMore ||
        !state.hasMore ||
        state.nextCursor == null) {
      return;
    }
    final gen = _generation;
    state = state.copyWith(loadingMore: true);

    try {
      final page = await _api.posts.getBookmarks(
        limit: pageSize,
        cursor: state.nextCursor,
      );
      if (!ref.mounted || gen != _generation) return;
      final newIds = _cache.putAll(page.posts);
      final seen = <String>{...state.postIds};
      state = state.copyWith(
        postIds: [
          ...state.postIds,
          for (final id in newIds)
            if (seen.add(id)) id,
        ],
        nextCursor: page.nextCursor,
        clearCursor: page.nextCursor == null,
        hasMore: page.hasMore,
        loadingMore: false,
      );
    } on Object {
      if (!ref.mounted || gen != _generation) return;
      state = state.copyWith(loadingMore: false);
    }
  }
}
