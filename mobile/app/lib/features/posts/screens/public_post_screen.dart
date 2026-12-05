import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/session/redirect_intent.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/public_post_controller.dart';
import '../widgets/media_grid.dart';
import '../../../shared/errors/load_failed_state.dart';

/// Signed-out public view of a shared post (`features/posts/pages/PublicPostPage.jsx`).
///
/// Remembers `/post/:id` in [redirectIntentProvider] when the visitor taps
/// `"Log in"`, `"Sign up"`, or `"Join Meetifyy"` so after signing in they
/// land directly on the full post.
class PublicPostScreen extends ConsumerStatefulWidget {
  const PublicPostScreen({
    super.key,
    required this.postId,
  });

  final String postId;

  @override
  ConsumerState<PublicPostScreen> createState() => _PublicPostScreenState();
}

class _PublicPostScreenState extends ConsumerState<PublicPostScreen> {
  @override
  void initState() {
    super.initState();
    _rememberPostIntent();
  }

  @override
  void didUpdateWidget(covariant PublicPostScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.postId != widget.postId) {
      _rememberPostIntent();
    }
  }

  void _rememberPostIntent() {
    if (widget.postId.isNotEmpty) {
      ref.read(redirectIntentProvider).remember(Routes.post(widget.postId));
    }
  }

  void _goToLogin(BuildContext context) {
    _rememberPostIntent();
    context.go(Routes.login);
  }

  void _goToSignup(BuildContext context) {
    _rememberPostIntent();
    context.go(Routes.signup);
  }

  @override
  Widget build(BuildContext context) {
    final postId = widget.postId;
    final asyncPost = ref.watch(publicPostProvider(postId));
    final colors = context.colors;
    final media = MediaQuery.of(context);

    return ColoredBox(
      color: colors.bgMain,
      child: Column(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              border: Border(bottom: BorderSide(color: colors.borderLight)),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                media.padding.top + 10,
                16,
                10,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Pressable(
                        onTap: () => context.go(Routes.opening),
                        child: const FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Wordmark(height: 13.5),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Pressable(
                    onTap: () => _goToLogin(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      child: Text(
                        'Log in',
                        style: MeetifyyFonts.interStyle(
                          size: 13.5,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Pressable(
                    onTap: () => _goToSignup(context),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(Radii.full),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Text(
                          'Sign up',
                          style: MeetifyyFonts.interStyle(
                            size: 13,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: asyncPost.when(
              // A failure on screen stays up while it is retried.
              skipLoadingOnReload: true,
              loading: () => const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: PostPreviewSkeleton(),
                ),
              ),
              error: (error, _) {
                if (error is HttpFailure && error.isNotFound) {
                  return NotFoundState(
                    kind: NotFoundKind.post,
                    actionLabel: 'Back to home',
                    onAction: () => context.go(Routes.opening),
                  );
                }
                return LoadFailed(
                  error: error,
                  offlineMessage: 'This post will load when you are back online.',
                  title: 'Could not load shared post',
                  onRetry: () async {
                    ref.invalidate(publicPostProvider(postId));
                    await ref.read(publicPostProvider(postId).future);
                  },
                );
              },
              data: (shared) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  20,
                  16,
                  media.padding.bottom + 28,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PublicPostCard(
                          shared: shared,
                          onInteract: () => _goToLogin(context),
                        ),
                        const SizedBox(height: 16),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.bgWhite,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: colors.borderLight),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              children: [
                                Text(
                                  'Join your campus on Meetifyy',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 16,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Sign in to like, reply, and see more posts from students at your college.',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 13.4,
                                    height: 1.45,
                                    color: colors.textMuted,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ActionButton(
                                        label: 'Log in',
                                        tone: ActionButtonTone.secondary,
                                        onPressed: () => _goToLogin(context),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: ActionButton(
                                        label: 'Sign up',
                                        tone: ActionButtonTone.primary,
                                        onPressed: () => _goToSignup(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PublicPostCard extends StatelessWidget {
  const _PublicPostCard({
    required this.shared,
    required this.onInteract,
  });

  final PublicSharedPost shared;
  final VoidCallback onInteract;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final mediaItems = [
      for (final g in shared.gallery)
        PostMediaItem(
          rawSrc: g.url,
          type: 'image',
          width: g.width,
          height: g.height,
        ),
    ];

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
        boxShadow: Shadows.sm(colors),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                UserAvatar(
                  avatar: shared.authorAvatarUrl,
                  size: 40,
                  name: shared.shownAuthorName,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shared.shownAuthorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 14.8,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                      Text(
                        shared.communityName != null &&
                                shared.communityName!.isNotEmpty
                            ? 'in ${shared.communityName} · @${shared.authorUsername}'
                            : '@${shared.authorUsername}',
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          color: colors.textLight,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (shared.text.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              RichTextView(
                text: shared.text,
                truncate: false,
              ),
            ],
            if (mediaItems.isNotEmpty) ...[
              const SizedBox(height: 12),
              MediaGrid(
                postId: shared.id,
                items: mediaItems,
              ),
              if (shared.imageCount > shared.gallery.length) ...[
                const SizedBox(height: 6),
                Text(
                  '+${shared.imageCount - shared.gallery.length} more '
                  '${shared.imageCount - shared.gallery.length == 1 ? 'photo' : 'photos'} in this post',
                  style: MeetifyyFonts.interStyle(
                    size: 12.6,
                    weight: FontWeight.w500,
                    color: colors.textMuted,
                  ),
                ),
              ],
            ],
            if (shared.videoCount > 0) ...[
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.borderLight),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      MeetifyyIcon(
                        MeetifyyIcons.play,
                        size: 16,
                        color: colors.primaryInk,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          shared.videoCount == 1
                              ? 'This post contains a video.'
                              : 'This post contains ${shared.videoCount} videos.',
                          style: MeetifyyFonts.interStyle(
                            size: 13.2,
                            weight: FontWeight.w500,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            if (shared.isPoll) ...[
              const SizedBox(height: 12),
              Pressable(
                onTap: onInteract,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: colors.borderLight),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < shared.pollOptions.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.bgWhite,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: colors.border),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Text(
                                shared.pollOptions[i],
                                style: MeetifyyFonts.interStyle(
                                  size: 13.5,
                                  weight: FontWeight.w500,
                                  color: colors.textMain,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (shared.pollOptionCount > shared.pollOptions.length) ...[
                          const SizedBox(height: 8),
                          Text(
                            '+${shared.pollOptionCount - shared.pollOptions.length} more '
                            '${shared.pollOptionCount - shared.pollOptions.length == 1 ? 'option' : 'options'}',
                            style: MeetifyyFonts.interStyle(
                              size: 12.6,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            MeetifyyIcon(
                              MeetifyyIcons.barChart2,
                              size: 16,
                              color: colors.primaryInk,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Poll (${shared.pollOptionCount} options) · Sign in to vote',
                                style: MeetifyyFonts.interStyle(
                                  size: 12.8,
                                  weight: FontWeight.w600,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            Pressable(
              onTap: onInteract,
              child: Text(
                'Sign in to like, comment, or share this post',
                style: MeetifyyFonts.interStyle(
                  size: 13,
                  weight: FontWeight.w600,
                  color: colors.primaryInk,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
