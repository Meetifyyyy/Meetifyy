import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/guarded_mutation.dart';
import '../../../core/query/serial_toggle.dart';
import '../../../core/session/session_controller.dart';
import 'post_cache.dart';

/// Mutations on a post card (`useLikePost.js`, `useSavePost.js`, `useVotePoll.js`,
/// `useDeletePost.js`).
final postActionsProvider = Provider<PostActionsController>((ref) {
  return PostActionsController(ref);
});

class PostActionsController {
  PostActionsController(this._ref);

  final Ref _ref;

  MeetifyyApi get _api => _ref.read(apiProvider);
  PostCacheController get _cache => _ref.read(postCacheControllerProvider);

  bool _requireOnline() {
    if (_ref.read(onlineProvider)) return true;
    _ref.read(toastsProvider).notice(offlineMessage);
    return false;
  }

  /// Toggles like on [post] using [LikeSync] (`likeSync.js`).
  void toggleLike(Post post) {
    if (post.isDeleting) return;
    if (!_requireOnline()) return;

    final current = _ref.read(postEntityProvider(post.id)) ?? post;
    final key = 'post:${current.id}';

    _ref.read(likeSyncProvider).toggleLike(
          key,
          LikeSnapshot(
            liked: current.isLiked,
            count: current.likeCount,
          ),
          send: (desired) async {
            final res = desired
                ? await _api.posts.likePost(current.id)
                : await _api.posts.unlikePost(current.id);
            return LikeSyncResponse(
              liked: res.liked,
              likeCount: res.likeCount,
              version: res.version,
            );
          },
          write: (shown) {
            _cache.patch(
              current.id,
              (p) => p.copyWith(
                isLiked: shown.liked,
                likeCount: math.max(0, shown.count),
              ),
            );
          },
          onError: (_) {
            _ref
                .read(toastsProvider)
                .error('Could not update like. Please try again.');
          },
        );
  }

  /// Toggles bookmark on [post] using [SerialToggles] (`useSavePost.js`).
  void toggleSave(Post post) {
    if (post.isDeleting) return;
    if (!_requireOnline()) return;

    final current = _ref.read(postEntityProvider(post.id)) ?? post;
    final nextSaved = !current.isBookmarked;
    final key = 'savePost:${current.id}';
    final registry = _ref.read(mutationRegistryProvider);

    registry.begin(key, nextSaved);
    _cache.patch(current.id, (p) => p.copyWith(isBookmarked: nextSaved));
    _ref.read(bookmarkChangeProvider.notifier).notify(
          current.id,
          isBookmarked: nextSaved,
        );
    _ref.read(toastsProvider).success(
          nextSaved ? 'Post saved' : 'Removed from saved',
        );

    _ref.read(serialTogglesProvider).request<void>(
          key,
          nextSaved,
          ToggleIo<void>(
            send: (target) => target
                ? _api.posts.bookmarkPost(current.id)
                : _api.posts.unbookmarkPost(current.id),
            onConfirmed: (target, _, isFinal) {
              if (isFinal) {
                registry.end(key);
              }
            },
            onFailed: (error, state) {
              registry.end(key);
              _cache.patch(
                current.id,
                (p) => p.copyWith(isBookmarked: state.confirmed),
              );
              _ref.read(bookmarkChangeProvider.notifier).notify(
                    current.id,
                    isBookmarked: state.confirmed,
                  );
              _ref.read(toastsProvider).error(
                    'Could not update saved post. Please try again.',
                  );
            },
          ),
        );
  }

  /// Votes on [optionId] in [post]'s poll (`useVotePoll.js`).
  Future<void> votePoll(Post post, String optionId) async {
    final current = _ref.read(postEntityProvider(post.id)) ?? post;
    final poll = current.poll;
    final viewerId = _ref.read(sessionControllerProvider).user?.id;
    if (poll == null || poll.hasVoted(viewerId) || current.isDeleting) return;
    if (!_requireOnline()) return;

    final key = 'votePoll:${current.id}';
    final registry = _ref.read(mutationRegistryProvider);
    if (registry.isPending(key)) return;

    registry.begin(key, true);
    final optimisticPoll = poll.withOptimisticVote(optionId, viewerId);
    final undo = _cache.patch(
      current.id,
      (p) => p.copyWith(poll: optimisticPoll),
    );

    try {
      final serverPoll = await _api.posts.voteInPoll(
        current.id,
        optionId: optionId,
      );
      if (serverPoll != null && serverPoll.options.isNotEmpty) {
        _cache.patch(
          current.id,
          (p) => p.copyWith(
            poll: optimisticPoll.mergeCounts(
              serverPoll,
              viewerId: viewerId,
              takeViewerVote: true,
            ),
          ),
        );
      }
    } on ApiFailure catch (failure) {
      undo();
      _ref.read(toastsProvider).error(
            failure.message.isNotEmpty
                ? failure.message
                : 'Could not record vote. Please try again.',
          );
    } finally {
      registry.end(key);
    }
  }

  /// Deletes [post] with the `"Deleting post…"` overlay and 12s timeout (`useDeletePost.js`).
  /// Returns `true` when the post was deleted (or already 404 on the server).
  Future<bool> deletePost(Post post) async {
    if (post.isDeleting) return false;
    if (!_requireOnline()) return false;

    final key = 'deletePost:${post.id}';
    final registry = _ref.read(mutationRegistryProvider);
    if (registry.isPending(key)) return false;

    registry.begin(key, true);
    _cache.patch(post.id, (p) => p.copyWith(isDeleting: true));

    try {
      await _api.posts.deletePost(post.id).timeout(const Duration(seconds: 12));
      await _cache.markDeleted(post.id);
      _ref.read(toastsProvider).success('Post deleted');
      return true;
    } on TimeoutException {
      _cache.patch(post.id, (p) => p.copyWith(isDeleting: false));
      _ref.read(toastsProvider).error('Deleting timed out. Please try again.');
      return false;
    } on HttpFailure catch (failure) {
      if (failure.isNotFound) {
        await _cache.markDeleted(post.id);
        _ref.read(toastsProvider).success('Post deleted');
        return true;
      }
      _cache.patch(post.id, (p) => p.copyWith(isDeleting: false));
      _ref.read(toastsProvider).error(
            failure.message.isNotEmpty
                ? failure.message
                : 'Could not delete post. Please try again.',
          );
      return false;
    } on ApiFailure catch (failure) {
      _cache.patch(post.id, (p) => p.copyWith(isDeleting: false));
      _ref.read(toastsProvider).error(
            failure.message.isNotEmpty
                ? failure.message
                : 'Could not delete post. Please try again.',
          );
      return false;
    } finally {
      registry.end(key);
    }
  }
}
