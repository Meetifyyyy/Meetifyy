import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/session/verification_state.dart';
import '../../../core/storage/drafts_store.dart';
import '../../../core/utils/mentions.dart';
import '../../../core/utils/text_limit.dart';
import '../../../shared/gates/verification_gate.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/post_cache.dart';
import '../application/post_detail_controller.dart';
import '../widgets/comment_node.dart';
import '../widgets/post_card.dart';
import '../widgets/reply_dock.dart';
import '../../../core/network/retry_hint.dart';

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
    this.highlightCommentId,
    this.commenting = false,
  });

  final String postId;

  /// Opened by the Comment button: the keyboard opens once the page is in.
  final bool commenting;

  /// Optional comment ID to scroll into view and briefly highlight
  /// (e.g. opened from a notification or `#comment-<id>` deep link).
  final String? highlightCommentId;

  @override
  ConsumerState<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends ConsumerState<PostDetailScreen> {
  final TextEditingController _commentController = TextEditingController();
  final FocusNode _commentFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final Map<String, PostAuthor> _mentionedUsers = <String, PostAuthor>{};
  final Map<String, GlobalKey> _commentKeys = <String, GlobalKey>{};
  String? _lastAutoMention;
  Timer? _draftTimer;
  bool _restoringDraft = false;
  String? _scrolledToHighlightId;

  String get _draftKey => 'comment:${widget.postId}';
  String? get _userId => ref.read(sessionControllerProvider).user?.id;

  @override
  void initState() {
    super.initState();
    _commentController.addListener(_onCommentChanged);
    _scrollController.addListener(_onScroll);
    unawaited(_restoreDraft());
    if (widget.commenting) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openToComment());
    }
  }

  void _openToComment() {
    if (!mounted) return;
    final opening = ModalRoute.of(context)?.animation;
    if (opening == null || opening.isCompleted) return openKeyboard(_commentFocus);
    void opened(AnimationStatus status) {
      if (status == AnimationStatus.forward) return;
      opening.removeStatusListener(opened);
      if (mounted && status == AnimationStatus.completed) openKeyboard(_commentFocus);
    }

    opening.addStatusListener(opened);
  }

  @override
  void didUpdateWidget(covariant PostDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      _draftTimer?.cancel();
      _mentionedUsers.clear();
      _commentKeys.clear();
      _lastAutoMention = null;
      _scrolledToHighlightId = null;
      _commentController.clear();
      unawaited(_restoreDraft());
    } else if (oldWidget.highlightCommentId != widget.highlightCommentId) {
      _scrolledToHighlightId = null;
    }
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    _commentController
      ..removeListener(_onCommentChanged)
      ..dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _restoreDraft() async {
    final userId = _userId;
    if (userId == null) return;
    final store = ref.read(draftsStoreProvider);
    await store.warm();
    if (!mounted) return;
    final saved = store.readSync(userId, _draftKey);
    if (saved == null || saved.isEmpty || _commentController.text.isNotEmpty) {
      return;
    }
    _restoringDraft = true;
    try {
      for (final m in saved.mentions) {
        if (m.userId.isNotEmpty && m.username.isNotEmpty) {
          _mentionedUsers[m.username.toLowerCase()] = PostAuthor(
            id: m.userId,
            username: m.username,
            displayName: m.username,
          );
        }
      }
      _commentController.value = TextEditingValue(
        text: saved.text,
        selection: TextSelection.collapsed(offset: saved.text.length),
      );
    } finally {
      _restoringDraft = false;
    }
  }

  void _onCommentChanged() {
    if (_restoringDraft) return;
    _scheduleDraftSave(_commentController.text);
  }

  void _scheduleDraftSave(String text) {
    _draftTimer?.cancel();
    final userId = _userId;
    if (userId == null) return;
    final mentions = extractStructuredMentions(text, _mentionedUsers);
    final key = _draftKey;
    final store = ref.read(draftsStoreProvider);
    _draftTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(
        store.save(
          userId,
          key,
          text,
          mentions: mentions,
          maxLength: commentMaxChars,
        ),
      );
    });
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 320) {
      final detail = ref.read(postDetailProvider(widget.postId));
      if (detail.hasMoreComments && !detail.loadingMoreComments) {
        unawaited(
          ref.read(postDetailProvider(widget.postId).notifier).loadMoreComments(),
        );
      }
    }
  }

  void _recordMention(PostAuthor user) {
    if (user.id.isEmpty || user.username.isEmpty) return;
    _mentionedUsers[user.username.toLowerCase()] = user;
    _scheduleDraftSave(_commentController.text);
  }

  void _maybeScrollToHighlight(List<Comment> comments) {
    final targetId = widget.highlightCommentId;
    if (targetId == null ||
        targetId.isEmpty ||
        _scrolledToHighlightId == targetId) {
      return;
    }
    if (!comments.any((c) => c.id == targetId)) return;
    _commentKeys.putIfAbsent(targetId, GlobalKey.new);
    _scrolledToHighlightId = targetId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _commentKeys[targetId]?.currentContext;
      if (ctx == null) return;
      unawaited(
        Scrollable.ensureVisible(
          ctx,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 260),
          alignment: 0.25,
        ),
      );
    });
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
    openKeyboard(_commentFocus);
  }

  void _startReply(Comment target) {
    ref.read(postDetailProvider(widget.postId).notifier).setReplyTo(target);
    final currentUserId = ref.read(sessionControllerProvider).user?.id;
    final username = target.author.username;
    final isOwn = username.isEmpty || target.author.id == currentUserId;
    final prev = _lastAutoMention;
    _lastAutoMention = isOwn ? null : username;

    if (!isOwn) {
      _mentionedUsers[username.toLowerCase()] = target.author;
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
    openKeyboard(_commentFocus);
  }

  Future<void> _submitComment() async {
    final text = _commentController.text;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final mentions = extractStructuredMentions(trimmed, _mentionedUsers);
    final ok = await ref
        .read(postDetailProvider(widget.postId).notifier)
        .addComment(trimmed, mentions: mentions);
    if (ok && mounted) {
      _draftTimer?.cancel();
      _lastAutoMention = null;
      _mentionedUsers.clear();
      _commentController.clear();
      _commentFocus.unfocus();
      await ref.read(draftsStoreProvider).clearDraft(_userId, _draftKey);
    }
  }

  @override
  Widget build(BuildContext context) {
    final detail = ref.watch(postDetailProvider(widget.postId));
    final notifier = ref.read(postDetailProvider(widget.postId).notifier);
    final deletedIds = ref.watch(deletedPostIdsProvider);
    final verification = ref.watch(verificationStateProvider);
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
      body = ListView(
        padding: EdgeInsets.only(bottom: navInset + 84),
        children: const [
          _PostContentSkeleton(),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: CommentsSkeleton(),
          ),
        ],
      );
    } else if (post == null && detail.error != null) {
      body = !online
          ? OfflineScreen(onBack: _goBack)
          : ErrorState(
              title: 'Could not load post',
              message: retryHint(detail.error),
              onRetry: () => unawaited(notifier.refresh()),
            );
    } else if (post != null) {
      final threads = detail.threads;
      _maybeScrollToHighlight(detail.comments);
      body = AppPullToRefresh(
        surface: PullSurface.sheet,
        // The post card starts flush with the top bar: keep the ring clear of it.
        ringGap: 14,
        onRefresh: notifier.refresh,
        child: KeyboardPadding.beyond(base: navInset, child: ListView(
          controller: _scrollController,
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
                  const SizedBox(height: 10),
                  if (detail.loadingComments)
                    const CommentsSkeleton()
                  else ...[
                    CommentTreeView(
                      threads: threads,
                      postAuthorId: post.author.id,
                      replyTargetId: detail.replyTo?.id,
                      highlightCommentId: widget.highlightCommentId,
                      commentKeys: _commentKeys,
                      onReply: _startReply,
                      onLike: notifier.toggleCommentLike,
                      onDelete: (c) =>
                          unawaited(notifier.deleteComment(c.id)),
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
                                    border:
                                        Border.all(color: colors.border),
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
                                        color: colors.primaryInk,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        )),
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
          // left-aligned transparent back chevron + "Post" heading, borderless.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topBarHeight,
            child: ColoredBox(
              color: surface,
              child: Padding(
                padding: EdgeInsets.only(
                  top: viewPadding.top,
                  left: 12,
                  right: 14,
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back',
                      pressedScale: 0.94,
                      pressedOpacity: 1,
                      child: SizedBox.square(
                        dimension: 36,
                        child: GlassSurface(
                          shape: GlassShape.circle,
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.chevronLeft,
                              size: 20,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Post',
                      style: MeetifyyFonts.interStyle(
                        size: 19,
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
              // Unknown (loading, saved profile) keeps the reply dock: the
              // server still refuses an unverified comment, and the "verify"
              // box shows only once the app knows.
              child: !verification.isKnownNotVerified
                  ? ReplyDock(
                      controller: _commentController,
                      focusNode: _commentFocus,
                      replyTo: detail.replyTo,
                      submitting: detail.submittingComment,
                      onMentionSelected: _recordMention,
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

/// Simple full-bleed post placeholder for cold permalink opens (`PostView.jsx`
/// `PostContentSkeleton`).
class _PostContentSkeleton extends StatelessWidget {
  const _PostContentSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colors.borderLight)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Skeleton.circle(size: 38.8),
                  SizedBox(width: 10.18),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Skeleton.text(width: 136, height: 14),
                      SizedBox(height: 6),
                      Skeleton.text(width: 88, height: 11),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Skeleton(width: constraints.maxWidth, height: 14, radius: 4),
              const SizedBox(height: 10),
              Skeleton(width: constraints.maxWidth * 0.92, height: 14, radius: 4),
              const SizedBox(height: 10),
              Skeleton(width: constraints.maxWidth * 0.60, height: 14, radius: 4),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

/// Simple 3-row comment list placeholder while comments load (`PostView.jsx`
/// `CommentsSkeleton`). Mirrors `CommentNodeView`'s exact `38.8 px` avatar,
/// `8 px` gap, header row, and varied body lines.
class CommentsSkeleton extends StatelessWidget {
  const CommentsSkeleton({super.key});

  static const _rows = <({double name, double handle, List<double> lines})>[
    (name: 84, handle: 64, lines: [0.92, 0.58]),
    (name: 104, handle: 72, lines: [0.74]),
    (name: 68, handle: 56, lines: [0.96, 0.81]),
  ];

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(child: Semantics(
      label: 'Loading comments',
      liveRegion: true,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _rows.length; i++) ...[
                if (i > 0) const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Skeleton.circle(size: 38.8),
                    const SizedBox(width: 8),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) => Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 16,
                              child: Row(
                                children: [
                                  Skeleton(
                                    width: _rows[i].name,
                                    height: 12,
                                    radius: 4,
                                  ),
                                  const SizedBox(width: 8),
                                  Skeleton(
                                    width: _rows[i].handle,
                                    height: 10,
                                    radius: 4,
                                  ),
                                  const SizedBox(width: 8),
                                  const Skeleton(
                                    width: 22,
                                    height: 10,
                                    radius: 4,
                                  ),
                                ],
                              ),
                            ),
                            for (final widthFrac in _rows[i].lines) ...[
                              const SizedBox(height: 6),
                              Skeleton(
                                width: constraints.maxWidth * widthFrac,
                                height: 12,
                                radius: 4,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    ));
  }
}
