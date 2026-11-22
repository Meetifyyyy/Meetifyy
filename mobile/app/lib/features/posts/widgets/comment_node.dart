import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/post_detail_controller.dart';
import 'post_actions.dart';

/// Renders the 2-level flattened comment threads on `/post/:id`
/// (`features/posts/components/CommentNode.jsx` + `.module.css`).
class CommentTreeView extends StatelessWidget {
  const CommentTreeView({
    super.key,
    required this.threads,
    required this.postAuthorId,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final List<CommentThread> threads;
  final String postAuthorId;
  final ValueChanged<Comment> onReply;
  final ValueChanged<Comment> onLike;
  final ValueChanged<Comment> onDelete;

  @override
  Widget build(BuildContext context) {
    if (threads.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
        child: Center(
          child: Text(
            'No comments yet. Start the conversation!',
            style: MeetifyyFonts.interStyle(
              size: 13.8,
              color: context.colors.textMuted,
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < threads.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _CommentThreadBlock(
            thread: threads[i],
            postAuthorId: postAuthorId,
            onReply: onReply,
            onLike: onLike,
            onDelete: onDelete,
          ),
        ],
      ],
    );
  }
}

class _CommentThreadBlock extends StatefulWidget {
  const _CommentThreadBlock({
    required this.thread,
    required this.postAuthorId,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final CommentThread thread;
  final String postAuthorId;
  final ValueChanged<Comment> onReply;
  final ValueChanged<Comment> onLike;
  final ValueChanged<Comment> onDelete;

  @override
  State<_CommentThreadBlock> createState() => _CommentThreadBlockState();
}

class _CommentThreadBlockState extends State<_CommentThreadBlock> {
  static const int _initialVisibleReplies = 2;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final replies = [
      for (final r in widget.thread.replies)
        if (!r.isDeleted) r,
    ];
    final showAll = _expanded || replies.length <= _initialVisibleReplies;
    final visibleReplies =
        showAll ? replies : replies.sublist(0, _initialVisibleReplies);
    final hiddenCount = replies.length - visibleReplies.length;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CommentNodeView(
          comment: widget.thread.root,
          postAuthorId: widget.postAuthorId,
          isReply: false,
          onReply: () => widget.onReply(widget.thread.root),
          onLike: () => widget.onLike(widget.thread.root),
          onDelete: () => widget.onDelete(widget.thread.root),
        ),
        if (visibleReplies.isNotEmpty) ...[
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.only(left: 38),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < visibleReplies.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  CommentNodeView(
                    comment: visibleReplies[i],
                    postAuthorId: widget.postAuthorId,
                    isReply: true,
                    rootCommentId: widget.thread.root.id,
                    parentAuthorUsername: widget.thread.parentUsernamesByCommentId[visibleReplies[i].id],
                    onReply: () => widget.onReply(visibleReplies[i]),
                    onLike: () => widget.onLike(visibleReplies[i]),
                    onDelete: () => widget.onDelete(visibleReplies[i]),
                  ),
                ],
                if (hiddenCount > 0) ...[
                  const SizedBox(height: 8),
                  Pressable(
                    onTap: () => setState(() => _expanded = true),
                    child: Text(
                      hiddenCount == 1
                          ? 'View 1 more reply'
                          : 'View $hiddenCount more replies',
                      style: MeetifyyFonts.interStyle(
                        size: 12.5,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ] else if (_expanded && replies.length > _initialVisibleReplies) ...[
                  const SizedBox(height: 8),
                  Pressable(
                    onTap: () => setState(() => _expanded = false),
                    child: Text(
                      'Hide replies',
                      style: MeetifyyFonts.interStyle(
                        size: 12.5,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class CommentNodeView extends ConsumerWidget {
  const CommentNodeView({
    super.key,
    required this.comment,
    required this.postAuthorId,
    required this.isReply,
    this.rootCommentId,
    this.parentAuthorUsername,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final Comment comment;
  final String postAuthorId;
  final bool isReply;
  final String? rootCommentId;
  final String? parentAuthorUsername;
  final VoidCallback onReply;
  final VoidCallback onLike;
  final VoidCallback onDelete;

  void _openProfile(BuildContext context) {
    if (comment.author.username.isEmpty) return;
    unawaited(
      context.openPage<void>(
        Routes.userProfile(comment.author.username),
        effect: PageEffect.centre,
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Comment?',
      description: 'Are you sure you want to delete this comment?',
      confirmText: 'Delete',
      destructive: true,
      icon: MeetifyyIcons.trash2,
    );
    if (confirmed) onDelete();
  }

  void _reportComment(BuildContext context) {
    unawaited(
      showReportSheet(
        context: context,
        targetType: ReportTargetType.comment,
        targetId: comment.id,
        targetTitle: comment.author.shownName,
        targetSubtitle: '@${comment.author.username}',
        targetSnippet: comment.content,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final currentUserId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final canDelete = currentUserId != null &&
        (currentUserId == comment.author.id || currentUserId == postAuthorId);

    if (comment.isDeleted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          '[Comment deleted]',
          style: MeetifyyFonts.interStyle(
            size: 13,
            style: FontStyle.italic,
            color: colors.textLight,
          ),
        ),
      );
    }

    final avatarSize = isReply ? 25.22 : 31.04;
    final timeAgo = formatTimeAgo(comment.createdAt);
    final showReplyTarget = isReply &&
        comment.parentId != null &&
        comment.parentId != rootCommentId &&
        (parentAuthorUsername?.trim().isNotEmpty ?? false);
    final displayBody = showReplyTarget &&
            !comment.content
                .trimLeft()
                .startsWith('@$parentAuthorUsername')
        ? '@$parentAuthorUsername ${comment.content}'
        : comment.content;

    final activeLikeColor =
        colors.isDark ? const Color(0xFF60A5FA) : colors.primary;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => _openProfile(context),
          child: UserAvatar(
            avatar: comment.author.avatar,
            size: avatarSize,
            name: comment.author.shownName,
          ),
        ),
        const SizedBox(width: 9.7),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Flexible(
                    child: GestureDetector(
                      onTap: () => _openProfile(context),
                      child: Text(
                        comment.author.shownName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 13.09,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  if (comment.author.isCollegeRepresentative) ...[
                    const SizedBox(width: 4),
                    CollegeRepresentativeBadge(
                      collegeName: comment.author.collegeName,
                      size: 15,
                    ),
                  ],
                  if (timeAgo.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Text(
                      timeAgo,
                      style: MeetifyyFonts.interStyle(
                        size: 11.64,
                        color: colors.textLight,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              RichTextView(
                text: displayBody,
                truncate: true,
                maxChars: 240,
                maxLines: 4,
                style: MeetifyyFonts.interStyle(
                  size: 14.06,
                  height: 1.45,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Pressable(
                    onTap: onLike,
                    semanticLabel:
                        comment.isLiked ? 'Unlike comment' : 'Like comment',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        MeetifyyIcon(
                          comment.isLiked
                              ? PostActions.thumbUpSolid
                              : PostActions.thumbUpOutline,
                          size: 13.5,
                          color: comment.isLiked ? activeLikeColor : colors.textLight,
                        ),
                        if (comment.likesCount > 0) ...[
                          const SizedBox(width: 4),
                          Text(
                            '${comment.likesCount}',
                            style: MeetifyyFonts.interStyle(
                              size: 11.8,
                              weight: FontWeight.w600,
                              color:
                                  comment.isLiked ? activeLikeColor : colors.textLight,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Pressable(
                    onTap: onReply,
                    child: Text(
                      'Reply',
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  if (canDelete)
                    Pressable(
                      onTap: () => unawaited(_confirmDelete(context)),
                      semanticLabel: 'Delete comment',
                      child: Text(
                        'Delete',
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          weight: FontWeight.w500,
                          color: colors.textLight,
                        ),
                      ),
                    )
                  else
                    Pressable(
                      onTap: () => _reportComment(context),
                      semanticLabel: 'Report comment',
                      child: Text(
                        'Report',
                        style: MeetifyyFonts.interStyle(
                          size: 12,
                          weight: FontWeight.w500,
                          color: colors.textLight,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
