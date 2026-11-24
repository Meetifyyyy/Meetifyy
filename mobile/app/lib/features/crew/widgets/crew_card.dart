import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/calendar_badge.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';

/// Activity card matching Capacitor's `CrewCard.jsx` + `CrewCard.module.css`.
class CrewCard extends ConsumerStatefulWidget {
  const CrewCard({
    super.key,
    required this.activity,
    required this.onTap,
  });

  final CrewActivity activity;
  final VoidCallback onTap;

  @override
  ConsumerState<CrewCard> createState() => _CrewCardState();
}

class _CrewCardState extends ConsumerState<CrewCard> {
  bool _reported = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final activity = widget.activity;
    final meId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isHost = meId != null && meId == activity.creatorId;
    final isSaved = ref.watch(
      savedActivitiesProvider.select((set) => set.contains(activity.id)),
    );

    final timeLabel = formatActivityCardTime(
      activity.startDate,
      activity.endDate,
    );
    final title = truncateActivityTitle(activity.title, max: 30, suffix: '..');
    final isPastStatus = activity.isEnded || activity.isCancelled;
    final count = activity.memberCount < 1 ? 1 : activity.memberCount;
    final countLabel = isPastStatus ? '$count participated' : '$count going';

    // Order host first in avatar stack, capped at 5.
    final stackUsers = <ActivityUserSummary>[];
    final seenIds = <String>{};
    if (activity.creator != null && activity.creator!.id.isNotEmpty) {
      stackUsers.add(activity.creator!);
      seenIds.add(activity.creator!.id);
    }
    for (final m in activity.members) {
      if (stackUsers.length >= 5) break;
      if (m.user.id.isNotEmpty && seenIds.add(m.user.id)) {
        stackUsers.add(m.user);
      }
    }

    return Pressable(
      onTap: widget.onTap,
      pressedScale: 0.98,
      semanticLabel: activity.title,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.border),
          boxShadow: const [
            BoxShadow(
              color: Color.fromRGBO(15, 23, 42, 0.03),
              blurRadius: 8,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 90x90 cover + overlapping CalendarBadge at bottom-right.
            SizedBox(
              width: 90,
              height: 98,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  ActivityCoverImage(
                    seed: activity.title.isNotEmpty ? activity.title : activity.id,
                    size: 90,
                    borderRadius: 18,
                    coverImage: activity.coverImage,
                    coverColor: activity.coverColor,
                  ),
                  if (activity.startDate != null)
                    Positioned(
                      right: -2,
                      bottom: 0,
                      child: Transform.scale(
                        scale: 0.92,
                        alignment: Alignment.bottomRight,
                        child: CalendarBadge(
                          date: activity.startDate!.toIso8601String(),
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
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                timeLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 11.2,
                                  weight: FontWeight.w500,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            PopoverMenuAnchor(
                              semanticLabel: 'Activity options',
                              menuChildren: [
                                if (!isHost)
                                  PopoverMenuItem(
                                    label: _reported
                                        ? 'Already reported'
                                        : 'Report activity',
                                    icon: MeetifyyIcons.flag,
                                    danger: !_reported,
                                    enabled: !_reported,
                                    onSelected: () => unawaited(
                                      showReportSheet(
                                        context: context,
                                        targetType: ReportTargetType.activity,
                                        targetId: activity.id,
                                        targetTitle: activity.title,
                                      ).then((submitted) {
                                        if (submitted && mounted) {
                                          setState(() => _reported = true);
                                        }
                                      }),
                                    ),
                                  ),
                                PopoverMenuItem(
                                  label: 'Share',
                                  icon: MeetifyyIcons.share2,
                                  onSelected: () => unawaited(
                                    showShareActivitySheet(
                                      context: context,
                                      activityId: activity.id,
                                      title: activity.title,
                                      coverImage: activity.coverImage,
                                      coverColor: activity.coverColor,
                                      startDateIso:
                                          activity.startDate?.toIso8601String(),
                                      timeLabel: timeLabel,
                                      location: activity.location,
                                    ),
                                  ),
                                ),
                              ],
                              builder: (context, menu) => Pressable(
                                onTap: menu.open,
                                semanticLabel: 'Activity options',
                                child: SizedBox(
                                  width: 28,
                                  height: 24,
                                  child: Center(
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.moreHorizontal,
                                      size: 19,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 18,
                            weight: FontWeight.w800,
                            height: 1.18,
                            letterSpacingEm: -0.02,
                            color: colors.textMain,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        if (stackUsers.isNotEmpty) ...[
                          _AvatarStack(users: stackUsers),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            countLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 11.8,
                              weight: FontWeight.w500,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                        Pressable(
                          onTap: () => unawaited(
                            ref
                                .read(savedActivitiesProvider.notifier)
                                .toggle(activity.id),
                          ),
                          semanticLabel: isSaved ? 'Remove bookmark' : 'Bookmark activity',
                          child: SizedBox(
                            width: 34,
                            height: 34,
                            child: Center(
                              child: MeetifyyIcon(
                                MeetifyyIcons.bookmark,
                                size: 17,
                                color: isSaved
                                    ? (colors.isDark
                                        ? const Color(0xFF3B82F6)
                                        : colors.primary)
                                    : colors.textMuted,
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
    );
  }
}

class _AvatarStack extends StatelessWidget {
  const _AvatarStack({required this.users});

  final List<ActivityUserSummary> users;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    const size = 22.0;
    const step = 15.4; // 22 - 6.6 overlap
    final count = users.length.clamp(0, 5);
    final width = size + (count - 1) * step;
    return SizedBox(
      width: width,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < count; i++)
            Positioned(
              left: i * step,
              top: 0,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.bgWhite, width: 2),
                ),
                child: ClipOval(
                  child: UserAvatar(
                    avatar: users[i].avatar,
                    name: users[i].shownName,
                    size: size - 4,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Shimmer placeholder matching `CrewCardSkeleton.jsx`.
class CrewCardSkeleton extends StatelessWidget {
  const CrewCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.border),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Skeleton(width: 90, height: 90, radius: 18),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Skeleton(width: 150, height: 18, radius: 6),
                SizedBox(height: 10),
                Skeleton(width: 96, height: 12, radius: 6),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
