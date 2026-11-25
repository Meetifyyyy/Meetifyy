import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/covers/activity_covers.dart';
import '../../../shared/share/share_sheet.dart';
import '../../../shared/widgets/activity_cover.dart';
import '../../../shared/widgets/calendar_badge.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/activity_detail_controller.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../sheets/invite_friends_sheet.dart';
import '../widgets/activity_discussion.dart';
import '../widgets/rsvp_buttons.dart';
import '../../../app/router/transitions/meetifyy_page.dart';

/// `/crew/:id` — always-dark ambient liquid-glass Activity Detail screen
/// (`ActivityDetailPage.jsx` + `ActivityDetailPage.module.css`).
class ActivityDetailScreen extends ConsumerStatefulWidget {
  const ActivityDetailScreen({super.key, required this.activityId});

  final String activityId;

  @override
  ConsumerState<ActivityDetailScreen> createState() =>
      _ActivityDetailScreenState();
}

class _ActivityDetailScreenState extends ConsumerState<ActivityDetailScreen> {
  late final String _cleanId = cleanActivityId(widget.activityId);

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.crew);
    }
  }

  Future<void> _handleRsvpOut(CrewActivity activity) async {
    if (activity.notGoingRemovesAccess) {
      final confirmed = await showConfirmSheet(
        context: context,
        title: 'Not going?',
        description:
            "You can see this activity because you were invited. Once you're out, you won't be able to open it again unless the host invites you again.",
        confirmText: "I'm out",
        cancelText: 'Keep it',
        destructive: true,
      );
      if (!confirmed || !mounted) return;
    }
    final res = await ref
        .read(activityDetailProvider(_cleanId).notifier)
        .rsvpOut();
    if (res.lostAccess && mounted) {
      _goBack();
    }
  }

  Future<void> _handleCancelActivity() async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Cancel Activity',
      description:
          'This will cancel the activity and notify all participants.',
      confirmText: 'Yes',
      cancelText: 'No',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    final ok = await ref
        .read(activityDetailProvider(_cleanId).notifier)
        .cancelActivity();
    if (ok && mounted) {
      _goBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(activityDetailProvider(_cleanId));
    final online = ref.watch(onlineProvider);
    final meId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isSaved = ref.watch(
      savedActivitiesProvider.select((s) => s.contains(_cleanId)),
    );

    if (state.isAccessDenied) {
      final (title, subtitle) = switch (state.accessError) {
        ActivityAccessErrorKind.collegeRestricted => (
            'This activity is from another college',
            state.accessMessage ??
                "You can't access this activity because it's from another college. Ask the host for an invite if you'd like to join.",
          ),
        ActivityAccessErrorKind.private => (
            'This activity is private',
            state.accessMessage ??
                'This activity is private and you do not have access. Only people the host invites can view or join it.',
          ),
        ActivityAccessErrorKind.notFound => (
            'Activity not found',
            'This activity may have been removed or is no longer available.',
          ),
        _ => (
            "You don't have access to this activity",
            state.accessMessage ??
                'You do not have permission to view this activity.',
          ),
      };
      return NotFoundState(
        title: title,
        message: subtitle,
        actionLabel: 'Back to Crew',
        onAction: _goBack,
      );
    }

    if (!online && state.activity == null && !state.loading) {
      return OfflineScreen(
        message: 'Connect to the internet to see this activity.',
        onBack: _goBack,
      );
    }

    if (state.error != null && state.activity == null && !state.loading) {
      return ErrorState(
        onRetry: () => unawaited(
          ref.read(activityDetailProvider(_cleanId).notifier).refresh(),
        ),
      );
    }

    final activity = state.activity;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final kbInset = KeyboardInset.of(context);

    final ambientColor = resolveActivityAmbientColor(
      coverImage: activity?.coverImage,
      coverColor: activity?.coverColor,
    );

    final isHost = activity != null && meId != null && meId == activity.creatorId;
    final canManageLive = activity != null &&
        isHost &&
        !state.hasStarted &&
        !activity.isCancelled &&
        !state.hasEnded;
    final timeStr = formatActivityDetailTime(
      activity?.startDate,
      activity?.endDate,
    );

    return SystemBarsRegion(
      dark: true,
      child: MeetifyyTheme(
        data: MeetifyyThemeData.dark,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Ambient dark liquid-glass canvas.
            _AmbientDarkCanvas(
              coverImage: activity?.coverImage,
              coverColor: activity?.coverColor,
              seed: activity?.title.isNotEmpty == true
                  ? activity!.title
                  : _cleanId,
              ambientColor: ambientColor,
            ),

            // Main scrollable body.
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top action bar.
                Padding(
                  padding: EdgeInsets.fromLTRB(16, topInset + 10, 16, 10),
                  child: Row(
                    children: [
                      _GlassTopIconButton(
                        icon: MeetifyyIcons.chevronLeft,
                        semanticLabel: 'Back to Crew',
                        onTap: _goBack,
                      ),
                      const Spacer(),
                      if (activity != null) ...[
                        _GlassTopIconButton(
                          icon: MeetifyyIcons.share2,
                          semanticLabel: 'Share activity',
                          onTap: () => unawaited(
                            showShareActivitySheet(
                              context: context,
                              activityId: activity.id,
                              title: activity.title,
                              coverImage: activity.coverImage,
                              coverColor: activity.coverColor,
                              startDateIso:
                                  activity.startDate?.toIso8601String(),
                              timeLabel: timeStr,
                              location: activity.location,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        _GlassTopIconButton(
                          icon: MeetifyyIcons.bookmark,
                          semanticLabel:
                              isSaved ? 'Remove bookmark' : 'Bookmark activity',
                          iconColor: isSaved
                              ? const Color(0xFF60A5FA)
                              : const Color(0xFFFFFFFF),
                          onTap: () => unawaited(
                            ref
                                .read(savedActivitiesProvider.notifier)
                                .toggle(activity.id),
                          ),
                        ),
                        if (canManageLive) ...[
                          const SizedBox(width: 10),
                          _GlassTopIconButton(
                            icon: MeetifyyIcons.userPlus,
                            semanticLabel: 'Invite friends',
                            onTap: () => unawaited(
                              showInviteFriendsSheet(
                                context: context,
                                activityId: activity.id,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          _GlassTopIconButton(
                            icon: MeetifyyIcons.circleXIcon,
                            semanticLabel: 'Cancel activity',
                            iconColor: const Color(0xFFFCA5A5),
                            onTap: _handleCancelActivity,
                          ),
                        ],
                      ],
                    ],
                  ),
                ),

                Expanded(
                  child: activity == null
                      ? const _ActivityDetailSkeleton()
                      : SingleChildScrollView(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            8,
                            20,
                            math.max(150.0, kbInset + bottomInset + 116),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                truncateActivityTitle(
                                  activity.title,
                                  max: 30,
                                  suffix: '...',
                                ),
                                textAlign: TextAlign.center,
                                style: MeetifyyFonts.changaOneStyle(
                                  size: 32,
                                  height: 1.12,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Center(
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 280,
                                    maxHeight: 280,
                                  ),
                                  child: ActivityCoverImage(
                                    seed: activity.title.isNotEmpty
                                        ? activity.title
                                        : activity.id,
                                    size: 280,
                                    borderRadius: 24,
                                    coverImage: activity.coverImage,
                                    coverColor: activity.coverColor,
                                    border: Border.all(
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.14,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 22),

                              // Date & Location glass card.
                              _GlassSectionCard(
                                child: Column(
                                  children: [
                                    Row(
                                      children: [
                                        CalendarBadge(
                                          date: activity.startDate
                                              ?.toIso8601String(),
                                          size: CalendarBadgeSize.glass,
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          child: Text(
                                            timeStr,
                                            style: MeetifyyFonts.interStyle(
                                              size: 14.5,
                                              weight: FontWeight.w500,
                                              color: const Color(0xFFFFFFFF),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (activity.location != null &&
                                        activity.location!
                                            .trim()
                                            .isNotEmpty) ...[
                                      const SizedBox(height: 14),
                                      Row(
                                        children: [
                                          Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: const Color.fromRGBO(
                                                255,
                                                255,
                                                255,
                                                0.10,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(6),
                                            ),
                                            alignment: Alignment.center,
                                            child: const MeetifyyIcon(
                                              MeetifyyIcons.mapPin,
                                              size: 16,
                                              color: Color(0xFFFFFFFF),
                                            ),
                                          ),
                                          const SizedBox(width: 14),
                                          Expanded(
                                            child: Text(
                                              '${activity.location}${activity.isOnline ? ' (Online)' : ''}',
                                              style: MeetifyyFonts.interStyle(
                                                size: 14.5,
                                                weight: FontWeight.w500,
                                                color: const Color(0xFFFFFFFF),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),

                              // Host card.
                              if (activity.creator != null) ...[
                                Pressable(
                                  onTap: activity.creator!.profileAvailable &&
                                          activity.creator!.username.isNotEmpty
                                      ? () => unawaited(
                                            context.openPage(
                                              Routes.userProfile(
                                                activity.creator!.username,
                                              ),
                                              effect: PageEffect.none,
                                            ),
                                          )
                                      : null,
                                  semanticLabel:
                                      'Hosted by ${activity.creator!.shownName}',
                                  child: _GlassSectionCard(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 14,
                                    ),
                                    child: Row(
                                      children: [
                                        UserAvatar(
                                          avatar: activity.creator!.avatar,
                                          name: activity.creator!.shownName,
                                          size: 44,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Hosted by',
                                                style: MeetifyyFonts.interStyle(
                                                  size: 12,
                                                  color: const Color.fromRGBO(
                                                    255,
                                                    255,
                                                    255,
                                                    0.72,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Row(
                                                children: [
                                                  Flexible(
                                                    child: Text(
                                                      activity
                                                          .creator!.shownName,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: MeetifyyFonts
                                                          .interStyle(
                                                        size: 15,
                                                        weight: FontWeight.w700,
                                                        color: const Color(
                                                          0xFFFFFFFF,
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                  if (activity
                                                      .creator!.isCampusRep) ...[
                                                    const SizedBox(width: 5),
                                                    const CollegeRepresentativeBadge(),
                                                  ],
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],

                              // Description card.
                              if (activity.description != null &&
                                  activity.description!.trim().isNotEmpty) ...[
                                _GlassSectionCard(
                                  child: Text(
                                    activity.description!.trim(),
                                    style: MeetifyyFonts.interStyle(
                                      size: 15,
                                      height: 1.55,
                                      color: const Color.fromRGBO(
                                        255,
                                        255,
                                        255,
                                        0.90,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ],

                              // Attendees card (Going + Not Going).
                              _AttendeesGlassCard(
                                activity: activity,
                                state: state,
                                onLoadMoreGoing: () => unawaited(
                                  ref
                                      .read(
                                        activityDetailProvider(_cleanId)
                                            .notifier,
                                      )
                                      .loadMoreGoing(),
                                ),
                                onLoadMoreNotGoing: () => unawaited(
                                  ref
                                      .read(
                                        activityDetailProvider(_cleanId)
                                            .notifier,
                                      )
                                      .loadMoreNotGoing(),
                                ),
                                onUserTap: (username) => unawaited(
                                  context.openPage(Routes.userProfile(username), effect: PageEffect.none),
                                ),
                              ),
                              const SizedBox(height: 16),

                              // Inline discussion.
                              ActivityDiscussionCard(
                                activityId: activity.id,
                                canPost: (isHost || activity.isJoined) &&
                                    !activity.isCancelled &&
                                    !state.hasEnded,
                                closedReason: activity.isCancelled
                                    ? 'This activity was cancelled.'
                                    : (state.hasEnded
                                        ? 'This activity has ended.'
                                        : 'Join this activity to take part in the discussion.'),
                                onUserTap: (username) => unawaited(
                                  context.openPage(Routes.userProfile(username), effect: PageEffect.none),
                                ),
                              ),
                            ],
                          ),
                        ),
                ),
              ],
            ),

            // Bottom nav gradient scrim.
            if (bottomInset > 0)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: bottomInset * 1.6,
                child: const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Color.fromRGBO(11, 13, 20, 0.72),
                          Color.fromRGBO(11, 13, 20, 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

            // Sticky bottom action bar (hidden behind keyboard).
            if (activity != null && kbInset <= 1)
              Positioned(
                left: 16,
                right: 16,
                bottom: bottomInset + 18,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: _buildStickyActionBar(
                      activity: activity,
                      state: state,
                      isHost: isHost,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildStickyActionBar({
    required CrewActivity activity,
    required ActivityDetailState state,
    required bool isHost,
  }) {
    if (activity.isCancelled) {
      return const _StatusPill(
        label: 'Cancelled',
        bg: Color.fromRGBO(239, 68, 68, 0.16),
        border: Color.fromRGBO(239, 68, 68, 0.42),
        textColor: Color(0xFFEF4444),
      );
    }
    if (state.hasEnded) {
      return _StatusPill(
        label: 'Ended',
        gradient: cssLinearGradient(
          135,
          const [Color(0xFF991B1B), Color(0xFFDC2626)],
        ),
      );
    }
    if (state.hasStarted) {
      return _StatusPill(
        label: 'Already started!',
        gradient: cssLinearGradient(
          135,
          const [Color(0xFF4F46E5), Color(0xFF3B82F6)],
        ),
      );
    }
    if (isHost) {
      return Pressable(
        onTap: () => unawaited(
          showInviteFriendsSheet(
            context: context,
            activityId: activity.id,
          ),
        ),
        semanticLabel: 'Invite Friends',
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            gradient: cssLinearGradient(
              135,
              const [Color(0xFF6366F1), Color(0xFF4F46E5)],
            ),
            borderRadius: BorderRadius.circular(100),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const MeetifyyIcon(
                MeetifyyIcons.userPlus,
                size: 18,
                color: Color(0xFFFFFFFF),
              ),
              const SizedBox(width: 8),
              Text(
                'Invite Friends',
                style: MeetifyyFonts.interStyle(
                  size: 15,
                  weight: FontWeight.w700,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (!activity.isJoined && !activity.isNotGoing && !activity.canJoin) {
      final isCollege =
          activity.joinRestrictionCode == JoinRestrictionCode.collegeRestricted;
      return _StatusPill(
        label: isCollege ? 'Restricted to College' : 'Invitation Only',
        bg: isCollege
            ? const Color.fromRGBO(239, 68, 68, 0.16)
            : const Color.fromRGBO(148, 163, 184, 0.18),
        border: isCollege
            ? const Color.fromRGBO(239, 68, 68, 0.4)
            : const Color.fromRGBO(148, 163, 184, 0.35),
        textColor: const Color(0xFFFFFFFF),
      );
    }

    return RsvpButtons(
      isIn: state.fromServer ? activity.isJoined : false,
      isOut: state.fromServer ? activity.isNotGoing : false,
      busy: state.rsvpBusy || !state.fromServer,
      isFullOrBlocked: activity.isFull || !activity.canJoin,
      onIn: () => unawaited(
        ref.read(activityDetailProvider(_cleanId).notifier).rsvpIn(),
      ),
      onOut: () => unawaited(_handleRsvpOut(activity)),
    );
  }
}

class _AmbientDarkCanvas extends ConsumerWidget {
  const _AmbientDarkCanvas({
    required this.coverImage,
    required this.coverColor,
    required this.seed,
    required this.ambientColor,
  });

  final String? coverImage;
  final String? coverColor;
  final String seed;
  final Color ambientColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loader = ref.watch(mediaLoaderProvider);
    final imgRef = (coverImage?.trim().isNotEmpty == true)
        ? coverImage!.trim()
        : (coverColor?.trim().isNotEmpty == true
            ? null
            : defaultActivityCoverUrl(seed));
    final solid = parseCssColor(coverColor);
    final sources =
        imgRef != null ? loader.signedSources(imgRef) : const <MediaSource>[];

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: solid ?? const Color(0xFF0B0D14)),
          if (sources.isNotEmpty)
            Opacity(
              opacity: 0.72,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Transform.scale(
                  scale: 1.12,
                  child: Image(
                    image: ResizeImage(
                      MediaImage(
                        ref: imgRef!,
                        variant: 'activity-ambient',
                        sources: sources,
                        loader: loader,
                      ),
                      width: 240,
                      height: 240,
                      policy: ResizeImagePolicy.fit,
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          // Dual radial ambient glow + dark scrim.
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-0.7, -0.5),
                radius: 0.9,
                colors: [
                  ambientColor.withValues(alpha: 0.30),
                  const Color(0x00000000),
                ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.7, 0.5),
                radius: 0.9,
                colors: [
                  ambientColor.withValues(alpha: 0.22),
                  const Color(0x00000000),
                ],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.fromRGBO(11, 13, 20, 0.45),
                  Color.fromRGBO(10, 11, 15, 0.78),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassTopIconButton extends StatelessWidget {
  const _GlassTopIconButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.iconColor = const Color(0xFFFFFFFF),
  });

  final IconPathData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      pressedScale: 0.92,
      semanticLabel: semanticLabel,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color.fromRGBO(255, 255, 255, 0.12),
          shape: BoxShape.circle,
          border: Border.all(
            color: const Color.fromRGBO(255, 255, 255, 0.16),
          ),
        ),
        alignment: Alignment.center,
        child: MeetifyyIcon(icon, size: 19, color: iconColor),
      ),
    );
  }
}

class _GlassSectionCard extends StatelessWidget {
  const _GlassSectionCard({
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: const Color.fromRGBO(255, 255, 255, 0.05),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color.fromRGBO(255, 255, 255, 0.09),
        ),
      ),
      child: child,
    );
  }
}

class _AttendeesGlassCard extends StatelessWidget {
  const _AttendeesGlassCard({
    required this.activity,
    required this.state,
    required this.onLoadMoreGoing,
    required this.onLoadMoreNotGoing,
    required this.onUserTap,
  });

  final CrewActivity activity;
  final ActivityDetailState state;
  final VoidCallback onLoadMoreGoing;
  final VoidCallback onLoadMoreNotGoing;
  final ValueChanged<String> onUserTap;

  @override
  Widget build(BuildContext context) {
    final going = state.allGoing;
    final notGoing = state.allNotGoing;

    // Host leads Going list.
    final orderedGoing = <ActivityMember>[
      for (final m in going)
        if (m.userId == activity.creatorId) m,
      for (final m in going)
        if (m.userId != activity.creatorId) m,
    ];

    return _GlassSectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Attendees',
            style: MeetifyyFonts.interStyle(
              size: 17,
              weight: FontWeight.w600,
              color: const Color(0xFFFFFFFF),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'GOING (${activity.memberCount})',
            style: MeetifyyFonts.interStyle(
              size: 11.5,
              weight: FontWeight.w700,
              letterSpacingEm: 0.06,
              color: const Color.fromRGBO(255, 255, 255, 0.58),
            ),
          ),
          const SizedBox(height: 10),
          if (orderedGoing.isEmpty)
            Text(
              'No one yet',
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                color: const Color.fromRGBO(255, 255, 255, 0.5),
              ),
            )
          else
            for (final m in orderedGoing)
              _AttendeeRow(
                member: m,
                isHost: m.userId == activity.creatorId,
                onTap: m.user.profileAvailable && m.user.username.isNotEmpty
                    ? () => onUserTap(m.user.username)
                    : null,
              ),
          if (state.goingHasMore)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Pressable(
                onTap: state.loadingMoreGoing ? null : onLoadMoreGoing,
                semanticLabel: 'Show all attendees',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    state.loadingMoreGoing
                        ? 'Loading…'
                        : (state.expandedGoing
                            ? 'Load more'
                            : 'Show all ${activity.memberCount} attendees'),
                    style: MeetifyyFonts.interStyle(
                      size: 13.2,
                      weight: FontWeight.w600,
                      color: const Color(0xFF93C5FD),
                    ),
                  ),
                ),
              ),
            ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: Color.fromRGBO(255, 255, 255, 0.08)),
                ),
              ),
              child: SizedBox(height: 1),
            ),
          ),
          Text(
            'NOT GOING (${activity.notGoingCount})',
            style: MeetifyyFonts.interStyle(
              size: 11.5,
              weight: FontWeight.w700,
              letterSpacingEm: 0.06,
              color: const Color.fromRGBO(255, 255, 255, 0.58),
            ),
          ),
          const SizedBox(height: 10),
          if (notGoing.isEmpty)
            Text(
              'No one yet',
              style: MeetifyyFonts.interStyle(
                size: 13.5,
                color: const Color.fromRGBO(255, 255, 255, 0.5),
              ),
            )
          else
            for (final m in notGoing)
              _AttendeeRow(
                member: m,
                isHost: false,
                onTap: m.user.profileAvailable && m.user.username.isNotEmpty
                    ? () => onUserTap(m.user.username)
                    : null,
              ),
          if (state.notGoingHasMore)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Pressable(
                onTap: state.loadingMoreNotGoing ? null : onLoadMoreNotGoing,
                semanticLabel: 'Load more not going',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    state.loadingMoreNotGoing ? 'Loading…' : 'Load more',
                    style: MeetifyyFonts.interStyle(
                      size: 13.2,
                      weight: FontWeight.w600,
                      color: const Color(0xFF93C5FD),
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

class _AttendeeRow extends StatelessWidget {
  const _AttendeeRow({
    required this.member,
    required this.isHost,
    required this.onTap,
  });

  final ActivityMember member;
  final bool isHost;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final u = member.user;
    final handle = u.username.isNotEmpty
        ? '@${u.username}${isHost ? ' (Host)' : ''}'
        : (isHost ? '(Host)' : '');

    return Pressable(
      onTap: onTap,
      semanticLabel: u.shownName,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            UserAvatar(avatar: u.avatar, name: u.shownName, size: 42),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          u.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            weight: FontWeight.w600,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                      if (u.isCampusRep) ...[
                        const SizedBox(width: 5),
                        const CollegeRepresentativeBadge(),
                      ],
                    ],
                  ),
                  if (handle.isNotEmpty)
                    Text(
                      handle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.2,
                        color: const Color.fromRGBO(255, 255, 255, 0.58),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    this.bg,
    this.border,
    this.gradient,
    this.textColor = const Color(0xFFFFFFFF),
  });

  final String label;
  final Color? bg;
  final Color? border;
  final Gradient? gradient;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 54,
      decoration: BoxDecoration(
        color: gradient == null ? bg : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(100),
        border: border != null ? Border.all(color: border!) : null,
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 15,
          weight: FontWeight.w700,
          color: textColor,
        ),
      ),
    );
  }
}

class _ActivityDetailSkeleton extends StatelessWidget {
  const _ActivityDetailSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: Column(
        children: [
          Skeleton(width: 220, height: 30, radius: 10),
          SizedBox(height: 18),
          Skeleton(width: 260, height: 260, radius: 24),
          SizedBox(height: 22),
          Skeleton(width: double.infinity, height: 104, radius: 18),
          SizedBox(height: 14),
          Skeleton(width: double.infinity, height: 74, radius: 18),
        ],
      ),
    );
  }
}
