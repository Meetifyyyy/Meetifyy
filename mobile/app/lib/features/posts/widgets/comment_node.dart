import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/post_detail_controller.dart';
import 'post_actions.dart';

/// Instagram-style 2-level comment section (`CommentNode.jsx` + `.module.css`):
/// - Same `38.8 px` avatar for top-level comments and replies (`8 px` gap).
/// - Replies indented `46.8 px` under the top comment's text, starting folded
///   behind `"View N replies"` and opening 5 at a time (`"View N more replies"`
///   → `"Hide replies"`).
/// - Header: `Display Name` + rep badge + `@handle · time` (long-press any
///   comment to open the context menu with `Copy` / `Delete` / `Report`).
/// - Action row: `[ThumbsUp count]` + `[Reply]`.
/// - Active reply target carries a subtle primary-tinted rounded highlight.
class CommentTreeView extends StatelessWidget {
  const CommentTreeView({
    super.key,
    required this.threads,
    required this.postAuthorId,
    this.replyTargetId,
    this.highlightCommentId,
    this.commentKeys,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final List<CommentThread> threads;
  final String postAuthorId;
  final String? replyTargetId;
  final String? highlightCommentId;
  final Map<String, GlobalKey>? commentKeys;
  final ValueChanged<Comment> onReply;
  final ValueChanged<Comment> onLike;
  final ValueChanged<Comment> onDelete;

  @override
  Widget build(BuildContext context) {
    if (threads.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 36, horizontal: 16),
        child: Center(
          child: Text(
            'No comments yet. Start the conversation!',
            style: MeetifyyFonts.interStyle(
              size: 14,
              color: context.colors.textMuted,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < threads.length; i++) ...[
            if (i > 0) const SizedBox(height: 14),
            _CommentThreadBlock(
              key: ValueKey('thread-${threads[i].root.id}'),
              thread: threads[i],
              postAuthorId: postAuthorId,
              replyTargetId: replyTargetId,
              highlightCommentId: highlightCommentId,
              commentKeys: commentKeys,
              onReply: onReply,
              onLike: onLike,
              onDelete: onDelete,
            ),
          ],
        ],
      ),
    );
  }
}

class _CommentThreadBlock extends StatefulWidget {
  const _CommentThreadBlock({
    super.key,
    required this.thread,
    required this.postAuthorId,
    this.replyTargetId,
    this.highlightCommentId,
    this.commentKeys,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final CommentThread thread;
  final String postAuthorId;
  final String? replyTargetId;
  final String? highlightCommentId;
  final Map<String, GlobalKey>? commentKeys;
  final ValueChanged<Comment> onReply;
  final ValueChanged<Comment> onLike;
  final ValueChanged<Comment> onDelete;

  @override
  State<_CommentThreadBlock> createState() => _CommentThreadBlockState();
}

class _CommentThreadBlockState extends State<_CommentThreadBlock> {
  static const int _repliesPageSize = 5;
  int _shown = 0;
  bool _forceExpanded = false;

  @override
  void initState() {
    super.initState();
    final highlight = widget.highlightCommentId;
    if (highlight != null && widget.thread.replies.any((r) => r.id == highlight)) {
      _forceExpanded = true;
    }
  }

  @override
  void didUpdateWidget(covariant _CommentThreadBlock oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Auto-expand when a new reply is added to this thread, user taps Reply
    // on anything inside this thread, or a reply inside is highlighted.
    final oldCount = oldWidget.thread.replies.length;
    final newCount = widget.thread.replies.length;
    if (newCount > oldCount) {
      _forceExpanded = true;
    }
    final targetId = widget.replyTargetId;
    if (targetId != null &&
        (targetId == widget.thread.root.id ||
            widget.thread.replies.any((r) => r.id == targetId))) {
      _forceExpanded = true;
    }
    final highlight = widget.highlightCommentId;
    if (highlight != null && widget.thread.replies.any((r) => r.id == highlight)) {
      _forceExpanded = true;
    }
  }

  void _handleReply(Comment target) {
    setState(() => _forceExpanded = true);
    widget.onReply(target);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final replies = [
      for (final r in widget.thread.replies)
        if (!r.isDeleted) r,
    ];
    final total = replies.length;
    final visibleCount = _forceExpanded ? total : _shown.clamp(0, total);
    final hiddenCount = total - visibleCount;
    final visibleReplies = replies.take(visibleCount).toList(growable: false);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CommentNodeView(
          key: widget.commentKeys?[widget.thread.root.id],
          comment: widget.thread.root,
          postAuthorId: widget.postAuthorId,
          isReply: false,
          isReplying: widget.replyTargetId == widget.thread.root.id,
          isHighlighted: widget.highlightCommentId == widget.thread.root.id,
          onReply: () => _handleReply(widget.thread.root),
          onLike: () => widget.onLike(widget.thread.root),
          onDelete: () => widget.onDelete(widget.thread.root),
        ),
        if (total > 0)
          Padding(
            // Aligned directly under the top comment's text (`38.8 + 8 = 46.8`).
            padding: const EdgeInsets.only(left: 46.8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < visibleReplies.length; i++) ...[
                  const SizedBox(height: 10),
                  CommentNodeView(
                    key: widget.commentKeys?[visibleReplies[i].id],
                    comment: visibleReplies[i],
                    postAuthorId: widget.postAuthorId,
                    isReply: true,
                    isReplying: widget.replyTargetId == visibleReplies[i].id,
                    isHighlighted:
                        widget.highlightCommentId == visibleReplies[i].id,
                    rootCommentId: widget.thread.root.id,
                    parentAuthorUsername: widget
                        .thread.parentUsernamesByCommentId[visibleReplies[i].id],
                    onReply: () => _handleReply(visibleReplies[i]),
                    onLike: () => widget.onLike(visibleReplies[i]),
                    onDelete: () => widget.onDelete(visibleReplies[i]),
                  ),
                ],
                Pressable(
                  onTap: () {
                    setState(() {
                      if (hiddenCount > 0) {
                        _shown = visibleCount + _repliesPageSize;
                        if (_shown >= total) _forceExpanded = true;
                      } else {
                        _shown = 0;
                        _forceExpanded = false;
                      }
                    });
                  },
                  child: Padding(
                    padding: EdgeInsets.only(
                      top: visibleReplies.isEmpty ? 2 : 5,
                      bottom: 2,
                      right: 8,
                    ),
                    child: Text(
                      hiddenCount == 0
                          ? 'Hide replies'
                          : visibleCount == 0
                              ? 'View $total ${total == 1 ? 'reply' : 'replies'}'
                              : 'View $hiddenCount more ${hiddenCount == 1 ? 'reply' : 'replies'}',
                      style: MeetifyyFonts.interStyle(
                        size: 12.6,
                        weight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class CommentNodeView extends ConsumerStatefulWidget {
  const CommentNodeView({
    super.key,
    required this.comment,
    required this.postAuthorId,
    required this.isReply,
    this.isReplying = false,
    this.isHighlighted = false,
    this.rootCommentId,
    this.parentAuthorUsername,
    required this.onReply,
    required this.onLike,
    required this.onDelete,
  });

  final Comment comment;
  final String postAuthorId;
  final bool isReply;
  final bool isReplying;
  final bool isHighlighted;
  final String? rootCommentId;
  final String? parentAuthorUsername;
  final VoidCallback onReply;
  final VoidCallback onLike;
  final VoidCallback onDelete;

  @override
  ConsumerState<CommentNodeView> createState() => _CommentNodeViewState();
}

class _CommentNodeViewState extends ConsumerState<CommentNodeView> {
  static const Duration _holdPreviewDelay = Duration(milliseconds: 120);

  Timer? _holdPreviewTimer;
  bool _holding = false;
  bool _menuOpen = false;

  @override
  void dispose() {
    _holdPreviewTimer?.cancel();
    super.dispose();
  }

  void _openProfile() {
    if (widget.comment.author.username.isEmpty) return;
    unawaited(
      context.openPage<void>(
        Routes.userProfile(widget.comment.author.username),
        effect: PageEffect.centre,
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete comment?',
      description:
          'This comment will be permanently removed. This action cannot be undone.',
      confirmText: 'Delete',
      destructive: true,
      icon: MeetifyyIcons.trash2,
    );
    if (confirmed && mounted) widget.onDelete();
  }

  void _reportComment() {
    final c = widget.comment;
    unawaited(
      showReportSheet(
        context: context,
        targetType: ReportTargetType.comment,
        targetId: c.id,
        targetTitle: c.author.shownName,
        targetSubtitle: '@${c.author.username}',
        targetSnippet: c.content,
      ),
    );
  }

  Future<void> _copyComment() async {
    final text = widget.comment.content.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      ref.read(toastsProvider).success('Comment copied');
    }
  }

  void _startHoldPreview() {
    if (_menuOpen) return;
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = Timer(_holdPreviewDelay, () {
      if (!mounted || _menuOpen) return;
      setState(() => _holding = true);
    });
  }

  void _cancelHoldPreview() {
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = null;
    if (_holding && mounted) {
      setState(() => _holding = false);
    }
  }

  Future<void> _openContextMenu({
    required Offset? globalPoint,
    required bool isOwn,
    required bool canDelete,
  }) async {
    _holdPreviewTimer?.cancel();
    _holdPreviewTimer = null;
    if (_menuOpen || !mounted || widget.comment.isDeleted) return;

    final hasText = widget.comment.content.trim().isNotEmpty;
    final menuChildren = <Widget>[
      if (hasText)
        PopoverMenuItem(
          label: 'Copy',
          icon: MeetifyyIcons.copy,
          onSelected: () => unawaited(_copyComment()),
        ),
      if (canDelete) ...[
        if (hasText) const PopoverMenuSeparator(),
        PopoverMenuItem(
          label: 'Delete',
          icon: MeetifyyIcons.trash2,
          danger: true,
          onSelected: () => unawaited(_confirmDelete()),
        ),
      ],
      if (!isOwn) ...[
        if (hasText || canDelete) const PopoverMenuSeparator(),
        PopoverMenuItem(
          label: 'Report',
          icon: MeetifyyIcons.flag,
          danger: true,
          onSelected: _reportComment,
        ),
      ],
    ];
    if (menuChildren.isEmpty) {
      _cancelHoldPreview();
      return;
    }

    unawaited(HapticFeedback.mediumImpact());
    setState(() {
      _holding = false;
      _menuOpen = true;
    });

    // Derive anchor point from finger position (or widget center for TalkBack
    // accessibility long-press), clamped cleanly above ReplyDock so the menu
    // never lands behind the bottom composer bar.
    final media = MediaQuery.of(context);
    Offset point;
    if (globalPoint != null) {
      point = globalPoint;
    } else {
      final box = context.findRenderObject();
      point = box is RenderBox && box.hasSize
          ? box.localToGlobal(Offset(box.size.width * 0.5, box.size.height * 0.5))
          : Offset(media.size.width * 0.5, media.size.height * 0.5);
    }
    final maxY = math.max(
      media.viewPadding.top + 48.0,
      media.size.height - media.viewPadding.bottom - 72.0,
    );
    final clampedPoint = Offset(
      point.dx.clamp(12.0, math.max(12.0, media.size.width - 12.0)),
      math.min(point.dy, maxY),
    );

    try {
      await showPopoverMenu(
        context: context,
        point: clampedPoint,
        align: PopoverMenuAlign.start,
        size: PopoverMenuSize.sm,
        semanticLabel: 'Comment options',
        children: menuChildren,
      );
    } finally {
      if (mounted) {
        setState(() {
          _holding = false;
          _menuOpen = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final comment = widget.comment;
    final colors = context.colors;
    final currentUserId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isOwn = currentUserId != null && currentUserId == comment.author.id;
    final canDelete = comment.canDelete ??
        (currentUserId != null &&
            (isOwn || currentUserId == widget.postAuthorId));

    if (comment.isDeleted) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38.8,
            height: 38.8,
            decoration: BoxDecoration(
              color: colors.bgSoft,
              shape: BoxShape.circle,
              border: Border.all(color: colors.border),
            ),
            alignment: Alignment.center,
            child: MeetifyyIcon(
              MeetifyyIcons.user,
              size: 15,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'This comment has been deleted.',
            style: MeetifyyFonts.interStyle(
              size: 13.4,
              style: FontStyle.italic,
              color: colors.textMuted,
            ),
          ),
        ],
      );
    }

    final timeAgo = formatTimeAgo(comment.createdAt);
    final showReplyTarget = widget.isReply &&
        comment.parentId != null &&
        comment.parentId != widget.rootCommentId &&
        (widget.parentAuthorUsername?.trim().isNotEmpty ?? false);
    final prependParent = showReplyTarget &&
        !comment.content
            .trimLeft()
            .toLowerCase()
            .startsWith('@${widget.parentAuthorUsername!.toLowerCase()}');
    final replyPrefix =
        prependParent ? '@${widget.parentAuthorUsername} ' : '';
    final displayBody = prependParent
        ? '$replyPrefix${comment.content}'
        : comment.content;
    final displayMentions = comment.mentions.isEmpty
        ? null
        : prependParent
            ? [
                PostMention(
                  userId: '',
                  username: widget.parentAuthorUsername!,
                  start: 0,
                  end: 1 + widget.parentAuthorUsername!.length,
                ),
                for (final m in comment.mentions) m.shift(replyPrefix.length),
              ]
            : comment.mentions;

    final activeLikeColor = colors.primaryInk;
    final hasMenuActions =
        comment.content.trim().isNotEmpty || canDelete || !isOwn;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: _openProfile,
          child: UserAvatar(
            avatar: comment.author.avatar,
            size: 38.8,
            name: comment.author.shownName,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header: Display Name [badge] @handle · time
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: GestureDetector(
                      onTap: _openProfile,
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: comment.author.shownName,
                              style: MeetifyyFonts.interStyle(
                                size: 14.4,
                                weight: FontWeight.w600,
                                height: 1.15,
                                color: colors.textMain,
                              ),
                            ),
                            if (comment.author.isCollegeRepresentative)
                              WidgetSpan(
                                alignment: PlaceholderAlignment.middle,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: CollegeRepresentativeBadge(
                                    collegeName: comment.author.collegeName,
                                    lift: false,
                                  ),
                                ),
                              ),
                            if (comment.author.username.isNotEmpty)
                              TextSpan(
                                text: ' @${comment.author.username}',
                                style: MeetifyyFonts.interStyle(
                                  size: 13.4,
                                  height: 1.15,
                                  color: colors.textMuted,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textHeightBehavior: const TextHeightBehavior(
                          applyHeightToFirstAscent: false,
                          applyHeightToLastDescent: false,
                        ),
                      ),
                    ),
                  ),
                  if (timeAgo.isNotEmpty) ...[
                    const SizedBox(width: 4),
                    Text(
                      '·',
                      style: MeetifyyFonts.interStyle(
                        size: 13.4,
                        height: 1.15,
                        color: colors.textMuted.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      timeAgo,
                      style: MeetifyyFonts.interStyle(
                        size: 13.4,
                        height: 1.15,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              RichTextView(
                text: displayBody,
                mentions: displayMentions,
                linkHashtags: true,
                truncate: true,
                maxChars: 220,
                maxLines: 5,
                style: MeetifyyFonts.interStyle(
                  size: 14.8,
                  height: 1.45,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Pressable(
                    onTap: widget.onLike,
                    semanticLabel:
                        comment.isLiked ? 'Unlike comment' : 'Like comment',
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 42,
                        minHeight: 24,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          MeetifyyIcon(
                            comment.isLiked
                                ? PostActions.thumbUpSolid
                                : PostActions.thumbUpOutline,
                            size: 14,
                            color: comment.isLiked
                                ? activeLikeColor
                                : colors.textMuted,
                          ),
                          const SizedBox(width: 4.5),
                          Text(
                            '${comment.likesCount}',
                            style: MeetifyyFonts.interStyle(
                              size: 12.4,
                              height: 1.0,
                              weight: FontWeight.w600,
                              color: comment.isLiked
                                  ? activeLikeColor
                                  : colors.textMuted,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Pressable(
                    onTap: widget.onReply,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 24),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Center(
                          child: Text(
                            'Reply',
                            style: MeetifyyFonts.interStyle(
                              size: 12.4,
                              height: 1.0,
                              weight: FontWeight.w600,
                              color: widget.isReplying
                                  ? activeLikeColor
                                  : colors.textMuted,
                            ),
                          ),
                        ),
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

    final Color? highlightColor;
    if (_holding || _menuOpen) {
      highlightColor = colors.textMain.withValues(
        alpha: colors.isDark ? 0.09 : 0.06,
      );
    } else if (widget.isHighlighted) {
      highlightColor = colors.primaryInk.withValues(alpha: colors.isDark ? 0.16 : 0.12);
    } else if (widget.isReplying) {
      highlightColor = colors.primaryInk.withValues(alpha: colors.isDark ? 0.10 : 0.07);
    } else {
      highlightColor = null;
    }

    // Bleed the hold / menu / reply / highlight tint outside the row bounds so
    // activating any state never shifts layout.
    final content = Stack(
      clipBehavior: Clip.none,
      children: [
        if (highlightColor != null)
          Positioned(
            left: -8,
            right: -8,
            top: -6,
            bottom: -6,
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 140),
                curve: Curves.easeOut,
                decoration: BoxDecoration(
                  color: highlightColor,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        AnimatedScale(
          scale: _holding && !reduceMotion ? 0.985 : 1.0,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: row,
        ),
      ],
    );

    if (!hasMenuActions) return content;

    return Semantics(
      onLongPressHint: 'Open comment options',
      onLongPress: () => unawaited(
        _openContextMenu(
          globalPoint: null,
          isOwn: isOwn,
          canDelete: canDelete,
        ),
      ),
      // The long-press recogniser reports onLongPressCancel only when it
      // gives up itself; when another recogniser wins the arena (the screen's
      // pull-to-refresh, a scroll) Flutter just rejects it, silently. The raw
      // pointer events always arrive, so the hold ends with the finger.
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerUp: (_) => _cancelHoldPreview(),
        onPointerCancel: (_) => _cancelHoldPreview(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPressDown: (_) => _startHoldPreview(),
          onLongPressCancel: _cancelHoldPreview,
          onLongPressUp: _cancelHoldPreview,
          onLongPressStart: (details) => unawaited(
            _openContextMenu(
              globalPoint: details.globalPosition,
              isOwn: isOwn,
              canDelete: canDelete,
            ),
          ),
          child: content,
        ),
      ),
    );
  }
}
