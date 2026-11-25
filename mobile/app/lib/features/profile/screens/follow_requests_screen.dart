import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/follow_requests_controller.dart';
import '../../../core/network/retry_hint.dart';

/// `/notifications/follow-requests` (`features/notifications/pages/FollowRequestsRoute.jsx`).
///
/// Lists pending requests to follow the viewer's private account with
/// optimistic Accept and Decline actions.
class FollowRequestsScreen extends ConsumerStatefulWidget {
  const FollowRequestsScreen({super.key});

  @override
  ConsumerState<FollowRequestsScreen> createState() =>
      _FollowRequestsScreenState();
}

class _FollowRequestsScreenState extends ConsumerState<FollowRequestsScreen> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 220) {
      unawaited(ref.read(followRequestsProvider.notifier).loadMore());
    }
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.notifications);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(followRequestsProvider);
    final notifier = ref.read(followRequestsProvider.notifier);
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final surface = colors.surfaceScreen(MediaQuery.sizeOf(context).width);
    const barH = 54.0;
    final topBarH = viewPadding.top + barH;

    Widget body;
    if (state.loading && state.requests.isEmpty) {
      body = const SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: RowSkeleton(
          count: 6,
          avatarSize: 40,
          rowPadding: EdgeInsets.symmetric(vertical: 10),
          label: 'Loading follow requests',
        ),
      );
    } else if (!online && state.requests.isEmpty) {
      body = const Center(
        child: OfflineState(
          message: 'Your follow requests will load when you are back online.',
        ),
      );
    } else if (state.error != null && state.requests.isEmpty) {
      body = Center(
        child: ErrorState(
          title: 'Could not load follow requests',
          message: retryHint(state.error),
          onRetry: () => unawaited(notifier.refresh(initial: true)),
        ),
      );
    } else if (state.requests.isEmpty && !state.hasMore) {
      body = const Center(
        child: EmptyState(
          title: 'No follow requests',
          message: 'Requests to follow you will show up here.',
        ),
      );
    } else {
      body = AppPullToRefresh(
        surface: PullSurface.sheet,
        onRefresh: notifier.refresh,
        child: ListView.separated(
          controller: _scrollController,
          padding: EdgeInsets.fromLTRB(
            14,
            10,
            14,
            viewPadding.bottom + 24,
          ),
          itemCount: state.requests.length + (state.loadingMore ? 1 : 0),
          separatorBuilder: (_, _) => const SizedBox(height: 6),
          itemBuilder: (context, index) {
            if (index >= state.requests.length) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: MeetifyySpinner(size: 18)),
              );
            }
            final item = state.requests[index];
            return _FollowRequestRow(
              key: ValueKey(item.user.id),
              item: item,
              onOpenProfile: () => unawaited(
                context.openPage<void>(
                  Routes.userProfile(item.user.username),
                  effect: PageEffect.centre,
                ),
              ),
              onAccept: () => unawaited(notifier.accept(item.user.id)),
              onDecline: () => unawaited(notifier.decline(item.user.id)),
            );
          },
        ),
      );
    }

    return ColoredBox(
      color: surface,
      child: Stack(
        children: [
          Positioned.fill(top: topBarH, child: body),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: topBarH,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: surface,
                border: Border(bottom: BorderSide(color: colors.borderLight)),
              ),
              child: Padding(
                padding: EdgeInsets.only(
                  top: viewPadding.top,
                  left: 12,
                  right: 14,
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back',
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
                        'Follow requests',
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
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FollowRequestRow extends StatelessWidget {
  const _FollowRequestRow({
    super.key,
    required this.item,
    required this.onOpenProfile,
    required this.onAccept,
    required this.onDecline,
  });

  final FollowRequestItem item;
  final VoidCallback onOpenProfile;
  final VoidCallback onAccept;
  final VoidCallback onDecline;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = item.user;
    return Pressable(
      onTap: onOpenProfile,
      pressedScale: 0.99,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.bgWhite,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: colors.borderLight),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              UserAvatar(
                avatar: user.avatar,
                size: 40,
                name: user.shownName,
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      user.shownName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 14.5,
                        weight: FontWeight.w600,
                        height: 1.2,
                        color: colors.textMain,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '@${user.username}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(
                        size: 12.8,
                        height: 1.2,
                        color: colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Pressable(
                onTap: onAccept,
                semanticLabel: 'Accept request from ${user.shownName}',
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(Radii.full),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Accept',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      height: 1.0,
                      weight: FontWeight.w600,
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Pressable(
                onTap: onDecline,
                semanticLabel: 'Decline request from ${user.shownName}',
                child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(color: colors.border),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Decline',
                    style: MeetifyyFonts.interStyle(
                      size: 13,
                      height: 1.0,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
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
