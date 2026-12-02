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
/// The flat Crew card surface: card fill and a thin border, no shadow.
BoxDecoration crewCardDecoration(MeetifyyColors colors) => BoxDecoration(
      color: colors.bgWhite,
      borderRadius: BorderRadius.circular(Radii.postCard),
      border: Border.all(
        color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.10) : const Color.fromRGBO(41, 37, 36, 0.12),
      ),
    );

/// The bookmark, filled: the same outline path filled with its colour.
const IconPathData _bookmarkFilled = IconPathData(
  name: 'bookmarkFilled',
  viewBox: Rect.fromLTWH(0, 0, 24, 24),
  defaultStrokeWidth: 1.5,
  elements: [
    IconElement(
      d: 'M4 17.9808V9.70753C4 6.07416 4 4.25748 5.17157 3.12874C6.34315 2 8.22876 2 12 2C15.7712 2 17.6569 2 18.8284 3.12874C20 4.25748 20 6.07416 20 9.70753V17.9808C20 20.2867 20 21.4396 19.2272 21.8523C17.7305 22.6514 14.9232 19.9852 13.59 19.1824C12.8168 18.7168 12.4302 18.484 12 18.484C11.5698 18.484 11.1832 18.7168 10.41 19.1824C9.0768 19.9852 6.26947 22.6514 4.77285 21.8523C4 21.4396 4 20.2867 4 17.9808Z',
      fill: IconPaint.current,
      stroke: IconPaint.current,
      strokeWidth: 1.5,
      inheritsStrokeWidth: true,
      cap: StrokeCap.round,
      join: StrokeJoin.round,
    ),
  ],
);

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
      pressedScale: 0.985,
      semanticLabel: activity.title,
      // Flat card: thin border, no drop shadow (same surface as Campus rows).
      child: Container(
        decoration: crewCardDecoration(colors),
        child: Padding(
          padding: const EdgeInsets.all(11),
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
                            style: campusHeading(16.5, colors.textMain, height: 1.18),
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
                          // No background: an outline bookmark that fills in
                          // the accent once saved.
                          Pressable(
                            onTap: () => unawaited(ref.read(savedActivitiesProvider.notifier).toggle(activity.id)),
                            pressedScale: 0.88,
                            semanticLabel: isSaved ? 'Remove bookmark' : 'Bookmark activity',
                            child: SizedBox.square(
                              dimension: 34,
                              child: Center(
                                child: MeetifyyIcon(
                                  isSaved ? _bookmarkFilled : MeetifyyIcons.bookmark,
                                  size: 20,
                                  color: isSaved ? accent : colors.textMuted,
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
    final isDark = context.colors.isDark;
    final bg = isDark ? const Color(0xD9151821) : const Color(0xF2FFFFFF);
    final fg = isDark ? const Color(0xFFFFFFFF) : CampusPalette.ink;
    return Container(
      width: 36,
      padding: const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
        border: isDark ? Border.all(color: const Color.fromRGBO(255, 255, 255, 0.14), width: 0.75) : null,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${date.day}', style: campusHeading(15, fg, height: 1)),
          Text(
            _mon[date.month - 1],
            style: MeetifyyFonts.interStyle(size: 8.5, weight: FontWeight.w800, letterSpacingEm: 0.06, color: fg),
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
  Widget build(BuildContext context) => const CampusSkeletonCard(
        child: SizedBox(
          height: 92,
          child: Row(
            children: [
              Skeleton(width: 92, height: 92, radius: 18),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(height: 2),
                    Skeleton(width: 84, height: 11, radius: 5),
                    SizedBox(height: 8),
                    Skeleton(width: 150, height: 16, radius: 6),
                    Spacer(),
                    Row(
                      children: [
                        Skeleton.circle(size: 22),
                        SizedBox(width: 6),
                        Skeleton(width: 70, height: 11, radius: 5),
                        Spacer(),
                        Skeleton(width: 18, height: 20, radius: 5),
                        SizedBox(width: 8),
                      ],
                    ),
                    SizedBox(height: 4),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}
