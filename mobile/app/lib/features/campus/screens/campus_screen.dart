import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../campus_events/campus_events.dart';
import '../../communities/communities.dart';
import '../application/affiliation_controller.dart';
import '../application/campus_hub_controller.dart';
import '../domain/campus_shuffle.dart';
import '../widgets/campus_banner.dart';
import '../widgets/campus_skeleton.dart';
import '../widgets/join_flow.dart';

const int _minSuggestedUsers = 4;
const int _maxSuggestedUsers = 12;

/// Main Campus tab (`/campus`, `CampusPage.jsx`).
///
/// Renders:
/// - `CampusJoinFlow` when unaffiliated or when opened with `?verify=change`
/// - Verified Campus Hub with `#8F0C13` sticky banner, navigation pills,
///   `you may know`, `discover communities`, `campus events`, and `campus activities`
class CampusScreen extends ConsumerStatefulWidget {
  const CampusScreen({super.key, this.verifyMode});

  final String? verifyMode;

  @override
  ConsumerState<CampusScreen> createState() => _CampusScreenState();
}

class _CampusScreenState extends ConsumerState<CampusScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(campusAffiliationProvider.notifier).ensureLoaded());
    });
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final aff = ref.watch(campusAffiliationProvider);
    final online = ref.watch(onlineProvider);

    final isVerified = aff.isActiveFor(user);
    final isChangingCollege = isVerified && widget.verifyMode == 'change';

    if (isChangingCollege) {
      return CampusJoinFlow(
        onVerified: (_) => context.go(Routes.campus),
        onCancel: () => context.go(Routes.campus),
      );
    }

    if (!isVerified) {
      if (aff.loading && !aff.hasFetched) {
        if (!online) {
          return const OfflineScreen(
            message: 'Campus will load when you are back online.',
          );
        }
        return const CampusHubSkeleton();
      }
      if (!online && !aff.hasFetched) {
        return const OfflineScreen(
          message: 'Campus will load when you are back online.',
        );
      }
      return CampusJoinFlow(pending: aff.pending);
    }

    final collegeKey = aff.status?.affiliation?.collegeId ?? user?.collegeId ?? '';
    return _VerifiedCampusHub(
      key: ValueKey('campus-hub-$collegeKey'),
    );
  }
}

class _VerifiedCampusHub extends ConsumerStatefulWidget {
  const _VerifiedCampusHub({super.key});

  @override
  ConsumerState<_VerifiedCampusHub> createState() => _VerifiedCampusHubState();
}

class _VerifiedCampusHubState extends ConsumerState<_VerifiedCampusHub> {
  final GlobalKey _createBtnKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(campusHubProvider.notifier).ensureLoaded());
      }
    });
  }

  Future<void> _openCreateMenu(bool isCampusRep) async {
    final box = _createBtnKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final anchor = box.localToGlobal(Offset.zero) & box.size;

    await showPopoverMenu(
      context: context,
      anchor: anchor,
      align: PopoverMenuAlign.end,
      size: PopoverMenuSize.md,
      semanticLabel: 'Create',
      children: [
        if (isCampusRep)
          PopoverMenuItem(
            icon: MeetifyyIcons.calendar,
            label: 'Create event',
            onSelected: () => unawaited(showCampusEventFormSheet(context)),
          ),
        PopoverMenuItem(
          icon: MeetifyyIcons.users,
          label: 'Create community',
          onSelected: () => unawaited(_openCreateCommunity()),
        ),
      ],
    );
  }

  Future<void> _openCreateCommunity() async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    await showCreateCommunitySheet(context, isCampusCommunity: true);
    if (mounted) {
      unawaited(ref.read(campusHubProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final aff = ref.watch(campusAffiliationProvider);
    final hub = ref.watch(campusHubProvider);
    final online = ref.watch(onlineProvider);
    final upcomingEvents = ref.watch(
      campusEventsProvider(CampusEventScope.upcoming),
    );
    final collegeName = aff.collegeNameFor(user) ?? 'Campus';
    final isCampusRep = user?.isCampusRep ?? false;
    final bottomPad = MediaQuery.paddingOf(context).bottom + 24;

    final suggestedUsers = partialCampusShuffle(
      hub.users,
      _maxSuggestedUsers,
      makeCampusRng(campusSessionShuffleSeed),
    ).take(_maxSuggestedUsers).toList(growable: false);

    final discoverCommunities = partialCampusShuffle(
      hub.communities,
      1,
      makeCampusRng(campusSessionShuffleSeed),
    ).take(1).toList(growable: false);

    final hasUpcoming = upcomingEvents.events.isNotEmpty;
    final hasAnyContent = suggestedUsers.isNotEmpty ||
        hub.communities.isNotEmpty ||
        hasUpcoming ||
        hub.activities.isNotEmpty;

    if (!online && !hasAnyContent && !hub.loadingUsers && !hub.loadingCommunities) {
      return const OfflineScreen(
        message: 'Campus will load when you are back online.',
      );
    }

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
      child: Column(
        children: [
          CampusBannerHeader(
            collegeName: collegeName,
            isCampusRep: isCampusRep,
            createButtonKey: _createBtnKey,
            onCreatePressed: () => unawaited(_openCreateMenu(isCampusRep)),
            onOpenConfessions: () => unawaited(
              context.push<void>(Routes.confessions),
            ),
            onOpenEvents: () => unawaited(
              context.push<void>(Routes.campusEvents),
            ),
            onOpenDirectory: () => unawaited(
              context.push<void>(Routes.campusDirectory),
            ),
            onOpenCommunities: () => unawaited(
              context.push<void>(Routes.campusCommunities),
            ),
          ),
          Expanded(
            child: PullToRefresh(
              onRefresh: () async {
                await Future.wait([
                  ref.read(campusHubProvider.notifier).refresh(),
                  ref
                      .read(
                        campusEventsProvider(CampusEventScope.upcoming)
                            .notifier,
                      )
                      .refresh(),
                ]);
              },
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(8, 8, 8, bottomPad),
                children: [
                  // 1. 🤩 you may know
                  const _SectionHeader(emoji: '🤩', title: 'you may know'),
                  const SizedBox(height: 10),
                  if (suggestedUsers.isEmpty && hub.loadingUsers)
                    SizedBox(
                      height: 118,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _minSuggestedUsers,
                        separatorBuilder: (_, _) => const SizedBox(width: 16),
                        itemBuilder: (_, _) => const Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Skeleton.circle(size: 88),
                            SizedBox(height: 8),
                            Skeleton.text(width: 64, height: 11.2),
                          ],
                        ),
                      ),
                    )
                  else if (suggestedUsers.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'No suggestions available.',
                        style: MeetifyyFonts.interStyle(
                          size: 14.4,
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      // 120 at the default font size, plus what the name line
                      // grows by (D-099).
                      height: 120 +
                          MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 11.2, height: 1.2) -
                          11.2 * 1.2,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: suggestedUsers.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 16),
                        itemBuilder: (context, index) {
                          final person = suggestedUsers[index];
                          return _SuggestedPersonCard(
                            user: person,
                            onTap: () => unawaited(
                              context.push<void>(
                                Routes.userProfile(person.username),
                                extra: const PageOpen(),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  const SizedBox(height: 8),
                  Pressable(
                    onTap: () =>
                        unawaited(context.push<void>(Routes.campusDirectory)),
                    semanticLabel: 'View directory',
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: colors.isDark
                            ? const Color.fromRGBO(255, 255, 255, 0.12)
                            : const Color.fromRGBO(0, 0, 0, 0.04),
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(
                          color: colors.isDark
                              ? const Color.fromRGBO(255, 255, 255, 0.05)
                              : colors.border,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'View directory',
                        style: MeetifyyFonts.interStyle(
                          size: 13.6,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),

                  // 2. 🫧 discover communities
                  _SectionHeader(
                    emoji: '🫧',
                    title: 'discover communities',
                    onSeeAll: hub.communities.isNotEmpty
                        ? () => unawaited(
                              context.push<void>(Routes.campusCommunities),
                            )
                        : null,
                    seeAllLabel: 'See all campus communities',
                  ),
                  const SizedBox(height: 10),
                  if (hub.communities.isEmpty && hub.loadingCommunities)
                    const CommunityRowSkeleton(count: 1)
                  else if (discoverCommunities.isNotEmpty) ...[
                    for (final comm in discoverCommunities)
                      CommunityRow(community: comm, showMembership: false),
                    const SizedBox(height: 10),
                  ],
                  Pressable(
                    onTap: () => unawaited(_openCreateCommunity()),
                    semanticLabel: 'Create a campus community',
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CustomPaint(
                          painter: const _DashedRoundedBorderPainter(
                            color: Color(0xFF0088CC),
                            strokeWidth: 1.8,
                            radius: 12,
                          ),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              color: const Color.fromRGBO(0, 136, 204, 0.06),
                            ),
                            child: const Stack(
                              alignment: Alignment.center,
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.users,
                                  size: 20,
                                  color: Color(0xFF0088CC),
                                ),
                                Positioned(
                                  right: 5,
                                  bottom: 3,
                                  child: Text(
                                    '+',
                                    style: TextStyle(
                                      color: Color(0xFF0088CC),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Flexible(
                          child: Text(
                            'Create a campus community',
                            style: MeetifyyFonts.interStyle(
                              size: 15.2,
                              weight: FontWeight.w500,
                              color: const Color(0xFF0088CC),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 3. 🎟️ campus events
                  _SectionHeader(
                    emoji: '🎟️',
                    title: 'campus events',
                    onSeeAll: hasUpcoming
                        ? () => unawaited(
                              context.push<void>(Routes.campusEvents),
                            )
                        : null,
                    seeAllLabel: 'See all campus events',
                  ),
                  const SizedBox(height: 10),
                  CampusEventSection(
                    scope: CampusEventScope.upcoming,
                    showHeader: false,
                    emptyText: 'No events yet.',
                    canManage: isCampusRep,
                  ),
                  const SizedBox(height: 20),

                  // 4. 🎉 campus activities
                  _SectionHeader(
                    emoji: '🎉',
                    title: 'campus activities',
                    onSeeAll: hub.activities.isNotEmpty
                        ? () => context.go('${Routes.crew}?tab=college')
                        : null,
                    seeAllLabel: 'See all campus activities',
                  ),
                  const SizedBox(height: 10),
                  if (hub.loadingActivities && hub.activities.isEmpty)
                    const Row(
                      children: [
                        Expanded(child: Skeleton(height: 96, radius: 16)),
                        SizedBox(width: 12),
                        Expanded(child: Skeleton(height: 96, radius: 16)),
                      ],
                    )
                  else if (hub.activities.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        online
                            ? 'No activities yet.'
                            : "You're offline. Activities will load when you're back online.",
                        style: MeetifyyFonts.interStyle(
                          size: 14,
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else
                    Column(
                      children: [
                        for (var i = 0; i < hub.activities.length; i++) ...[
                          if (i > 0) const SizedBox(height: 10),
                          _CampusActivityPreviewCard(
                            activity: hub.activities[i],
                            onTap: () => unawaited(
                              context.push<void>(
                                Routes.activity(hub.activities[i].id),
                                extra: const PageOpen(),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.emoji,
    required this.title,
    this.onSeeAll,
    this.seeAllLabel,
  });

  final String emoji;
  final String title;
  final VoidCallback? onSeeAll;
  final String? seeAllLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Row(
      children: [
        Text(emoji, style: MeetifyyFonts.interStyle(size: 19)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: MeetifyyFonts.changaOneStyle(
              size: 21.6,
              letterSpacingEm: -0.01,
              color: colors.textMain,
            ),
          ),
        ),
        if (onSeeAll != null)
          Pressable(
            onTap: onSeeAll,
            semanticLabel: seeAllLabel ?? title,
            child: Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: colors.isDark ? colors.bgWhite : colors.bgWhite,
                shape: BoxShape.circle,
                border: Border.all(color: colors.border),
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                MeetifyyIcons.chevronRight,
                size: 16,
                color: colors.primary,
              ),
            ),
          ),
      ],
    );
  }
}

class _SuggestedPersonCard extends StatelessWidget {
  const _SuggestedPersonCard({required this.user, required this.onTap});

  final CampusUserItem user;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.95,
      semanticLabel: user.shownName,
      child: SizedBox(
        width: 88,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(
              avatar: user.avatar,
              size: 88,
              name: user.shownName,
            ),
            const SizedBox(height: 6),
            Text(
              user.shownName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 11.2,
                weight: FontWeight.w500,
                height: 1.2,
                color: colors.textMain,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CampusActivityPreviewCard extends StatelessWidget {
  const _CampusActivityPreviewCard({
    required this.activity,
    required this.onTap,
  });

  final CampusActivityPreview activity;
  final VoidCallback onTap;

  String _metaLine() {
    final parts = <String>[
      if (activity.type != null && activity.type!.isNotEmpty) activity.type!,
      if (activity.location != null && activity.location!.isNotEmpty)
        activity.location!,
      if (activity.participantsCount > 0)
        activity.maxParticipants != null
            ? '${activity.participantsCount}/${activity.maxParticipants} going'
            : '${activity.participantsCount} going',
    ];
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final meta = _metaLine();
    return Pressable(
      onTap: onTap,
      semanticLabel: activity.title,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.isDark ? colors.bgSoft : colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.borderLight),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    activity.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 15,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.8,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            MeetifyyIcon(
              MeetifyyIcons.chevronRight,
              size: 18,
              color: colors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class _DashedRoundedBorderPainter extends CustomPainter {
  const _DashedRoundedBorderPainter({
    required this.color,
    required this.strokeWidth,
    required this.radius,
  });

  final Color color;
  final double strokeWidth;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final inset = strokeWidth / 2;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(
        inset,
        inset,
        size.width - strokeWidth,
        size.height - strokeWidth,
      ),
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    const dash = 5.0;
    const gap = 3.5;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dash).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRoundedBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.radius != radius;
}
