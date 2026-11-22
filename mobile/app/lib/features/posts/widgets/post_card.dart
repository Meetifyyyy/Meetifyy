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
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/post_actions_controller.dart';
import '../application/post_cache.dart';
import 'link_preview_card.dart';
import 'media_grid.dart';
import 'poll_card.dart';
import 'post_actions.dart';

/// Renders one post card (`features/posts/components/Post.jsx` + `Post.module.css`).
///
/// Mirrors the shipped Capacitor bundle's 0.97-zoomed geometry measured in
/// `mobile/docs/reference/home-and-posts.md`:
/// - Card: `borderRadius: 24`, `border: 1 px borderLight`, `padding: 15.52`
/// - Header: `38.8 × 38.8` `UserAvatar`, `10.18 px` gap, `14.55 px / w600` name,
///   optional `CollegeRepresentativeBadge`, `12.99 px` subtitle (`in Community · time`
///   or `@username · time`), and `31.04 × 31.04` 2-line options menu button.
/// - Body: `RichTextView` (`15.52 px / w450 / lh 1.6`, truncated unless [isDetailed]).
/// - Media / Link preview / Poll.
/// - Detailed timestamp row when [isDetailed] is true.
/// - [PostActions] footer (`40.73 px` tall).
class PostCard extends ConsumerWidget {
  const PostCard({
    super.key,
    required this.post,
    this.isDetailed = false,
    this.onTapPost,
    this.onCommentTap,
    this.onDeleted,
  });

  final Post post;
  final bool isDetailed;
  final VoidCallback? onTapPost;
  final VoidCallback? onCommentTap;
  final VoidCallback? onDeleted;

  /// Two horizontal lines menu glyph from `Post.jsx`.
  static const IconPathData twoLineMenuIcon = IconPathData(
    name: 'twoLineMenu',
    viewBox: Rect.fromLTWH(0, 0, 24, 24),
    defaultStrokeWidth: 2,
    elements: [
      IconElement(
        d: 'M4 8.5h16M4 15.5h16',
        stroke: IconPaint.current,
        strokeWidth: 2,
        inheritsStrokeWidth: true,
        cap: StrokeCap.round,
      ),
    ],
  );

  void _openPost(BuildContext context) {
    if (isDetailed || post.isDeleting) return;
    if (onTapPost != null) {
      onTapPost!();
      return;
    }
    unawaited(
      context.openPage<void>(
        Routes.post(post.id),
        effect: PageEffect.centre,
      ),
    );
  }

  void _openProfile(BuildContext context, Post current) {
    if (current.author.username.isEmpty) return;
    unawaited(
      context.openPage<void>(
        Routes.userProfile(current.author.username),
        effect: PageEffect.centre,
      ),
    );
  }

  void _openCommunity(BuildContext context, Post current) {
    final community = current.community;
    if (community == null || community.id.isEmpty) return;
    unawaited(
      context.openPage<void>(
        Routes.community(community.id),
        effect: PageEffect.centre,
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    Post current,
  ) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Delete Post?',
      description:
          'Are you sure you want to delete this post? This action cannot be undone.',
      confirmText: 'Delete',
      destructive: true,
      icon: MeetifyyIcons.trash2,
    );
    if (!confirmed) return;
    final deleted = await ref.read(postActionsProvider).deletePost(current);
    if (deleted) {
      onDeleted?.call();
    }
  }

  void _openReport(BuildContext context, Post current) {
    unawaited(
      showReportSheet(
        context: context,
        targetType: ReportTargetType.post,
        targetId: current.id,
        targetTitle: current.author.shownName,
        targetSubtitle: '@${current.author.username}',
        targetSnippet: current.content,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(postEntityProvider(post.id)) ?? post;
    final colors = context.colors;
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isOwnPost = userId != null && userId == current.author.id;
    final actions = ref.read(postActionsProvider);
    final timeLabel = formatTimeAgo(current.createdAt);

    final innerStack = Stack(
      children: [
        Padding(
          padding: isDetailed
              ? const EdgeInsets.fromLTRB(14, 16, 14, 12)
              : const EdgeInsets.all(15.52),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                  // Header
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Pressable(
                        onTap: () => _openProfile(context, current),
                        semanticLabel: '${current.author.shownName} profile',
                        child: UserAvatar(
                          avatar: current.author.avatar,
                          size: 38.8,
                          name: current.author.shownName,
                        ),
                      ),
                      const SizedBox(width: 10.18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: GestureDetector(
                                    onTap: () => _openProfile(context, current),
                                    child: Text(
                                      current.author.shownName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.55,
                                        weight: FontWeight.w600,
                                        letterSpacingEm: -0.01,
                                        height: 1.25,
                                        color: colors.textMain,
                                      ),
                                    ),
                                  ),
                                ),
                                if (current.author.isCollegeRepresentative) ...[
                                  const SizedBox(width: 4),
                                  CollegeRepresentativeBadge(
                                    collegeName: current.author.collegeName,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 1.5),
                            _PostSubtitle(
                              post: current,
                              timeLabel: timeLabel,
                              onTapCommunity: () => _openCommunity(context, current),
                              onTapProfile: () => _openProfile(context, current),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      PopoverMenuAnchor(
                        semanticLabel: 'Post options',
                        menuChildren: [
                          PopoverMenuItem(
                            label: current.isBookmarked ? 'Unsave' : 'Save',
                            icon: MeetifyyIcons.bookmark,
                            onSelected: () => actions.toggleSave(current),
                          ),
                          if (isOwnPost) ...[
                            const PopoverMenuSeparator(),
                            PopoverMenuItem(
                              label: 'Delete post',
                              icon: MeetifyyIcons.trash2,
                              danger: true,
                              onSelected: () =>
                                  unawaited(_confirmDelete(context, ref, current)),
                            ),
                          ] else ...[
                            const PopoverMenuSeparator(),
                            PopoverMenuItem(
                              label: 'Report',
                              icon: MeetifyyIcons.flag,
                              danger: true,
                              onSelected: () => _openReport(context, current),
                            ),
                          ],
                        ],
                        builder: (context, menu) => Pressable(
                          onTap: menu.toggle,
                          semanticLabel: 'More options',
                          child: SizedBox(
                            width: 31.04,
                            height: 31.04,
                            child: Center(
                              child: MeetifyyIcon(
                                twoLineMenuIcon,
                                size: 17.45,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  // Body text
                  if (current.content.trim().isNotEmpty) ...[
                    SizedBox(height: isDetailed ? 12 : 11.64),
                    RichTextView(
                      text: current.content,
                      truncate: !isDetailed,
                      style: isDetailed
                          ? MeetifyyFonts.interStyle(
                              size: 16.5,
                              height: 1.5,
                              weight: FontWeight.w400,
                              color: colors.textMain,
                            )
                          : null,
                      onTapBackground: isDetailed ? null : () => _openPost(context),
                    ),
                  ],

                  // Media attachments
                  if (current.media.isNotEmpty) ...[
                    SizedBox(height: isDetailed ? 12 : 11.64),
                    MediaGrid(
                      postId: current.id,
                      items: current.media,
                      onReport: isOwnPost ? null : () => _openReport(context, current),
                    ),
                  ],

                  // Link preview (shown when no media is attached)
                  if (current.media.isEmpty && current.linkPreview != null) ...[
                    SizedBox(height: isDetailed ? 12 : 11.64),
                    LinkPreviewCard(preview: current.linkPreview!),
                  ],

                  // Poll
                  if (current.poll != null) ...[
                    SizedBox(height: isDetailed ? 12 : 11.64),
                    PollCard(
                      poll: current.poll!,
                      viewerId: userId,
                      disabled: current.isDeleting,
                      onVote: (optionId) =>
                          unawaited(actions.votePoll(current, optionId)),
                    ),
                  ],

                  // Detailed date-time stamp on /post/:id with hairline divider
                  // so PostActions sits midway between the two dividers
                  // (`Post.module.css` `.postDetailed > .postExactTime`).
                  if (isDetailed) ...[
                    SizedBox(height: current.poll != null ? 16 : 12),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: colors.borderLight),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          formatDetailedDateTime(current.createdAt),
                          style: MeetifyyFonts.interStyle(
                            size: 12.6,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ] else
                    const SizedBox(height: 13.58),
                  PostActions(
                    isLiked: current.isLiked,
                    likesCount: current.likesCount,
                    commentsCount: current.commentsCount,
                    disabled: current.isDeleting,
                    onLike: () => actions.toggleLike(current),
                    onComment: () {
                      if (onCommentTap != null) {
                        onCommentTap!();
                      } else {
                        _openPost(context);
                      }
                    },
                    onShare: () => unawaited(
                      showSharePostSheet(context: context, post: current),
                    ),
                  ),
                ],
              ),
            ),

            if (current.isDeleting)
              Positioned.fill(
                child: ColoredBox(
                  color: colors.bgWhite.withValues(alpha: 0.82),
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const MeetifyySpinner(size: 18),
                        const SizedBox(width: 10),
                        Text(
                          'Deleting post…',
                          style: MeetifyyFonts.interStyle(
                            size: 13.8,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );

    // On /post/:id (`PostView.module.css` `.postViewMain > div`), the post is
    // rendered seamlessly on the screen's surface with a bottom hairline
    // instead of inside a rounded card box.
    if (isDetailed) {
      return DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: colors.borderLight)),
        ),
        child: innerStack,
      );
    }

    final cardContent = DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
        boxShadow: Shadows.sm(colors),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: innerStack,
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _openPost(context),
      child: cardContent,
    );
  }
}

class _PostSubtitle extends StatelessWidget {
  const _PostSubtitle({
    required this.post,
    required this.timeLabel,
    required this.onTapCommunity,
    required this.onTapProfile,
  });

  final Post post;
  final String timeLabel;
  final VoidCallback onTapCommunity;
  final VoidCallback onTapProfile;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final community = post.community;
    final baseStyle = MeetifyyFonts.interStyle(
      size: 12.99,
      height: 1.25,
      color: colors.textLight,
    );

    if (community != null && community.name.trim().isNotEmpty) {
      final highlightColor =
          colors.isDark ? const Color(0xFF3B82F6) : colors.primary;
      return GestureDetector(
        onTap: onTapCommunity,
        child: Text.rich(
          TextSpan(
            style: baseStyle,
            children: [
              TextSpan(
                text: community.name.trim(),
                style: baseStyle.copyWith(
                  fontWeight: FontWeight.w700,
                  color: highlightColor,
                ),
              ),
              if (timeLabel.isNotEmpty) TextSpan(text: ' · $timeLabel'),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    final handle = post.author.username.isNotEmpty ? '@${post.author.username}' : '';
    final joined = [
      if (handle.isNotEmpty) handle,
      if (timeLabel.isNotEmpty) timeLabel,
    ].join(' · ');

    return GestureDetector(
      onTap: onTapProfile,
      child: Text(
        joined,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: baseStyle,
      ),
    );
  }
}
