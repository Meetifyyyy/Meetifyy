import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/feedback/toasts.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/query/guarded_mutation.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';
import 'post_cache.dart';

/// A 2-level flattened Instagram-style comment thread (`CommentNode.jsx`):
/// [root] is the top-level comment, and [replies] contains all nested replies
/// in chronological order, along with [parentUsernamesByCommentId] for `@parent`
/// attribution on deeper replies.
@immutable
class CommentThread {
  const CommentThread({
    required this.root,
    this.replies = const <Comment>[],
    this.parentUsernamesByCommentId = const <String, String>{},
  });

  final Comment root;
  final List<Comment> replies;
  final Map<String, String> parentUsernamesByCommentId;
}

/// Flattens a flat list of [Comment]s (linked by `parentId`) into 2-level
/// [CommentThread]s (`CommentNode.jsx`).
List<CommentThread> buildCommentThreads(List<Comment> comments) {
  final byId = <String, Comment>{
    for (final c in comments) c.id: c,
  };
  final childrenByParent = <String, List<Comment>>{};
  final roots = <Comment>[];

  for (final c in byId.values) {
    final pid = c.parentId;
    if (pid == null || pid.isEmpty || !byId.containsKey(pid)) {
      roots.add(c);
    } else {
      (childrenByParent[pid] ??= <Comment>[]).add(c);
    }
  }

  roots.sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));

  final parentUsernames = <String, String>{
    for (final c in byId.values)
      if (c.parentId != null && byId[c.parentId!] != null)
        c.id: byId[c.parentId!]!.author.username,
  };

  List<Comment> flattenDescendants(String rootId) {
    final result = <Comment>[];
    void walk(String parentId) {
      final kids = childrenByParent[parentId];
      if (kids == null) return;
      final sorted = [...kids]
        ..sort((a, b) => (a.createdAt ?? '').compareTo(b.createdAt ?? ''));
      for (final child in sorted) {
        result.add(child);
        walk(child.id);
      }
    }

    walk(rootId);
    return result;
  }

  final out = <CommentThread>[];
  for (final root in roots) {
    final replies = flattenDescendants(root.id);
    if (!root.isDeleted || replies.any((r) => !r.isDeleted)) {
      out.add(
        CommentThread(
          root: root,
          replies: replies,
          parentUsernamesByCommentId: parentUsernames,
        ),
      );
    }
  }
  return out;
}

@immutable
class PostDetailState {
  const PostDetailState({
    this.post,
    this.comments = const <Comment>[],
    this.commentsNextCursor,
    this.loading = false,
    this.loadingComments = false,
    this.loadingMoreComments = false,
    this.notFound = false,
    this.error,
    this.replyTo,
    this.submittingComment = false,
  });

  final Post? post;
  final List<Comment> comments;
  final String? commentsNextCursor;
  final bool loading;
  final bool loadingComments;
  final bool loadingMoreComments;
  final bool notFound;
  final Object? error;
  final Comment? replyTo;
  final bool submittingComment;

  bool get hasMoreComments =>
      commentsNextCursor != null && commentsNextCursor!.isNotEmpty;

  List<CommentThread> get threads => buildCommentThreads(comments);

  PostDetailState copyWith({
    Post? post,
    List<Comment>? comments,
    String? commentsNextCursor,
    bool clearCommentsNextCursor = false,
    bool? loading,
    bool? loadingComments,
    bool? loadingMoreComments,
    bool? notFound,
    Object? error,
    bool clearError = false,
    Comment? replyTo,
    bool clearReplyTo = false,
    bool? submittingComment,
  }) {
    return PostDetailState(
      post: post ?? this.post,
      comments: comments ?? this.comments,
      commentsNextCursor: clearCommentsNextCursor
          ? null
          : (commentsNextCursor ?? this.commentsNextCursor),
      loading: loading ?? this.loading,
      loadingComments: loadingComments ?? this.loadingComments,
      loadingMoreComments: loadingMoreComments ?? this.loadingMoreComments,
      notFound: notFound ?? this.notFound,
      error: clearError ? null : (error ?? this.error),
      replyTo: clearReplyTo ? null : (replyTo ?? this.replyTo),
      submittingComment: submittingComment ?? this.submittingComment,
    );
  }
}

final postDetailProvider = NotifierProvider.autoDispose
    .family<PostDetailController, PostDetailState, String>(
  PostDetailController.new,
);

class PostDetailController extends Notifier<PostDetailState> {
  PostDetailController(this.postId);

  final String postId;

  /// One key per comment, kept across a retry (useAddComment.js).
  final SubmissionKey _commentKey = SubmissionKey();
  RealtimeService? _realtime;
  StreamSubscription<SocketEvent>? _socketSub;
  StreamSubscription<SocketLifecycle>? _lifecycleSub;

  MeetifyyApi get _api => ref.read(apiProvider);
  PostCacheController get _cache => ref.read(postCacheControllerProvider);

  @override
  PostDetailState build() {
    final seeded = ref.read(postEntityProvider(postId));
    ref.listen<Post?>(postEntityProvider(postId), (_, next) {
      if (next != null && next != state.post) {
        state = state.copyWith(post: next);
      }
    });
    _joinRoom();
    ref.onDispose(_leaveRoom);

    final seededComments = _withoutGone(seeded?.comments ?? const <Comment>[]);
    unawaited(Future.microtask(refresh));
    return PostDetailState(
      post: seeded,
      comments: seededComments,
      commentsNextCursor: seeded?.commentsNextCursor,
      loading: seeded == null,
      loadingComments: seeded != null && seeded.comments == null,
    );
  }

  void _joinRoom() {
    final realtime = ref.read(realtimeProvider);
    _realtime = realtime;
    if (realtime == null) return;
    realtime.emit('post:join', [{'postId': postId}]);
    unawaited(_lifecycleSub?.cancel());
    _lifecycleSub = realtime.lifecycle.listen((event) {
      if (event is SocketConnected && ref.mounted) {
        realtime.emit('post:join', [{'postId': postId}]);
      }
    });
    unawaited(_socketSub?.cancel());
    _socketSub = realtime.events.listen(_handleSocketEvent);
  }

  void _handleSocketEvent(SocketEvent event) {
    if (!ref.mounted || event.name != 'domainEvent') return;
    final raw = event.data;
    if (raw is! Map) return;
    final envelope = Map<String, Object?>.from(raw);
    final type = envelope['type']?.toString();
    if (type == null || type.isEmpty) return;
    final data = envelope['data'] is Map
        ? Map<String, Object?>.from(envelope['data']! as Map)
        : envelope;
    final eventPostId = data['postId']?.toString() ??
        envelope['postId']?.toString() ??
        data['id']?.toString();
    if (eventPostId != postId) return;

    final currentUserId = ref.read(sessionControllerProvider).user?.id;

    switch (type) {
      case 'comment.created':
        final commentRaw = data['comment'] is Map
            ? Map<String, Object?>.from(data['comment']! as Map)
            : data;
        final incoming = Comment.fromJson(commentRaw, fallbackPostId: postId);
        if (incoming.id.isEmpty || _api.client.gone.contains(incoming.id)) return;
        if (currentUserId != null && incoming.authorId == currentUserId) return;
        if (state.comments.any((c) => c.id == incoming.id)) return;
        final pid = incoming.parentId;
        if (pid != null &&
            pid.isNotEmpty &&
            !state.comments.any((c) => c.id == pid)) {
          return;
        }
        state = state.copyWith(comments: [...state.comments, incoming]);
        _cache.patch(
          postId,
          (p) => p.copyWith(commentCount: p.commentCount + 1),
        );
      case 'comment.deleted':
        final commentId = data['commentId']?.toString();
        if (commentId == null || commentId.isEmpty) return;
        final beforeActive = state.comments.where((c) => !c.isDeleted).length;
        final pruned = applyOptimisticCommentDelete(state.comments, commentId);
        final afterActive = pruned.where((c) => !c.isDeleted).length;
        if (afterActive < beforeActive || pruned.length != state.comments.length) {
          state = state.copyWith(comments: pruned);
          final delta = beforeActive - afterActive;
          if (delta > 0) {
            _cache.patch(
              postId,
              (p) => p.copyWith(commentCount: math.max(0, p.commentCount - delta)),
            );
          }
        }
      case 'comment.liked':
      case 'comment.unliked':
        final commentId = data['commentId']?.toString();
        final likeCount = (data['likeCount'] as num?)?.toInt();
        if (commentId == null || commentId.isEmpty || likeCount == null) return;
        final version = (data['version'] as num?)?.toInt();
        final liked = data['liked'] is bool
            ? data['liked']! as bool
            : type == 'comment.liked';
        final byMe =
            currentUserId != null && data['userId']?.toString() == currentUserId;
        final shown = ref.read(likeSyncProvider).applyRemoteLike(
              'comment:$commentId',
              count: likeCount,
              version: version,
              liked: liked,
              byMe: byMe,
            );
        if (shown != null) {
          _patchCommentInState(
            commentId,
            (c) => c.copyWith(
              likeCount: shown.count,
              isLiked: shown.liked ?? c.isLiked,
            ),
          );
        }
      case 'post.liked':
      case 'post.unliked':
        final likeCount = (data['likeCount'] as num?)?.toInt();
        if (likeCount == null) return;
        final version = (data['version'] as num?)?.toInt();
        final liked =
            data['liked'] is bool ? data['liked']! as bool : type == 'post.liked';
        final byMe =
            currentUserId != null && data['userId']?.toString() == currentUserId;
        final shown = ref.read(likeSyncProvider).applyRemoteLike(
              'post:$postId',
              count: likeCount,
              version: version,
              liked: liked,
              byMe: byMe,
            );
        if (shown != null) {
          _cache.patch(
            postId,
            (p) => p.copyWith(
              likeCount: shown.count,
              isLiked: shown.liked ?? p.isLiked,
            ),
          );
        }
      case 'post.pollVoted':
        final rawPoll = data['poll'] ?? envelope['poll'];
        if (rawPoll is! Map) return;
        final updatedPoll = PostPoll.fromJson(Map<String, Object?>.from(rawPoll));
        _cache.patch(
          postId,
          (p) => p.poll == null
              ? p
              : p.copyWith(
                  poll: p.poll!.mergeCounts(
                    updatedPoll,
                    viewerId: currentUserId,
                  ),
                ),
        );
      case 'post.deleted':
        unawaited(_cache.markDeleted(postId));
        state = state.copyWith(notFound: true);
    }
  }

  void _leaveRoom() {
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    unawaited(_lifecycleSub?.cancel());
    _lifecycleSub = null;
    final realtime = _realtime;
    _realtime = null;
    if (realtime != null && realtime.connected) {
      realtime.emit('post:leave', [{'postId': postId}]);
    }
  }

  /// A kept copy of the comments, less any deleted since it was taken.
  List<Comment> _withoutGone(List<Comment> comments) {
    if (comments.isEmpty) return comments;
    final gone = _api.client.gone;
    var kept = comments;
    for (final c in comments) {
      if (!c.isDeleted && gone.contains(c.id)) {
        kept = applyOptimisticCommentDelete(kept, c.id);
      }
    }
    return kept;
  }

  Future<void> refresh() async {
    if (!ref.mounted) return;
    if (state.post == null) {
      state = state.copyWith(loading: true, clearError: true);
    }
    try {
      final fetched = await _api.posts.getPostById(postId);
      if (!ref.mounted) return;
      final stored = _cache.put(fetched);
      state = state.copyWith(
        post: stored,
        comments: fetched.comments ?? const <Comment>[],
        commentsNextCursor: fetched.commentsNextCursor,
        clearCommentsNextCursor: fetched.commentsNextCursor == null,
        loading: false,
        loadingComments: false,
        notFound: false,
        clearError: true,
      );
    } on HttpFailure catch (failure) {
      if (!ref.mounted) return;
      if (failure.isNotFound) {
        state = state.copyWith(
          loading: false,
          loadingComments: false,
          notFound: true,
          clearError: true,
        );
      } else {
        state = state.copyWith(
          loading: false,
          loadingComments: false,
          error: failure,
        );
      }
    } on Object catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        loading: false,
        loadingComments: false,
        error: error,
      );
    }
  }

  Future<void> loadMoreComments() async {
    if (state.loadingMoreComments || !state.hasMoreComments) return;
    state = state.copyWith(loadingMoreComments: true);
    try {
      final page = await _api.posts.getComments(
        postId,
        cursor: state.commentsNextCursor,
      );
      if (!ref.mounted) return;
      final existingIds = {for (final c in state.comments) c.id};
      final merged = [
        ...state.comments,
        for (final c in page.comments)
          if (!existingIds.contains(c.id)) c,
      ];
      state = state.copyWith(
        comments: merged,
        loadingMoreComments: false,
        commentsNextCursor: page.nextCursor,
        clearCommentsNextCursor: page.nextCursor == null,
      );
    } on Object {
      if (!ref.mounted) return;
      state = state.copyWith(loadingMoreComments: false);
    }
  }

  void setReplyTo(Comment? comment) {
    if (comment == null) {
      state = state.copyWith(clearReplyTo: true);
    } else {
      state = state.copyWith(replyTo: comment);
    }
  }

  /// Adds a comment or reply (`useAddComment.js`).
  Future<bool> addComment(
    String rawContent, {
    List<PostMention> mentions = const <PostMention>[],
  }) async {
    final content = rawContent.trim();
    if (content.isEmpty || state.submittingComment) return false;
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return false;
    }

    final user = ref.read(sessionControllerProvider).user;
    if (user == null) return false;

    final parent = state.replyTo;
    final tempId = 'temp-${DateTime.now().microsecondsSinceEpoch}';
    final optimisticComment = Comment(
      id: tempId,
      postId: postId,
      authorId: user.id,
      text: content,
      mentions: mentions,
      createdAt: DateTime.now().toUtc().toIso8601String(),
      author: PostAuthor(
        id: user.id,
        username: user.username,
        displayName: user.shownName,
        avatar: user.avatar,
      ),
      parentId: parent?.id,
      canDelete: true,
    );

    final previousComments = state.comments;
    state = state.copyWith(
      comments: [optimisticComment, ...previousComments],
      submittingComment: true,
      clearReplyTo: true,
    );
    final undoCount = _cache.patch(
      postId,
      (p) => p.copyWith(commentCount: p.commentCount + 1),
    );

    try {
      final created = await _api.posts.addComment(
        postId,
        text: content,
        parentId: parent?.id,
        mentions: mentions.isEmpty ? null : mentions,
        idempotencyKey: _commentKey.keyFor({
          'postId': postId,
          'text': content,
          'parentId': parent?.id,
          'mentions': [for (final m in mentions) m.toJson()],
        }),
      );
      _commentKey.done();
      if (!ref.mounted) return true;
      final enriched = created.copyWith(
        parentId: created.parentId ?? parent?.id,
      );
      final updatedList = [
        for (final c in state.comments)
          if (c.id == tempId) enriched else c,
      ];
      state = state.copyWith(
        comments: updatedList,
        submittingComment: false,
      );
      return true;
    } on ApiFailure catch (failure) {
      undoCount();
      if (ref.mounted) {
        state = state.copyWith(
          comments: _withoutGone([
            for (final c in state.comments)
              if (c.id != tempId) c,
          ]),
          submittingComment: false,
          replyTo: parent,
        );
        ref.read(toastsProvider).error(
              failure.message.isNotEmpty
                  ? failure.message
                  : 'Could not post comment. Please try again.',
            );
      }
      return false;
    }
  }

  /// Deletes a comment (`useDeleteComment.js` + `applyOptimisticCommentDelete`).
  Future<void> deleteComment(String commentId) async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    final previous = state.comments;
    final beforeActiveCount = previous.where((c) => !c.isDeleted).length;
    final nextTree = applyOptimisticCommentDelete(previous, commentId);
    final afterActiveCount = nextTree.where((c) => !c.isDeleted).length;
    final removedCount = math.max(1, beforeActiveCount - afterActiveCount);

    state = state.copyWith(comments: nextTree);
    final undoPost = _cache.patch(
      postId,
      (p) => p.copyWith(
        commentCount: math.max(0, p.commentCount - removedCount),
      ),
    );

    try {
      await _api.posts.deleteComment(commentId);
      if (ref.mounted) {
        ref.read(toastsProvider).success('Comment deleted');
      }
    } on ApiFailure catch (failure) {
      undoPost();
      if (ref.mounted) {
        state = state.copyWith(comments: _withoutGone(previous));
        ref.read(toastsProvider).error(
              failure.message.isNotEmpty
                  ? failure.message
                  : 'Could not delete comment. Please try again.',
            );
      }
    }
  }

  /// Toggles like on a comment (`useLikeComment.js`).
  void toggleCommentLike(Comment comment) {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    final key = 'comment:${comment.id}';
    ref.read(likeSyncProvider).toggleLike(
          key,
          LikeSnapshot(
            liked: comment.isLiked,
            count: comment.likeCount,
          ),
          send: (desired) async {
            final res = desired
                ? await _api.posts.likeComment(comment.id)
                : await _api.posts.unlikeComment(comment.id);
            return LikeSyncResponse(
              liked: res.liked,
              likeCount: res.likeCount,
              version: res.version,
            );
          },
          write: (shown) {
            _patchCommentInState(
              comment.id,
              (c) => c.copyWith(
                isLiked: shown.liked,
                likeCount: math.max(0, shown.count),
              ),
            );
          },
        );
  }

  void _patchCommentInState(
    String targetId,
    Comment Function(Comment current) transform,
  ) {
    if (!ref.mounted) return;
    state = state.copyWith(
      comments: [
        for (final c in state.comments)
          if (c.id == targetId) transform(c) else c,
      ],
    );
  }
}
