import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/post_cache.dart';
import '../application/post_detail_controller.dart';
import '../widgets/comment_node.dart';
import '../widgets/post_card.dart';
import '../widgets/reply_dock.dart';

/// Signed-in `/post/:id` screen (`features/posts/pages/PostDetailRoute.jsx` +
/// `features/posts/components/PostView.jsx`).
///
/// Matches the reference layout in `mobile/docs/reference/home-and-posts.md` §2:
/// - Sticky top bar (`54 px + safeTop`) with `36 × 36` circular back button and
///   centered `"Post"` title (`16 px / w700`).
/// - Detailed [PostCard] (`isDetailed: true`).
/// - `"Comments"` section header + 2-level flattened [CommentTreeView].
/// - Fixed bottom [ReplyDock] (or [VerificationGate] banner if unverified).
class PostDetailScreen extends ConsumerStatefulWidget {
  const PostDetailScreen({
    super.key,
    required this.postId,
  });

  final String postId;

  @override
  ConsumerState<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends ConsumerState<PostDetailScreen> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocus = FocusNode();

  @override
  void dispose() {
    _commentController.dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  void _startReply(Comment target) {
    ref.read(postDetailProvider(widget.postId).notifier).setReplyTo(target);
    _commentFocus.requestFocus();
  }

  Future<void> _submitComment() async {
    final text = _commentController.text;
    if (text.trim().isEmpty) return;
    final ok = await ref
        .read(postDetailProvider(widget.postId).notifier)
        .addComment(text);
    if (ok && mounted) {
      _commentController.clear();
      _commentFocus.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(postDetailProvider(widget.postId));
    final notifier = ref.read(postDetailProvider(widget.postId).notifier);
    final deletedIds = ref.watch(deletedPostIdsProvider);
    final isVerified =
        ref.watch(sessionControllerProvider.select((s) => s.user?.isVerified ?? false));
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final media = MediaQuery.of(context);

    if (detail.notFound || deletedIds.contains(widget.postId)) {
      return NotFoundState(
        kind: NotFoundKind.post,
        onAction: _goBack,
      );
    }

    final post = detail.post;
    final topBarHeight = media.padding.top + 54;
    final bottomNavPadding = media.padding.bottom;

    Widget body;
    if (post == null && detail.loading) {
      body = const Padding(
        padding: EdgeInsets.all(16),
        child: PostPreviewSkeleton(),
      );
    } else if (post == null && detail.error != null) {
      body = !online
          ? OfflineScreen(onBack: _goBack)
          : ErrorState(
              title: 'Could not load post',
              message: 'Please check your connection and try again.',
              onRetry: () => unawaited(notifier.refresh()),
            );
    } else if (post != null) {
      final threads = detail.threads;
      body = AppPullToRefresh(
        onRefresh: notifier.refresh,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            8,
            10,
            8,
            bottomNavPadding + 92,
          ),
          children: [
            PostCard(
              post: post,
              isDetailed: true,
              onCommentTap: _commentFocus.requestFocus,
              onDeleted: _goBack,
            ),
            const SizedBox(height: 12),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: colors.borderLight),
              ),
              child: Padding(
                padding: const EdgeInsets.all(15.52),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Comments',
                          style: MeetifyyFonts.interStyle(
                            size: 15,
                            weight: FontWeight.w700,
                            color: colors.textMain,
                          ),
                        ),
                        if (post.commentsCount > 0) ...[
                          const SizedBox(width: 6),
                          Text(
                            '(${post.commentsCount})',
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w600,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),
                    CommentTreeView(
                      threads: threads,
                      postAuthorId: post.author.id,
                      onReply: _startReply,
                      onLike: notifier.toggleCommentLike,
                      onDelete: (c) => unawaited(notifier.deleteComment(c.id)),
                    ),
                    if (detail.hasMoreComments) ...[
                      const SizedBox(height: 14),
                      Center(
                        child: detail.loadingMoreComments
                            ? const MeetifyySpinner(size: 18)
                            : Pressable(
                                onTap: () => unawaited(notifier.loadMoreComments()),
                                child: Text(
                                  'Load more comments',
                                  style: MeetifyyFonts.interStyle(
                                    size: 13,
                                    weight: FontWeight.w600,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    } else {
      body = const SizedBox.shrink();
    }

    return ColoredBox(
      color: colors.surfaceScreen(media.size.width),
      child: Stack(
        children: [
          Positioned.fill(
            top: topBarHeight,
            child: body,
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topBarHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceScreen(media.size.width),
                border: Border(bottom: BorderSide(color: colors.borderLight)),
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  top: media.padding.top,
                  left: 12,
                  right: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back',
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: colors.bgSoft,
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: MeetifyyIcon(
                          MeetifyyIcons.chevronLeft,
                          size: 20,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                    Text(
                      'Post',
                      style: MeetifyyFonts.interStyle(
                        size: 16,
                        weight: FontWeight.w700,
                        letterSpacingEm: -0.01,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(width: 36, height: 36),
                  ],
                ),
              ),
            ),
          ),
          if (post != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: isVerified
                  ? ReplyDock(
                      controller: _commentController,
                      focusNode: _commentFocus,
                      replyTo: detail.replyTo,
                      submitting: detail.submittingComment,
                      onCancelReply: () => notifier.setReplyTo(null),
                      onSubmit: () => unawaited(_submitComment()),
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.surfaceScreen(media.size.width),
                        border: Border(top: BorderSide(color: colors.borderLight)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          8,
                          12,
                          8 + bottomNavPadding,
                        ),
                        child: const VerificationGate(
                          message: 'Verify your account to comment on posts.',
                          child: SizedBox.shrink(),
                        ),
                      ),
                    ),
            ),
        ],
      ),
    );
  }
}
