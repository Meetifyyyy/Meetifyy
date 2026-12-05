import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/push/push_controller.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../../shared/widgets/page_gradient.dart';
import '../../instant_match/instant_match.dart';
import '../../profile/profile.dart';
import '../application/notifications_controller.dart';
import '../domain/group_notifications.dart';
import '../domain/notification_target.dart';
import '../widgets/follow_requests_row.dart';
import '../widgets/invitation_tile.dart';
import '../widgets/notification_tile.dart';
import '../widgets/push_opt_in_card.dart';
import '../../../shared/errors/load_failed_state.dart';

/// `/notifications?tab=all|invitations` (`NotificationsRoute.jsx` + `.module.css`).
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key, this.initialTab = 'all'});

  final String initialTab;

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  final ScrollController _scrollController = ScrollController();
  late final NotificationsController _ctrl =
      ref.read(notificationsControllerProvider.notifier);
  Animation<double>? _routeAnim;
  AnimationStatusListener? _routeListener;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final normalized =
          widget.initialTab == 'invitations' ? 'invitations' : 'all';
      if (ref.read(notificationsControllerProvider).activeTab != normalized) {
        _ctrl.setTab(widget.initialTab);
      }
      final anim = ModalRoute.of(context)?.animation;
      if (anim != null && !anim.isCompleted) {
        void onStatus(AnimationStatus status) {
          if (status == AnimationStatus.completed) {
            anim.removeStatusListener(onStatus);
            _routeAnim = null;
            _routeListener = null;
            _activateScreen();
          }
        }

        _routeAnim = anim;
        _routeListener = onStatus;
        anim.addStatusListener(onStatus);
        return;
      }
      _activateScreen();
    });
  }

  void _activateScreen() {
    if (!mounted) return;
    _ctrl.setScreenVisible(true);
    final push = ref.read(pushControllerProvider);
    if (!push.available &&
        push.unavailableReason != PushUnavailableReason.notConfigured &&
        !push.loading) {
      unawaited(ref.read(pushControllerProvider.notifier).refreshStatus());
    }
  }

  @override
  void didUpdateWidget(NotificationsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ctrl.setTab(widget.initialTab);
      });
    }
  }

  @override
  void dispose() {
    if (_routeAnim != null && _routeListener != null) {
      _routeAnim!.removeStatusListener(_routeListener!);
    }
    _routeAnim = null;
    _routeListener = null;
    _ctrl.setScreenVisible(false);
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      if (ref.read(notificationsControllerProvider).activeTab == 'all') {
        unawaited(_ctrl.loadMore());
      }
    }
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  void _onNotificationTap(GroupedNotification grouped) {
    unawaited(_ctrl.markGroupRead(grouped));
    final lead = grouped.lead;
    final meta = lead.metadata;
    final isInstantMsg = lead.type == 'MESSAGE' &&
        (meta['isInstantMatch'] == true ||
            meta['chatType']?.toString().toLowerCase() == 'instant');
    if (isInstantMsg) {
      ref.read(instantMatchProvider.notifier).openMatchChat();
      return;
    }
    final target = notificationTargetPath(lead);
    if (target == null) return;
    if (target == '/notifications?tab=invitations') {
      _ctrl.setTab('invitations');
      return;
    }
    unawaited(context.openPage<void>(target, effect: PageEffect.slide));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(notificationsControllerProvider);
    final followReqs = ref.watch(followRequestsProvider);
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final viewPadding = MediaQuery.viewPaddingOf(context);

    final isAllTab = state.activeTab != 'invitations';

    final slivers = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, viewPadding.top + 10, 12, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Pressable(
                    onTap: _goBack,
                    semanticLabel: 'Go back',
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
                  Expanded(
                    child: Text(
                      'Notifications',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.changaOneStyle(
                        size: 28.8,
                        height: 1.2,
                        letterSpacingEm: -0.02,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _TabPill(
                      label: 'All notifications',
                      active: isAllTab,
                      onTap: () => _ctrl.setTab('all'),
                    ),
                    const SizedBox(width: 8),
                    _TabPill(
                      label: 'Invitations',
                      active: !isAllTab,
                      showBadgeDot: state.unreadInvCount > 0,
                      onTap: () => _ctrl.setTab('invitations'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      if (isAllTab)
        ..._buildAllSlivers(
          context,
          state: state,
          followReqs: followReqs,
          online: online,
          bottomInset: viewPadding.bottom,
        )
      else
        ..._buildInvitationsSlivers(
          context,
          state: state,
          online: online,
          bottomInset: viewPadding.bottom,
        ),
    ];

    return PageGradient(
      child: AppPullToRefresh(
        surface: PullSurface.canvas,
        onRefresh: _ctrl.refreshAll,
        child: CustomScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: slivers,
        ),
      ),
    );
  }

  List<Widget> _buildAllSlivers(
    BuildContext context, {
    required NotificationsState state,
    required FollowRequestsState followReqs,
    required bool online,
    required double bottomInset,
  }) {
    final colors = context.colors;
    final sections = state.groupedSections;

    if (state.loading && !state.hasFetchedAll) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 24),
          sliver: const SliverToBoxAdapter(
            child: _NotificationsSkeletonCard(),
          ),
        ),
      ];
    }
    if (!online && sections.isEmpty && followReqs.total == 0) {
      return const [
        SliverPadding(
          padding: EdgeInsets.all(24),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                SizedBox(height: 64),
                OfflineState(
                  message: 'Your notifications will load when you are back online.',
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (state.error != null && sections.isEmpty && followReqs.total == 0) {
      return [
        SliverPadding(
          padding: const EdgeInsets.all(24),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                const SizedBox(height: 64),
                LoadFailed(
                  error: state.error,
                  offlineMessage: 'Your notifications will load when you are back online.',
                  onRetry: _ctrl.loadInitial,
                ),
              ],
            ),
          ),
        ),
      ];
    }

    final rows = <_AllTabSlot>[];
    for (final sec in sections) {
      rows.add(_AllTabSlot.header(bucket: sec.bucket));
      for (final item in sec.items) {
        rows.add(_AllTabSlot.item(grouped: item));
      }
    }

    final skeletonCount = state.loadingMore ? 3 : 0;
    final totalCount = rows.length + skeletonCount;

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        sliver: SliverToBoxAdapter(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FollowRequestsRow(
                requests: followReqs.requests,
                total: followReqs.total,
                onTap: () => unawaited(
                  context.openPage<void>(
                    Routes.followRequests,
                    effect: PageEffect.slide,
                  ),
                ),
              ),
              const PushOptInCard(),
            ],
          ),
        ),
      ),
      if (rows.isEmpty && !state.loadingMore)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(24, 32, 24, bottomInset + 32),
          sliver: const SliverToBoxAdapter(
            child: EmptyState(
              icon: MeetifyyIcons.bell,
              title: 'All caught up!',
              message: 'You have no new notifications right now.',
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          sliver: DecoratedSliver(
            decoration: BoxDecoration(
              color: colors.bgWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: colors.borderLight),
            ),
            sliver: SliverPadding(
              padding: const EdgeInsets.all(1),
              sliver: SliverList.builder(
                itemCount: totalCount,
                itemBuilder: (context, index) {
                  final isTop = index == 0;
                  final isBottom = index == totalCount - 1;
                  final radius = BorderRadius.vertical(
                    top: isTop ? const Radius.circular(15) : Radius.zero,
                    bottom: isBottom ? const Radius.circular(15) : Radius.zero,
                  );

                  Widget wrapClip(Widget child) =>
                      (isTop || isBottom) ? ClipRRect(borderRadius: radius, child: child) : child;

                  if (index >= rows.length) {
                    final skelIdx = index - rows.length;
                    Widget row = _NotificationSkeletonRow(index: skelIdx);
                    if (skelIdx == 0) {
                      row = Semantics(
                        label: 'Loading more notifications',
                        liveRegion: true,
                        child: ExcludeSemantics(child: row),
                      );
                    }
                    return wrapClip(row);
                  }

                  final slot = rows[index];
                  if (slot.bucket != null) {
                    return wrapClip(
                      Container(
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                        margin: isTop
                            ? EdgeInsets.zero
                            : const EdgeInsets.only(top: 6),
                        decoration: isTop
                            ? null
                            : BoxDecoration(
                                border: Border(
                                  top: BorderSide(color: colors.borderLight),
                                ),
                              ),
                        child: Text(
                          slot.bucket!.label,
                          style: MeetifyyFonts.interStyle(
                            size: 14,
                            weight: FontWeight.w600,
                            height: 1.3,
                            letterSpacingEm: -0.005,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    );
                  }

                  final grouped = slot.grouped!;
                  return wrapClip(
                    NotificationTile(
                      key: ValueKey('notif-${grouped.lead.id}'),
                      grouped: grouped,
                      onTap: () => _onNotificationTap(grouped),
                      onTapActor: (username) => unawaited(
                        context.openPage<void>(
                          Routes.userProfile(username),
                          effect: PageEffect.slide,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      if (state.hasMore && !state.loadingMore)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 14, 12, bottomInset + 24),
          sliver: SliverToBoxAdapter(
            child: _LoadMoreButton(
              onTap: () => unawaited(_ctrl.loadMore()),
            ),
          ),
        )
      else
        SliverToBoxAdapter(child: SizedBox(height: bottomInset + 24)),
    ];
  }

  List<Widget> _buildInvitationsSlivers(
    BuildContext context, {
    required NotificationsState state,
    required bool online,
    required double bottomInset,
  }) {
    final colors = context.colors;
    final invites = state.mergedInvitations;

    if (state.loadingInvitations && !state.hasFetchedInvitations) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 8, 12, bottomInset + 24),
          sliver: const SliverToBoxAdapter(
            child: _InvitationsSkeletonCard(),
          ),
        ),
      ];
    }
    if (!online && invites.isEmpty) {
      return const [
        SliverPadding(
          padding: EdgeInsets.all(24),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                SizedBox(height: 64),
                OfflineState(
                  message: 'Your invitations will load when you are back online.',
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (state.invitationsError != null && invites.isEmpty) {
      return [
        SliverPadding(
          padding: const EdgeInsets.all(24),
          sliver: SliverToBoxAdapter(
            child: Column(
              children: [
                const SizedBox(height: 64),
                LoadFailed(
                  error: state.invitationsError,
                  offlineMessage: 'Your invitations will load when you are back online.',
                  onRetry: _ctrl.loadInitial,
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (invites.isEmpty && !state.loadingMoreInvitations) {
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(24, 64, 24, bottomInset + 24),
          sliver: const SliverToBoxAdapter(
            child: EmptyState(
              icon: MeetifyyIcons.bell,
              title: 'No invitations yet',
              message: 'You have no new invitations right now.',
            ),
          ),
        ),
      ];
    }

    final skeletonCount = state.loadingMoreInvitations ? 2 : 0;
    final totalCount = invites.length + skeletonCount;

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        sliver: DecoratedSliver(
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          sliver: SliverPadding(
            padding: const EdgeInsets.all(1),
            sliver: SliverList.builder(
              itemCount: totalCount,
              itemBuilder: (context, i) {
                final isTop = i == 0;
                final isBottom = i == totalCount - 1;
                final radius = BorderRadius.vertical(
                  top: isTop ? const Radius.circular(15) : Radius.zero,
                  bottom: isBottom ? const Radius.circular(15) : Radius.zero,
                );

                Widget wrapClip(Widget child) =>
                    (isTop || isBottom) ? ClipRRect(borderRadius: radius, child: child) : child;

                if (i >= invites.length) {
                  final skelIdx = i - invites.length;
                  Widget row = _InvitationSkeletonRow(
                    index: skelIdx,
                    showBottomBorder: !isBottom,
                  );
                  if (skelIdx == 0) {
                    row = Semantics(
                      label: 'Loading more invitations',
                      liveRegion: true,
                      child: ExcludeSemantics(child: row),
                    );
                  }
                  return wrapClip(row);
                }

                final inv = invites[i];
                return wrapClip(
                  InvitationTile(
                    key: ValueKey('inv-${inv.activityId}'),
                    invitation: inv,
                    isRead: state.readInvitationIds.contains(inv.id) ||
                        state.readInvitationIds.contains(inv.readTrackId),
                    isBusy: state.busyInvitationIds.contains(inv.id),
                    isLast: isBottom,
                    onTapCard: () {
                      _ctrl.markInvitationRead(inv);
                      if (inv.activityId.isEmpty) return;
                      unawaited(
                        context.openPage<void>(
                          Routes.activity(inv.activityId),
                          effect: PageEffect.slide,
                        ),
                      );
                    },
                    onTapHost: (username) => unawaited(
                      context.openPage<void>(
                        Routes.userProfile(username),
                        effect: PageEffect.slide,
                      ),
                    ),
                    onAccept: () {
                      unawaited(() async {
                        final activityId = await _ctrl.acceptInvitation(inv);
                        if (activityId != null &&
                            activityId.isNotEmpty &&
                            context.mounted) {
                          await context.openPage<void>(
                            Routes.activity(activityId),
                            effect: PageEffect.slide,
                          );
                        }
                      }());
                    },
                    onDecline: () => unawaited(_ctrl.declineInvitation(inv)),
                  ),
                );
              },
            ),
          ),
        ),
      ),
      if (state.hasMoreInvitations && !state.loadingMoreInvitations)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(12, 14, 12, bottomInset + 24),
          sliver: SliverToBoxAdapter(
            child: _LoadMoreButton(
              onTap: () => unawaited(_ctrl.loadMoreInvitations()),
            ),
          ),
        )
      else
        SliverToBoxAdapter(child: SizedBox(height: bottomInset + 24)),
    ];
  }
}

class _AllTabSlot {
  const _AllTabSlot.header({required this.bucket}) : grouped = null;

  const _AllTabSlot.item({required this.grouped}) : bucket = null;

  final DateBucket? bucket;
  final GroupedNotification? grouped;
}

class _LoadMoreButton extends StatelessWidget {
  const _LoadMoreButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(9999),
            border: Border.all(color: colors.borderLight),
          ),
          child: Text(
            'Load more',
            style: MeetifyyFonts.interStyle(
              size: 13.5,
              weight: FontWeight.w600,
              color: colors.textMain,
            ),
          ),
        ),
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.label,
    required this.active,
    required this.onTap,
    this.showBadgeDot = false,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool showBadgeDot;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7.5),
        decoration: BoxDecoration(
          color: active ? colors.primary : colors.bgWhite,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: active ? colors.primary : colors.borderLight,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 13,
                weight: FontWeight.w600,
                color: active ? const Color(0xFFFFFFFF) : colors.textMuted,
              ),
            ),
            if (showBadgeDot) ...[
              const SizedBox(width: 5.6),
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: active ? const Color(0xFFFFFFFF) : colors.primaryInk,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _NotificationsSkeletonCard extends StatelessWidget {
  const _NotificationsSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: 'Loading notifications',
      liveRegion: true,
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(14, 14, 14, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Skeleton.text(width: 56, height: 14),
                  ),
                ),
                for (var i = 0; i < 3; i++) _NotificationSkeletonRow(index: i),
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: colors.borderLight)),
                  ),
                  child: const Align(
                    alignment: Alignment.centerLeft,
                    child: Skeleton.text(width: 78, height: 14),
                  ),
                ),
                for (var i = 3; i < 7; i++) _NotificationSkeletonRow(index: i),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationSkeletonRow extends StatelessWidget {
  const _NotificationSkeletonRow({required this.index});

  final int index;

  static const _primaryWidths = [0.76, 0.58, 0.84, 0.66, 0.72, 0.62];
  static const _secondaryWidths = [0.42, 0.34, 0.48, 0.38, 0.44, 0.32];

  @override
  Widget build(BuildContext context) {
    final showThumb = index % 3 == 0;
    final showFollowPill = !showThumb && index % 5 == 2;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const Skeleton.circle(size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: _primaryWidths[index % _primaryWidths.length],
                  child: const Skeleton.text(height: 13.5),
                ),
                const SizedBox(height: 6),
                FractionallySizedBox(
                  widthFactor:
                      _secondaryWidths[index % _secondaryWidths.length],
                  child: const Skeleton.text(height: 11.5),
                ),
              ],
            ),
          ),
          if (showThumb) ...[
            const SizedBox(width: 12),
            const Skeleton(width: 38, height: 38, radius: 8),
          ] else if (showFollowPill) ...[
            const SizedBox(width: 12),
            const Skeleton(width: 80, height: 28, radius: 9999),
          ],
        ],
      ),
    );
  }
}

class _InvitationsSkeletonCard extends StatelessWidget {
  const _InvitationsSkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Semantics(
      label: 'Loading invitations',
      liveRegion: true,
      child: ExcludeSemantics(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.borderLight),
          ),
          child: Padding(
            padding: const EdgeInsets.all(1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 4; i++)
                  _InvitationSkeletonRow(
                    index: i,
                    showBottomBorder: i < 3,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _InvitationSkeletonRow extends StatelessWidget {
  const _InvitationSkeletonRow({
    required this.index,
    required this.showBottomBorder,
  });

  final int index;
  final bool showBottomBorder;

  static const _titleWidths = [0.82, 0.68, 0.76, 0.62];

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: showBottomBorder
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.borderLight)),
            )
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Skeleton(width: 42, height: 42, radius: 10),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FractionallySizedBox(
                  widthFactor: _titleWidths[index % _titleWidths.length],
                  child: const Skeleton.text(height: 13.5),
                ),
                const SizedBox(height: 6),
                const Skeleton.text(width: 104, height: 11.5),
                const SizedBox(height: 10),
                const Row(
                  children: [
                    Skeleton(width: 78, height: 28, radius: 9999),
                    SizedBox(width: 10.4),
                    Skeleton(width: 78, height: 28, radius: 9999),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
