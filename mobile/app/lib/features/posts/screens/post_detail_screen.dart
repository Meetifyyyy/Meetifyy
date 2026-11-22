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

/// Signed-in `/post/:id` screen (`features/feed/components/post/PostView.jsx`
/// + `PostView.module.css`).
///
/// Matches the Capacitor app's full-bleed phone layout:
/// - No bottom navigation bar (`Routes.hidesBottomNav`).
/// - One continuous screen surface (`colors.surfaceScreen`: `#000000` dark,
///   `#FFFFFF` light) with no card wrappers around the post or comments.
/// - Sticky top bar with left-aligned transparent back chevron + `"Post"` title
///   (`19 px / w700`) and a bottom `1 px` hairline.
/// - Flat detailed [PostCard] separated from the Instagram-style 2-level
///   [CommentTreeView] by a subtle hairline.
/// - Floating bottom [ReplyDock] riding above the navigation bar and lifting
///   smoothly with the IME via [KeyboardLift].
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
  String? _lastAutoMention;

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

  void _focusPostComment() {
    ref.read(postDetailProvider(widget.postId).notifier).setReplyTo(null);
    _commentFocus.requestFocus();
  }

  void _startReply(Comment target) {
    ref.read(postDetailProvider(widget.postId).notifier).setReplyTo(target);
    final currentUserId = ref.read(sessionControllerProvider).user?.id;
    final username = target.author.username;
    final isOwn = username.isEmpty || target.author.id == currentUserId;
    final prev = _lastAutoMention;
    _lastAutoMention = isOwn ? null : username;

    if (!isOwn) {
      var text = _commentController.text;
      if (prev != null && text.trim() == '@$prev') {
        text = '';
      }
      final tag = '@$username';
      if (!text.trimLeft().toLowerCase().startsWith(tag.toLowerCase())) {
        final next = text.trimLeft().isEmpty ? '$tag ' : '$tag ${text.trimLeft()}';
        _commentController.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      }
    }
    _commentFocus.requestFocus();
  }

  Future<void> _submitComment() async {
    final text = _commentController.text;
    if (text.trim().isEmpty) return;
    final ok = await ref
        .read(postDetailProvider(widget.postId).notifier)
        .addComment(text);
    if (ok && mounted) {
      _lastAutoMention = null;
      _commentController.clear();
      _commentFocus.unfocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(postDetailProvider(widget.postId));
    final notifier = ref.read(postDetailProvider(widget.postId).notifier);
    final deletedIds = ref.watch(deletedPostIdsProvider);
    final isVerified = ref.watch(
      sessionControllerProvider.select((s) => s.user?.isVerified ?? false),
    );
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final screenSize = MediaQuery.sizeOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final surface = colors.surfaceScreen(screenSize.width);

    if (detail.notFound || deletedIds.contains(widget.postId)) {
      return NotFoundState(
        kind: NotFoundKind.post,
        onAction: _goBack,
      );
    }

    final post = detail.post;
    const barContentHeight = 52.0;
    final topBarHeight = viewPadding.top + barContentHeight;
    final navInset = viewPadding.bottom;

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
        surface: PullSurface.sheet,
        onRefresh: notifier.refresh,
        child: ListView(
          padding: EdgeInsets.only(bottom: navInset + 84),
          children: [
            PostCard(
              post: post,
              isDetailed: true,
              onCommentTap: _focusPostComment,
              onDeleted: _goBack,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CommentTreeView(
                    threads: threads,
                    postAuthorId: post.author.id,
                    replyTargetId: detail.replyTo?.id,
                    onReply: _startReply,
                    onLike: notifier.toggleCommentLike,
                    onDelete: (c) => unawaited(notifier.deleteComment(c.id)),
                  ),
                  if (detail.hasMoreComments) ...[
                    const SizedBox(height: 12),
                    Center(
                      child: detail.loadingMoreComments
                          ? const MeetifyySpinner(size: 18)
                          : Pressable(
                              onTap: () =>
                                  unawaited(notifier.loadMoreComments()),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius:
                                      BorderRadius.circular(Radii.full),
                                  border: Border.all(color: colors.border),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    'Load more comments',
                                    style: MeetifyyFonts.interStyle(
                                      size: 13.4,
                                      weight: FontWeight.w600,
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    } else {
      body = const SizedBox.shrink();
    }

    return ColoredBox(
      color: surface,
      child: Stack(
        children: [
          Positioned.fill(
            top: topBarHeight,
            child: body,
          ),
          // Sticky top bar matching PostView.module.css (.postViewTopbar):
          // left-aligned transparent back chevron + "Post" heading + hairline.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topBarHeight,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                border: Border(bottom: BorderSide(color: colors.borderLight)),
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  top: viewPadding.top,
                  left: 8,
                  right: 14,
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back',
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.chevronLeft,
                            size: 21,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Post',
                      style: MeetifyyFonts.interStyle(
                        size: 18.8,
                        weight: FontWeight.w700,
                        letterSpacingEm: -0.015,
                        color: colors.textMain,
                      ),
                    ),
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
                        color: surface,
                        border:
                            Border(top: BorderSide(color: colors.borderLight)),
                      ),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          8,
                          12,
                          8 + navInset,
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
