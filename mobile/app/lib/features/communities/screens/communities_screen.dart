import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/explore_communities_controller.dart';
import '../application/my_communities.dart';
import '../sheets/create_community_sheet.dart';
import '../widgets/community_row.dart';
import '../widgets/community_skeletons.dart';
import '../../../core/network/retry_hint.dart';

/// `/communities` (`CommunitiesRoute.jsx`):
/// Sticky Changa One header (`28.8 px`, `-0.02 em`), circular Search + Create (+)
/// buttons, swipeable "Yours" & "Explore" [PageView] panes, and live straddling
/// tab indicator.
class CommunitiesScreen extends ConsumerStatefulWidget {
  const CommunitiesScreen({super.key, this.initialTab = 'yours'});

  final String initialTab;

  @override
  ConsumerState<CommunitiesScreen> createState() => _CommunitiesScreenState();
}

class _CommunitiesScreenState extends ConsumerState<CommunitiesScreen> {
  late int _tabIndex;
  late final PageController _pageController;
  late bool _exploreWanted;
  bool _panesMounted = true;
  bool _checkedDeferredPanes = false;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab == 'explore' ? 1 : 0;
    _exploreWanted = _tabIndex == 1;
    _pageController = PageController(initialPage: _tabIndex)
      ..addListener(_onPageScroll);
    unawaited(
      Future.microtask(() {
        if (!mounted) return;
        unawaited(ref.read(myCommunitiesProvider.notifier).prime());
        if (_exploreWanted) {
          unawaited(ref.read(exploreCommunitiesProvider.notifier).ensureLoaded());
        }
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_checkedDeferredPanes) {
      _checkedDeferredPanes = true;
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      final anim = ModalRoute.of(context)?.animation;
      if (!reduce &&
          anim != null &&
          anim.status == AnimationStatus.forward &&
          anim.value == 0.0) {
        _panesMounted = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_panesMounted) {
            setState(() => _panesMounted = true);
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant CommunitiesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      final target = widget.initialTab == 'explore' ? 1 : 0;
      if (target != _tabIndex) {
        _selectTab(target);
      }
    }
  }

  @override
  void dispose() {
    _pageController
      ..removeListener(_onPageScroll)
      ..dispose();
    super.dispose();
  }

  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    final page = _pageController.page ?? _tabIndex.toDouble();
    if (page > 0.05 && !_exploreWanted) {
      setState(() => _exploreWanted = true);
      unawaited(ref.read(exploreCommunitiesProvider.notifier).ensureLoaded());
    }
  }

  void _selectTab(int index) {
    if (index == 1 && !_exploreWanted) {
      setState(() => _exploreWanted = true);
      unawaited(ref.read(exploreCommunitiesProvider.notifier).ensureLoaded());
    }
    setState(() => _tabIndex = index);
    if (_pageController.hasClients) {
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduce) {
        _pageController.jumpToPage(index);
      } else {
        unawaited(
          _pageController.animateToPage(
            index,
            duration: const Duration(milliseconds: 300),
            curve: const Cubic(0.22, 1.0, 0.36, 1.0),
          ),
        );
      }
    }
  }

  void _openSearch() {
    unawaited(context.openPage<void>(Routes.communitySearch));
  }

  void _openCreate() {
    final user = ref.read(sessionControllerProvider).user;
    if (user?.isVerified != true) {
      unawaited(
        showVerificationSheet(
          context,
          message: 'Verify with a live selfie to create a community.',
          isPending: user?.isVerificationPending ?? false,
        ),
      );
      return;
    }
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    unawaited(showCreateCommunitySheet(context));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final topInset = MediaQuery.viewPaddingOf(context).top;
    final padding = MediaQuery.paddingOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final bottomClearance = math.max(padding.bottom, viewPadding.bottom) + 12.0;
    final screenBg = colors.surfaceScreen(MediaQuery.sizeOf(context).width);

    return ColoredBox(
      color: screenBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            color: screenBg,
            child: Padding(
              padding: EdgeInsets.only(
                top: topInset + 12,
                left: 8 + viewPadding.left,
                right: 8 + viewPadding.right,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            'Communities',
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
                      ),
                      const SizedBox(width: 12),
                      Transform.translate(
                        offset: const Offset(0, -3),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Pressable(
                              onTap: _openSearch,
                              semanticLabel: 'Search communities',
                              pressedScale: 0.94,
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: colors.isDark
                                      ? const Color.fromRGBO(255, 255, 255, 0.12)
                                      : colors.bgSoft,
                                  shape: BoxShape.circle,
                                ),
                                child: Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.search,
                                    size: 20,
                                    strokeWidth: 2.5,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Pressable(
                              onTap: _openCreate,
                              semanticLabel: 'Create community',
                              pressedScale: 0.94,
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: colors.primary,
                                  shape: BoxShape.circle,
                                ),
                                child: const Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.plus,
                                    size: 20,
                                    strokeWidth: 2.75,
                                    color: Color(0xFFFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SizedBox(
                    height: 48,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final stripW = constraints.maxWidth;
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 1,
                              child: ColoredBox(color: colors.borderLight),
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: _TabButton(
                                    label: 'Yours',
                                    active: _tabIndex == 0,
                                    onTap: () => _selectTab(0),
                                  ),
                                ),
                                Expanded(
                                  child: _TabButton(
                                    label: 'Explore',
                                    active: _tabIndex == 1,
                                    onTap: () => _selectTab(1),
                                  ),
                                ),
                              ],
                            ),
                            AnimatedBuilder(
                              animation: _pageController,
                              builder: (context, child) {
                                final raw = _pageController.hasClients
                                    ? (_pageController.page ??
                                        _tabIndex.toDouble())
                                    : _tabIndex.toDouble();
                                final progress = raw.clamp(0.0, 1.0);
                                final centerX =
                                    stripW * (0.25 + 0.5 * progress);
                                return Positioned(
                                  left: centerX - 22,
                                  bottom: -2,
                                  child: child!,
                                );
                              },
                              child: Container(
                                width: 44,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: colors.textMain,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          Expanded(
            child: _panesMounted
                ? PageView(
                    controller: _pageController,
                    onPageChanged: (index) {
                      setState(() {
                        _tabIndex = index;
                        if (index == 1) _exploreWanted = true;
                      });
                      if (index == 1) {
                        unawaited(
                          ref
                              .read(exploreCommunitiesProvider.notifier)
                              .ensureLoaded(),
                        );
                      }
                    },
                    children: [
                      _YoursCommunitiesPane(bottomClearance: bottomClearance),
                      _exploreWanted
                          ? _ExploreCommunitiesPane(
                              bottomClearance: bottomClearance,
                            )
                          : const SizedBox.shrink(),
                    ],
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: label,
      pressedOpacity: 0.7,
      child: SizedBox(
        height: 48,
        child: Center(
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            style: MeetifyyFonts.interStyle(
              size: 15.2,
              weight: FontWeight.w600,
              color: active ? colors.textMain : colors.textMuted,
            ),
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: MeetifyyFonts.interStyle(
              size: 20.8,
              weight: FontWeight.w800,
              height: 1.1,
              letterSpacingEm: -0.02,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 6.4),
          Text(
            subtitle,
            style: MeetifyyFonts.interStyle(
              size: 13.6,
              height: 1.2,
              color: colors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _YoursCommunitiesPane extends ConsumerStatefulWidget {
  const _YoursCommunitiesPane({required this.bottomClearance});

  final double bottomClearance;

  @override
  ConsumerState<_YoursCommunitiesPane> createState() =>
      _YoursCommunitiesPaneState();
}

class _YoursCommunitiesPaneState extends ConsumerState<_YoursCommunitiesPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Matches Capacitor `byRecentActivity`: strictly `lastPostAt` descending,
  /// preserving server join order for communities without posts.
  List<CommunitySummary> _sorted(List<CommunitySummary> items) {
    final list = [...items];
    list.sort((a, b) {
      final aTs = a.lastPostAt?.millisecondsSinceEpoch;
      final bTs = b.lastPostAt?.millisecondsSinceEpoch;
      if (aTs != null && bTs != null) return bTs.compareTo(aTs);
      if (aTs != null && bTs == null) return -1;
      if (aTs == null && bTs != null) return 1;
      return 0;
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(myCommunitiesProvider);
    final online = ref.watch(onlineProvider);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final sorted = _sorted(state.communities);

    final showSkeleton = (state.loading ||
            (!state.hasFetched && online && state.error == null)) &&
        sorted.isEmpty;

    return AppPullToRefresh(
      surface: PullSurface.sheet,
      onRefresh: () => ref.read(myCommunitiesProvider.notifier).refresh(),
      child: showSkeleton || (!online && sorted.isEmpty) || (state.error != null && sorted.isEmpty)
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                8 + viewPadding.left,
                12,
                8 + viewPadding.right,
                widget.bottomClearance,
              ),
              children: [
                if (showSkeleton) ...const [
                  // The loaded list's heading, so the cards do not move.
                  _SectionHeading(
                    title: 'Communities you’ve joined',
                    subtitle:
                        'Jump back into the groups you’re already part of.',
                  ),
                  CommunityRowSkeleton(count: 4),
                ] else if (!online && sorted.isEmpty)
                  const OfflineState(
                    message:
                        'Your communities will load when you are back online.',
                  )
                else
                  _PaneErrorCard(
                    title: 'Couldn’t load your communities',
                    error: state.error,
                    onRetry: () => unawaited(
                      ref.read(myCommunitiesProvider.notifier).refresh(),
                    ),
                  ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                8 + viewPadding.left,
                12,
                8 + viewPadding.right,
                widget.bottomClearance,
              ),
              itemCount: 1 + sorted.length,
              itemBuilder: (context, index) {
                if (index == 0) {
                  return const _SectionHeading(
                    title: 'Communities you’ve joined',
                    subtitle:
                        'Jump back into the groups you’re already part of.',
                  );
                }
                final item = sorted[index - 1];
                return Padding(
                  padding: EdgeInsets.only(top: index > 1 ? 8 : 0),
                  child: CommunityRow(
                    key: ValueKey(item.id),
                    community: item,
                  ),
                );
              },
            ),
    );
  }
}

class _ExploreCommunitiesPane extends ConsumerStatefulWidget {
  const _ExploreCommunitiesPane({required this.bottomClearance});

  final double bottomClearance;

  @override
  ConsumerState<_ExploreCommunitiesPane> createState() =>
      _ExploreCommunitiesPaneState();
}

class _ExploreCommunitiesPaneState
    extends ConsumerState<_ExploreCommunitiesPane>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final state = ref.watch(exploreCommunitiesProvider);
    final online = ref.watch(onlineProvider);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final list = state.communities;
    final showSkeleton = (state.loading ||
            (!state.hasFetched && online && state.error == null)) &&
        list.isEmpty;
    final showMore = !showSkeleton && list.isNotEmpty && state.hasMore && online;

    return AppPullToRefresh(
      surface: PullSurface.sheet,
      onRefresh: () => ref.read(exploreCommunitiesProvider.notifier).refresh(),
      child: showSkeleton ||
              (!online && list.isEmpty) ||
              (online && state.error != null && list.isEmpty)
          ? ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                8 + viewPadding.left,
                12,
                8 + viewPadding.right,
                widget.bottomClearance,
              ),
              children: [
                const _SectionHeading(
                  title: 'Discover your people',
                  subtitle:
                      'Find communities built around what you love, across campus.',
                ),
                if (showSkeleton)
                  const CommunityRowSkeleton(count: 5)
                else if (!online && list.isEmpty)
                  const OfflineState(
                    message: 'Communities will load when you are back online.',
                  )
                else
                  _PaneErrorCard(
                    title: 'Couldn’t load communities',
                    error: state.error,
                    onRetry: () => unawaited(
                      ref.read(exploreCommunitiesProvider.notifier).refresh(),
                    ),
                  ),
              ],
            )
          : ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                8 + viewPadding.left,
                12,
                8 + viewPadding.right,
                widget.bottomClearance,
              ),
              itemCount: 1 + list.length + (showMore ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return const _SectionHeading(
                    title: 'Discover your people',
                    subtitle:
                        'Find communities built around what you love, across campus.',
                  );
                }
                final itemIndex = index - 1;
                if (itemIndex < list.length) {
                  final item = list[itemIndex];
                  return Padding(
                    padding: EdgeInsets.only(top: itemIndex > 0 ? 8 : 0),
                    child: CommunityRow(
                      key: ValueKey(item.id),
                      community: item,
                    ),
                  );
                }
                return _ShowMoreButton(
                  busy: state.loadingMore,
                  onTap: () => unawaited(
                    ref.read(exploreCommunitiesProvider.notifier).loadMore(),
                  ),
                );
              },
            ),
    );
  }
}

class _ShowMoreButton extends StatelessWidget {
  const _ShowMoreButton({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 12),
      child: Center(
        child: Pressable(
          enabled: !busy,
          semanticLabel: 'Show more communities',
          onTap: onTap,
          child: Opacity(
            opacity: busy ? 0.6 : 1.0,
            child: Container(
              height: 44,
              constraints: const BoxConstraints(minWidth: 176),
              padding: const EdgeInsets.symmetric(horizontal: 24),
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.border),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Opacity(
                    opacity: busy ? 0 : 1,
                    child: Text(
                      'Show more',
                      style: MeetifyyFonts.interStyle(
                        size: 14.4,
                        weight: FontWeight.w600,
                        color: colors.textMain,
                      ),
                    ),
                  ),
                  if (busy) const MeetifyySpinner(size: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PaneErrorCard extends StatelessWidget {
  const _PaneErrorCard({required this.title, required this.error, required this.onRetry});

  final String title;
  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
      child: Column(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: colors.bgSoft,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: MeetifyyIcon(
                MeetifyyIcons.alertCircle,
                size: 22,
                color: colors.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: MeetifyyFonts.interStyle(
              size: 16.8,
              weight: FontWeight.w600,
              color: colors.textMain,
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 416),
            child: Text(
              retryHint(error),
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14.4,
                height: 1.5,
                color: colors.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 24),
          Pressable(
            onTap: onRetry,
            semanticLabel: 'Try again',
            child: Container(
              height: 40,
              padding: const EdgeInsets.symmetric(horizontal: 17.6),
              decoration: BoxDecoration(
                color: colors.bgWhite,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: colors.border),
              ),
              alignment: Alignment.center,
              child: Text(
                'Try again',
                style: MeetifyyFonts.interStyle(
                  size: 14.4,
                  weight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
