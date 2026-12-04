import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/icons/menu_lines_icon.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/richtext/rich_text_view.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/floating_glass_card.dart';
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
    this.embedded = false,
    this.hideCommunityTag = false,
    this.watchEntity = true,
    this.onTapPost,
    this.onCommentTap,
    this.onDeleted,
  });

  final Post post;
  final bool isDetailed;
  final bool embedded;
  final bool hideCommunityTag;

  /// When false (e.g. inside `_HomePostRow`, which already watches
  /// `postEntityProvider`), skips the duplicate Riverpod subscription.
  final bool watchEntity;
  final VoidCallback? onTapPost;
  final VoidCallback? onCommentTap;
  final VoidCallback? onDeleted;

  /// Staggered two-line menu glyph from `Post.jsx` (top full, bottom shorter).
  static const IconPathData twoLineMenuIcon = menuLinesIcon;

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
    final current = watchEntity ? (ref.watch(postEntityProvider(post.id)) ?? post) : post;
    final colors = context.colors;
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isOwnPost = userId != null && userId == current.author.id;
    final canDeletePost = current.canDelete ?? isOwnPost;
    final actions = ref.read(postActionsProvider);
    final timeLabel = formatTimeAgo(current.createdAt);
    final avatarRingColor = colors.isDark
        ? const Color.fromRGBO(255, 255, 255, 0.10)
        : const Color.fromRGBO(41, 37, 36, 0.08);

    final innerStack = Stack(
      children: [
        Padding(
          padding: isDetailed
              ? const EdgeInsets.fromLTRB(14, 14, 14, 10)
              : const EdgeInsets.all(15.52),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
                  // Header (`Post.module.css` lines 1340-1389)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Pressable(
                        onTap: () => _openProfile(context, current),
                        semanticLabel: '${current.author.shownName} profile',
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: avatarRingColor,
                              width: 1,
                            ),
                          ),
                          child: UserAvatar(
                            avatar: current.author.avatar,
                            size: 40.74,
                            name: current.author.shownName,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10.1),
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
                                        size: 15.05,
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
                            const SizedBox(height: 2),
                            _PostSubtitle(
                              post: current,
                              timeLabel: timeLabel,
                              hideCommunityTag: hideCommunityTag,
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
                          if (canDeletePost) ...[
                            const PopoverMenuSeparator(),
                            PopoverMenuItem(
                              label: 'Delete post',
                              icon: MeetifyyIcons.trash2,
                              danger: true,
                              onSelected: () =>
                                  unawaited(_confirmDelete(context, ref, current)),
                            ),
                          ],
                          if (!isOwnPost) ...[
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
                          pressedScale: 0.92,
                          semanticLabel: 'More options',
                          child: _PostMenuChip(colors: colors),
                        ),
                      ),
                    ],
                  ),

                  // Body text
                  if (current.content.trim().isNotEmpty) ...[
                    SizedBox(height: isDetailed ? 12 : 11.64),
                    RichTextView(
                      text: current.content,
                      mentions: current.mentions,
                      linkHashtags: true,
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

                  // Link preview (renders independently of media, matching `Post.jsx:408`)
                  if (current.linkPreview != null) ...[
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
                    SizedBox(height: current.poll != null ? 14 : 10),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: colors.borderLight),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Text(
                          formatDetailedDateTime(current.createdAt),
                          style: MeetifyyFonts.interStyle(
                            size: 12.6,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ] else
                    const SizedBox(height: 12),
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
                        unawaited(
                          context.openPage<void>(
                            Routes.post(post.id),
                            effect: PageEffect.centre,
                            data: Routes.toComment,
                          ),
                        );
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
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.bgWhite.withValues(alpha: 0.82),
                    borderRadius: isDetailed || embedded
                        ? null
                        : BorderRadius.circular(Radii.postCard),
                  ),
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

    // Floating glass card shell (`Post.module.css:1316-1338`), omitted when
    // embedded inside a container shell such as Search (.resultItem).
    // `clipChild: false` avoids a per-card ClipRRectLayer stencil pass on
    // Impeller (padded inner content and rounded MediaGrid/isDeleting stay
    // strictly inside the 24 px card radius).
    final cardContent = embedded
        ? innerStack
        : FloatingGlassCard(clipChild: false, child: innerStack);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _openPost(context),
      child: cardContent,
    );
  }
}

/// Round glass options chip matching `.post .menuBtn` (`Post.module.css:1366-1389`).
class _PostMenuChip extends StatelessWidget {
  const _PostMenuChip({required this.colors});

  final MeetifyyColors colors;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PostMenuChipPainter(
        baseColor: colors.isDark ? colors.bgAlt : colors.bgWhite,
        isDark: colors.isDark,
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      ),
      child: SizedBox(
        width: 33,
        height: 33,
        child: Center(
          child: MeetifyyIcon(
            PostCard.twoLineMenuIcon,
            size: 16.5,
            // White in dark mode, like the action counts (owner, 2026-11-25).
            color: colors.isDark ? const Color(0xFFFFFFFF) : colors.textMuted,
          ),
        ),
      ),
    );
  }
}

class _PostMenuChipPainter extends CustomPainter {
  const _PostMenuChipPainter({
    required this.baseColor,
    required this.isDark,
    required this.devicePixelRatio,
  });

  final Color baseColor;
  final bool isDark;
  final double devicePixelRatio;

  static final _cache = <(Color, bool, int, int, double), ui.Image>{};
  static final _imagePaint = Paint()..filterQuality = ui.FilterQuality.low;

  static ui.Image _bake(Color baseColor, bool isDark, Size size, double dpr) {
    final wPx = math.max(1, (size.width * dpr).ceil());
    final hPx = math.max(1, (size.height * dpr).ceil());
    final key = (baseColor, isDark, wPx, hPx, dpr);
    final hit = _cache[key];
    if (hit != null) return hit;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(dpr);
    final rect = Offset.zero & size;
    final radius = size.shortestSide / 2;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final strokeRect = RRect.fromRectAndRadius(
      rect.deflate(0.5),
      Radius.circular(radius - 0.5),
    );

    canvas.drawRRect(rrect, Paint()..color = baseColor);
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.45],
          colors: isDark
              ? const [
                  Color.fromRGBO(255, 255, 255, 0.07),
                  Color.fromRGBO(255, 255, 255, 0.0),
                ]
              : const [
                  Color.fromRGBO(255, 255, 255, 0.85),
                  Color.fromRGBO(255, 255, 255, 0.0),
                ],
        ).createShader(rect),
    );
    paintInsetShadows(
      canvas,
      rrect,
      [
        isDark
            ? const InsetShadow(0, 0, 10, Color.fromRGBO(0, 0, 0, 0.40))
            : const InsetShadow(0, 0, 8, Color.fromRGBO(41, 37, 36, 0.05)),
      ],
    );
    canvas.drawRRect(
      strokeRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = isDark
            ? const Color.fromRGBO(255, 255, 255, 0.08)
            : const Color.fromRGBO(41, 37, 36, 0.08),
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(wPx, hPx);
    picture.dispose();
    if (_cache.length >= 6) {
      final oldest = _cache.remove(_cache.keys.first);
      oldest?.dispose();
    }
    _cache[key] = image;
    return image;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final image = _bake(baseColor, isDark, size, devicePixelRatio);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      _imagePaint,
    );
  }

  @override
  bool shouldRepaint(_PostMenuChipPainter old) =>
      old.baseColor != baseColor ||
      old.isDark != isDark ||
      old.devicePixelRatio != devicePixelRatio;
}

class _PostSubtitle extends StatelessWidget {
  const _PostSubtitle({
    required this.post,
    required this.timeLabel,
    this.hideCommunityTag = false,
    required this.onTapCommunity,
    required this.onTapProfile,
  });

  final Post post;
  final String timeLabel;
  final bool hideCommunityTag;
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

    if (!hideCommunityTag &&
        community != null &&
        community.name.trim().isNotEmpty) {
      final highlightColor = colors.primaryInk;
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
