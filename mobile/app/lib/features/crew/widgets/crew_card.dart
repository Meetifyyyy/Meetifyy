import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../campus/campus.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// An activity on Crew (redesign, 2026-11-27): the cover with its day, the
/// time in the page accent, the title, who is going, and a save button.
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

    final accent = BlockAccent.ink(context);
    final local = activity.startDate?.toLocal();

    return Pressable(
      onTap: widget.onTap,
      pressedScale: 0.98,
      semanticLabel: activity.title,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: CampusPalette.card(colors),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colors.isDark ? const Color(0x1FFFFFFF) : const Color(0x14000000), width: 0.8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Cover with the day on it.
            SizedBox.square(
              dimension: 92,
              child: Stack(
                children: [
                  ActivityCoverImage(
                    seed: activity.title.isNotEmpty ? activity.title : activity.id,
                    size: 92,
                    borderRadius: 18,
                    coverImage: activity.coverImage,
                    coverColor: activity.coverColor,
                  ),
                  if (local != null)
                    Positioned(left: 6, top: 6, child: _DayChip(date: local)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 92),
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
                                isPastStatus ? (activity.isCancelled ? 'Cancelled' : 'Ended') : timeLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeetifyyFonts.interStyle(
                                  size: 12,
                                  weight: FontWeight.w700,
                                  color: isPastStatus ? colors.textMuted : accent,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            _optionsMenu(context, activity, isHost, timeLabel),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: campusHeading(17, colors.textMain, height: 1.18),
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
                            style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w600, color: colors.textMuted),
                          ),
                        ),
                        CampusCircleButton(
                          icon: MeetifyyIcons.bookmark,
                          semanticLabel: isSaved ? 'Remove bookmark' : 'Bookmark activity',
                          size: 34,
                          fill: isSaved ? BlockAccent.strongOf(context) : null,
                          iconColor: isSaved ? const Color(0xFFFFFFFF) : null,
                          onTap: () => unawaited(ref.read(savedActivitiesProvider.notifier).toggle(activity.id)),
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

  Widget _optionsMenu(BuildContext context, CrewActivity activity, bool isHost, String timeLabel) {
    final colors = context.colors;
    return PopoverMenuAnchor(
      semanticLabel: 'Activity options',
      menuChildren: [
        if (!isHost)
          PopoverMenuItem(
            label: _reported ? 'Already reported' : 'Report activity',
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
                if (submitted && mounted) setState(() => _reported = true);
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
              startDateIso: activity.startDate?.toIso8601String(),
              timeLabel: timeLabel,
              location: activity.location,
            ),
          ),
        ),
      ],
      builder: (context, menu) => Pressable(
        onTap: menu.toggle,
        semanticLabel: 'Activity options',
        child: SizedBox(
          width: 30,
          height: 24,
          child: Center(child: MeetifyyIcon(menuLinesIcon, size: 19, color: colors.textMuted)),
        ),
      ),
    );
  }
}

const List<String> _mon = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];

/// A small white date block on the cover: day large, month under it.
class _DayChip extends StatelessWidget {
  const _DayChip({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 36,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(color: const Color(0xF2FFFFFF), borderRadius: BorderRadius.circular(11)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${date.day}', style: campusHeading(15, CampusPalette.ink, height: 1)),
          Text(
            _mon[date.month - 1],
            style: MeetifyyFonts.interStyle(size: 8.5, weight: FontWeight.w800, letterSpacingEm: 0.06, color: CampusPalette.ink),
          ),
        ],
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
                  border: Border.all(color: CampusPalette.card(colors), width: 2),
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
  Widget build(BuildContext context) => const Skeleton(height: 112, radius: 24);
}
