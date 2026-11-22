import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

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
  RealtimeService? _realtime;
  StreamSubscription<Object?>? _socketSub;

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

    final seededComments = seeded?.comments ?? const <Comment>[];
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
    realtime.emit('post:join', [postId]);
    unawaited(_socketSub?.cancel());
    _socketSub = realtime.events.listen((event) {
      final data = event.data;
      if (data is! Map) return;
      final map = Map<String, Object?>.from(data);
      final eventPostId = map['postId']?.toString() ?? map['id']?.toString();
      if (eventPostId != null && eventPostId != postId) return;

      if (event.name == 'comment:created') {
        final commentRaw = map['comment'] is Map
            ? Map<String, Object?>.from(map['comment']! as Map)
            : map;
        final incoming = Comment.fromJson(commentRaw, fallbackPostId: postId);
        if (incoming.id.isNotEmpty) {
          _upsertComment(incoming);
        }
      } else if (event.name == 'comment:deleted') {
        final commentId = map['commentId']?.toString();
        if (commentId != null && commentId.isNotEmpty) {
          final pruned = applyOptimisticCommentDelete(state.comments, commentId);
          state = state.copyWith(comments: pruned);
        }
      }
    });
  }

  void _leaveRoom() {
    unawaited(_socketSub?.cancel());
    _socketSub = null;
    final realtime = _realtime;
    _realtime = null;
    if (realtime != null && realtime.connected) {
      realtime.emit('post:leave', [postId]);
    }
  }

  void _upsertComment(Comment incoming) {
    if (state.comments.any((c) => c.id == incoming.id)) return;
    state = state.copyWith(comments: [incoming, ...state.comments]);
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
  Future<bool> addComment(String rawContent) async {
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
      );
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
          comments: previousComments,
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
        state = state.copyWith(comments: previous);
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
