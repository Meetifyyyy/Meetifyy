import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/social/follow_button.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/calendar_badge.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../crew/crew.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// Shared `.resultItem` shell (`SearchResultsRoute.module.css`).
class SearchResultShell extends StatelessWidget {
  const SearchResultShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(Radii.postCard),
        border: Border.all(color: colors.border, width: 0.75),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// User result card (`SearchResultsRoute.jsx` `UserRow`).
class SearchUserTile extends StatelessWidget {
  const SearchUserTile({
    super.key,
    required this.user,
    required this.onTap,
  });

  final SearchUserResult user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return SearchResultShell(
      child: Pressable(
        onTap: onTap,
        pressedScale: 1.0,
        pressedOpacity: 1.0,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13.6, vertical: 12.8),
          child: Row(
            children: [
              UserAvatar(
                avatar: user.avatar,
                size: 48,
                name: user.shownName,
              ),
              const SizedBox(width: 13.6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            user.shownName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 14.24,
                              height: 1.25,
                              weight: FontWeight.w600,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                        if (user.isCampusRep) ...[
                          const SizedBox(width: 4),
                          CollegeRepresentativeBadge(
                            collegeName: user.collegeName,
                            size: CollegeRepresentativeBadge.sm,
                          ),
                        ],
                      ],
                    ),
                    if (user.username.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        '@${user.username}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 12.8,
                          height: 1.25,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (user.username.isNotEmpty) ...[
                const SizedBox(width: 13.6),
                FollowButton(
                  targetUsername: user.username,
                  initialFollowing: user.isFollowing,
                  size: FollowButtonSize.sm,
                  height: 38,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _toSummaryText(String? raw) {
  if (raw == null) return '';
  return raw
      .replaceAll(RegExp(r'[\u200b\u2060\ufeff\u180e\u115f\u1160\u3164\uffa0\u2800]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Community result card (`SearchResultsRoute.jsx` `CommunityRow`).
class SearchCommunityTile extends ConsumerWidget {
  const SearchCommunityTile({
    super.key,
    required this.community,
    required this.onTap,
  });

  final SearchCommunityResult community;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final sources = loader.communitySources(community.avatar);
    final summary = _toSummaryText(community.description);
    final showDesc = summary.isNotEmpty &&
        summary.toLowerCase() != community.name.trim().toLowerCase();
    final letter = community.name.isNotEmpty
        ? community.name[0].toUpperCase()
        : 'C';

    final fallbackIcon = DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF2563EB), Color(0xFF7C3AED)],
        ),
      ),
      child: Center(
        child: Text(
          letter,
          style: MeetifyyFonts.interStyle(
            size: 17.6,
            weight: FontWeight.w700,
            color: const Color(0xFFFFFFFF),
          ),
        ),
      ),
    );

    final countLabel = community.memberCount == 1 ? 'member' : 'members';

    return SearchResultShell(
      child: Pressable(
        onTap: onTap,
        pressedScale: 1.0,
        pressedOpacity: 1.0,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13.6, vertical: 12.8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(17),
                child: SizedBox(
                  width: 62,
                  height: 62,
                  child: sources.isEmpty
                      ? fallbackIcon
                      : Image(
                          image: ResizeImage(
                            MediaImage(
                              ref: community.avatar!,
                              variant: 'search-community',
                              sources: sources,
                              loader: loader,
                            ),
                            width: 140,
                            height: 140,
                            policy: ResizeImagePolicy.fit,
                          ),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => fallbackIcon,
                        ),
                ),
              ),
              const SizedBox(width: 13.6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      community.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.24,
                        height: 1.25,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                    if (showDesc) ...[
                      const SizedBox(height: 4),
                      Text(
                        summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 13.12,
                          height: 1.35,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    // `.feedSub`: the Users icon (13 px), 0.35rem, the count.
                    Row(
                      children: [
                        MeetifyyIcon(MeetifyyIcons.users, size: 13, color: colors.textMuted),
                        const SizedBox(width: 5.6),
                        Flexible(
                          child: Text(
                            '${community.memberCount} $countLabel',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 12.8,
                              height: 1.25,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const List<String> _activityMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _formatActivityRange(SearchActivityResult a) {
  final startRaw = a.startDate ?? a.createdAt;
  if (startRaw == null || startRaw.trim().isEmpty) return '';
  final startD = DateTime.tryParse(startRaw.trim())?.toLocal();
  if (startD == null) return '';

  final endRaw = a.endDate;
  final endD = (endRaw != null && endRaw.trim().isNotEmpty
          ? DateTime.tryParse(endRaw.trim())?.toLocal()
          : null) ??
      startD.add(const Duration(hours: 1));

  String fmtDate(DateTime d) => '${_activityMonths[d.month - 1]} ${d.day}';
  String fmtTime(DateTime d) {
    final period = d.hour >= 12 ? 'PM' : 'AM';
    final h12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    return '$h12:$m $period';
  }

  final sd = fmtDate(startD);
  final st = fmtTime(startD);
  final ed = fmtDate(endD);
  final et = fmtTime(endD);
  if (sd == ed) return '$sd • $st – $et';
  return '$sd • $st - $ed • $et';
}

/// Activity result card matching `CrewCard.jsx` inside `.resultItem`.
class SearchActivityTile extends ConsumerStatefulWidget {
  const SearchActivityTile({
    super.key,
    required this.activity,
    required this.onTap,
  });

  final SearchActivityResult activity;
  final VoidCallback onTap;

  @override
  ConsumerState<SearchActivityTile> createState() => _SearchActivityTileState();
}

class _SearchActivityTileState extends ConsumerState<SearchActivityTile> {
  bool _reported = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final a = widget.activity;
    final userId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isOwn = userId != null && userId.isNotEmpty && a.hostId == userId;
    final dateBadgeTarget = a.startDate ?? a.createdAt;
    final truncatedTitle =
        a.title.length > 30 ? '${a.title.substring(0, 30)}..' : a.title;
    final visibleMembers = a.members.take(5).toList(growable: false);
    final attendeeCount =
        a.slotsFilled > visibleMembers.length ? a.slotsFilled : (visibleMembers.isNotEmpty ? visibleMembers.length : 1);
    final statusUpper = a.status.toUpperCase();
    final goingLabel = (statusUpper == 'ENDED' || statusUpper == 'CANCELLED')
        ? 'participated'
        : 'going';
    final timeRange = _formatActivityRange(a);

    final isSaved = ref.watch(
      savedActivitiesProvider.select((ids) => ids.contains(a.id)),
    );

    return SearchResultShell(
      child: Pressable(
        onTap: widget.onTap,
        pressedScale: 1.0,
        pressedOpacity: 1.0,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 90,
                height: 90,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    ActivityCoverImage(
                      seed: a.title.isNotEmpty ? a.title : a.id,
                      size: 90,
                      borderRadius: 18,
                      coverImage: a.coverImage,
                      coverColor: a.coverColor,
                    ),
                    if (dateBadgeTarget != null && dateBadgeTarget.isNotEmpty)
                      Positioned(
                        bottom: -8,
                        right: -2,
                        child: Transform.scale(
                          scale: 0.92,
                          alignment: Alignment.bottomRight,
                          child: CalendarBadge(
                            date: dateBadgeTarget,
                            size: CalendarBadgeSize.normal,
                            borderColor: colors.bgWhite,
                            borderWidth: 3.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 90),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                timeRange,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 10.88,
                                  weight: FontWeight.w500,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ),
                          PopoverMenuAnchor(
                            semanticLabel: 'Activity options',
                            menuChildren: [
                              if (!isOwn)
                                PopoverMenuItem(
                                  label: _reported
                                      ? 'Already reported'
                                      : 'Report activity',
                                  icon: MeetifyyIcons.flag,
                                  danger: false,
                                  enabled: !_reported,
                                  onSelected: () {
                                    unawaited(() async {
                                      final ok = await showReportSheet(
                                        context: context,
                                        targetType: ReportTargetType.activity,
                                        targetId: a.id,
                                        targetTitle: a.title,
                                        targetSubtitle:
                                            '${a.hostName} · ${a.location ?? ''}',
                                      );
                                      if (ok && mounted) {
                                        setState(() => _reported = true);
                                      }
                                    }());
                                  },
                                ),
                              PopoverMenuItem(
                                label: 'Share',
                                icon: MeetifyyIcons.share2,
                                onSelected: () => unawaited(
                                  showShareActivitySheet(
                                    context: context,
                                    activityId: a.id,
                                    title: a.title,
                                    coverImage: a.coverImage,
                                    coverColor: a.coverColor,
                                    startDateIso: dateBadgeTarget,
                                    timeLabel: timeRange,
                                    location: a.location,
                                  ),
                                ),
                              ),
                            ],
                            builder: (context, menu) => Pressable(
                              onTap: menu.toggle,
                              semanticLabel: 'More options',
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Center(
                                  child: MeetifyyIcon(
                                    menuLinesIcon,
                                    size: 20,
                                    color: colors.textLight,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Padding(
                        padding: const EdgeInsets.only(right: 40),
                        child: Text(
                          truncatedTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 19.2,
                            weight: FontWeight.w800,
                            height: 1.35,
                            letterSpacingEm: -0.02,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (visibleMembers.isNotEmpty) ...[
                            SizedBox(
                              width: 22.0 + (visibleMembers.length - 1) * 15.4,
                              height: 22,
                              child: Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  for (var i = visibleMembers.length - 1;
                                      i >= 0;
                                      i--)
                                    Positioned(
                                      left: i * 15.4,
                                      top: 0,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: colors.bgWhite,
                                            width: 2.0,
                                          ),
                                        ),
                                        child: UserAvatar(
                                          avatar: visibleMembers[i].avatar,
                                          size: 18,
                                          name: visibleMembers[i].displayName,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(
                              '$attendeeCount $goingLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeetifyyFonts.interStyle(
                                size: 11.52,
                                weight: FontWeight.w500,
                                color: colors.textLight,
                              ),
                            ),
                          ),
                          Pressable(
                            onTap: () => unawaited(
                              ref
                                  .read(savedActivitiesProvider.notifier)
                                  .toggle(a.id),
                            ),
                            semanticLabel:
                                isSaved ? 'Remove bookmark' : 'Save activity',
                            child: SizedBox(
                              width: 34,
                              height: 34,
                              child: Center(
                                child: MeetifyyIcon(
                                  MeetifyyIcons.bookmark,
                                  size: 16,
                                  strokeWidth: 2,
                                  color: isSaved
                                      ? colors.primaryInk
                                      : colors.textLight,
                                ),
                              ),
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
    );
  }
}

/// 6-card loading placeholder matching `SearchResultsRoute.module.css` `.skeletonCard`.
class SearchSkeleton extends StatelessWidget {
  const SearchSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 6; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14.4),
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(Radii.postCard),
              border: Border.all(color: colors.border, width: 0.75),
            ),
            child: const Row(
              children: [
                Skeleton.circle(size: 46),
                SizedBox(width: 13.6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FractionallySizedBox(
                        widthFactor: 0.40,
                        child: Skeleton.text(height: 16),
                      ),
                      SizedBox(height: 7.2),
                      FractionallySizedBox(
                        widthFactor: 0.65,
                        child: Skeleton.text(height: 13),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
