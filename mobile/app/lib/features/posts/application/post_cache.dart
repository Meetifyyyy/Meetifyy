import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/query/cache_policy.dart';
import '../../../core/query/entity_cache.dart';
import '../../../core/query/query_snapshots.dart';
import '../../../core/session/session_controller.dart';

/// Single source of truth for each [Post] by ID (`features/posts/utils/postCache.js`).
final postEntityProvider =
    NotifierProvider.autoDispose.family<PostEntity, Post?, String>(PostEntity.new);

class PostEntity extends EntityNotifier<Post> {
  PostEntity(super.id);
}

/// A post known only by its id. A reply that quotes a shared post comes back
/// from the server with `shareId` and no post (reply-preview.util.ts
/// `buildReplyToSnapshot`), so the card above it fetches the post the way
/// PostReplyPreview.jsx does (`useQuery(['post', postId])`, 5 min fresh) and
/// writes it to [postEntityProvider] for every other view of that post.
final quotedPostProvider =
    FutureProvider.autoDispose.family<Post, String>((ref, postId) async {
  ref.usePolicy(CachePolicy.list);
  final post = await ref.read(apiProvider).posts.getPostById(postId);
  if (!ref.mounted) return post;
  return ref.read(postCacheControllerProvider).put(post);
});

/// Tracks post IDs deleted during the current session so every list (Home feed,
/// Saved, Profile, Community) filters them out immediately.
final deletedPostIdsProvider =
    NotifierProvider<DeletedPostsNotifier, Set<String>>(DeletedPostsNotifier.new);

class DeletedPostsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return const <String>{};
  }

  void markDeleted(String postId) {
    state = {...state, postId};
  }

  void clear() {
    state = const <String>{};
  }
}

/// Newly created posts in the current session, newest first, so Home feed can
/// prepend them at the top immediately after creation.
final newlyCreatedPostsProvider =
    NotifierProvider<NewlyCreatedPostsNotifier, List<String>>(
  NewlyCreatedPostsNotifier.new,
);

class NewlyCreatedPostsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() {
    ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    return const <String>[];
  }

  void prepend(String postId) {
    state = [postId, for (final id in state) if (id != postId) id];
  }
}

/// Tracks bookmark changes (`(postId, isBookmarked)`) so the Saved list can
/// insert or remove bookmarked posts immediately.
final bookmarkChangeProvider =
    NotifierProvider<BookmarkChangeNotifier, ({String postId, bool isBookmarked, int tick})?>(
  BookmarkChangeNotifier.new,
);

class BookmarkChangeNotifier
    extends Notifier<({String postId, bool isBookmarked, int tick})?> {
  int _tick = 0;

  @override
  ({String postId, bool isBookmarked, int tick})? build() => null;

  void notify(String postId, {required bool isBookmarked}) {
    _tick++;
    state = (postId: postId, isBookmarked: isBookmarked, tick: _tick);
  }
}

/// Coordinates writes across [postEntityProvider] and [feedSnapshotStoreProvider].
final postCacheControllerProvider =
    Provider<PostCacheController>(PostCacheController.new);

class PostCacheController {
  PostCacheController(this._ref);

  final Ref _ref;

  String? get _userId => _ref.read(sessionControllerProvider).user?.id;

  /// Stores [post] in the entity cache, preserving higher-fidelity fields from
  /// an existing entry when a partial list item arrives.
  Post put(Post post) {
    final existing = _ref.read(postEntityProvider(post.id));
    final merged = existing == null
        ? post
        : post.copyWith(
            comments: (post.comments != null && post.comments!.isNotEmpty)
                ? post.comments
                : existing.comments,
            isDeleting: post.isDeleting || existing.isDeleting,
          );
    _ref.read(postEntityProvider(post.id).notifier).put(merged);
    return merged;
  }

  /// Stores a batch of [posts] and returns their IDs (excluding deleted ones).
  List<String> putAll(Iterable<Post> posts) {
    final deleted = _ref.read(deletedPostIdsProvider);
    final ids = <String>[];
    for (final post in posts) {
      if (deleted.contains(post.id)) continue;
      put(post);
      ids.add(post.id);
    }
    return ids;
  }

  /// Optimistically transforms a post in cache and in the disk snapshot store.
  VoidCallback patch(String postId, Post Function(Post current) transform) {
    final undo = _ref.read(postEntityProvider(postId).notifier).patch(transform);
    final updated = _ref.read(postEntityProvider(postId));
    final userId = _userId;
    if (updated != null && userId != null) {
      unawaited(
        _ref.read(feedSnapshotStoreProvider).updateKeptPost(userId, updated),
      );
    }
    return () {
      undo();
      final restored = _ref.read(postEntityProvider(postId));
      if (restored != null && userId != null) {
        unawaited(
          _ref.read(feedSnapshotStoreProvider).updateKeptPost(userId, restored),
        );
      }
    };
  }

  /// Marks [postId] as deleted across memory cache and persistent feed snapshot.
  Future<void> markDeleted(String postId) async {
    _ref.read(deletedPostIdsProvider.notifier).markDeleted(postId);
    final userId = _userId;
    if (userId != null) {
      await _ref.read(feedSnapshotStoreProvider).removePost(userId, postId);
    }
  }
}
