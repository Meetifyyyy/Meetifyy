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
import '../../../shared/widgets/page_gradient.dart';
import '../../instant_match/instant_match.dart';
import '../application/crew_controller.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../widgets/create_activity_card.dart';
import '../widgets/crew_card.dart';

/// The page's side gutter, on every component.
const double crewGutter = 16;

/// Between components of the same kind (card to card, a heading to its list).
const double crewGap = 8;

/// Between different kinds of components (header, tabs, banners, sections).
const double crewKindGap = 16;

/// `/crew` — Find Your Crew screen (`FindYourCrewPage.jsx`).
class CrewScreen extends ConsumerStatefulWidget {
  const CrewScreen({
    super.key,
    this.initialTabQuery,
    this.initialViewQuery,
  });

  final String? initialTabQuery;
  final String? initialViewQuery;

  @override
  ConsumerState<CrewScreen> createState() => _CrewScreenState();
}

class _CrewScreenState extends ConsumerState<CrewScreen> {
  final ScrollController _scroll = ScrollController();
  CrewTab _tab = CrewTab.all;
  CrewAllView _allView = CrewAllView.sections;

  @override
  void initState() {
    super.initState();
    _applyQueryParams();
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(savedActivitiesProvider.notifier).hydrateFromServer());
      _ensureTabLoaded(_tab, _allView);
    });
  }

  @override
  void didUpdateWidget(CrewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTabQuery != widget.initialTabQuery ||
        oldWidget.initialViewQuery != widget.initialViewQuery) {
      _applyQueryParams();
      _ensureTabLoaded(_tab, _allView);
    }
  }

  void _applyQueryParams() {
    final user = ref.read(sessionControllerProvider).user;
    final hasCollege = _resolveCollegeName(user, null) != null;
    _tab = CrewTab.fromQuery(widget.initialTabQuery, hasCollege: hasCollege);
    _allView = widget.initialViewQuery == 'for-you'
        ? CrewAllView.forYou
        : CrewAllView.sections;
  }

  String? _resolveCollegeName(CurrentUser? user, String? discoverName) {
    final disc = discoverName?.trim();
    if (disc != null && disc.isNotEmpty) return disc;
    final own = user?.collegeName?.trim();
    if (own != null && own.isNotEmpty) return own;
    return null;
  }

  void _ensureTabLoaded(CrewTab tab, CrewAllView view) {
    switch (tab) {
      case CrewTab.all:
        if (view == CrewAllView.forYou) {
          unawaited(ref.read(crewScopedFeedProvider('for_you').notifier).ensureLoaded());
        } else {
          unawaited(ref.read(crewDiscoverProvider.notifier).ensureLoaded());
        }
        break;
      case CrewTab.college:
        unawaited(ref.read(crewScopedFeedProvider('college').notifier).ensureLoaded());
        break;
      case CrewTab.oneOnOne:
        unawaited(ref.read(crewScopedFeedProvider('one_on_one').notifier).ensureLoaded());
        break;
      case CrewTab.myActivities:
        unawaited(ref.read(myActivitiesProvider.notifier).refresh());
        break;
      case CrewTab.saved:
        unawaited(ref.read(savedActivitiesFeedProvider.notifier).refresh());
        break;
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent - pos.pixels > 400) return;
    if (_tab == CrewTab.all && _allView == CrewAllView.forYou) {
      unawaited(ref.read(crewScopedFeedProvider('for_you').notifier).loadMore());
    } else if (_tab == CrewTab.college) {
      unawaited(ref.read(crewScopedFeedProvider('college').notifier).loadMore());
    } else if (_tab == CrewTab.oneOnOne) {
      unawaited(ref.read(crewScopedFeedProvider('one_on_one').notifier).loadMore());
    } else if (_tab == CrewTab.saved) {
      unawaited(ref.read(savedActivitiesFeedProvider.notifier).loadMore());
    }
  }

  Future<void> _onRefresh() async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    await Future.wait<void>([
      ref.read(savedActivitiesProvider.notifier).hydrateFromServer(force: true),
      switch (_tab) {
        CrewTab.all => _allView == CrewAllView.forYou
            ? ref.read(crewScopedFeedProvider('for_you').notifier).refresh()
            : ref.read(crewDiscoverProvider.notifier).refresh(),
        CrewTab.college =>
          ref.read(crewScopedFeedProvider('college').notifier).refresh(),
        CrewTab.oneOnOne =>
          ref.read(crewScopedFeedProvider('one_on_one').notifier).refresh(),
        CrewTab.myActivities =>
          ref.read(myActivitiesProvider.notifier).refresh(),
        CrewTab.saved =>
          ref.read(savedActivitiesFeedProvider.notifier).refresh(),
      },
    ]);
  }

  void _selectTab(CrewTab tab) {
    if (_tab == tab && _allView == CrewAllView.sections) return;
    setState(() {
      _tab = tab;
      _allView = CrewAllView.sections;
    });
    _ensureTabLoaded(tab, CrewAllView.sections);
  }

  void _openForYouFull() {
    setState(() {
      _tab = CrewTab.all;
      _allView = CrewAllView.forYou;
    });
    _ensureTabLoaded(CrewTab.all, CrewAllView.forYou);
  }

  void _onCreateTap() {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    final user = ref.read(sessionControllerProvider).user;
    if (user == null || !user.isVerified) {
      unawaited(
        showVerificationSheet(
          context,
          message: 'Verify with a live selfie to create activities.',
        ),
      );
      return;
    }
    unawaited(
      context.openPage(Routes.crewCreate, effect: PageEffect.centre),
    );
  }

  void _openDetail(CrewActivity activity) {
    unawaited(context.openPage(Routes.activity(activity.id), effect: PageEffect.none));
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final discover = ref.watch(crewDiscoverProvider);
    final collegeName = _resolveCollegeName(user, discover.data.collegeName);
    final tabs = CrewTab.visibleTabs(hasCollege: collegeName != null);
    final effectiveTab =
        (collegeName == null && _tab == CrewTab.college) ? CrewTab.all : _tab;

    final topPad = MediaQuery.viewPaddingOf(context).top;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final stripColor = PageGradient.stripColor(colors, MediaQuery.sizeOf(context), topPad);

    return PageGradient(
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppPullToRefresh(
            onRefresh: _onRefresh,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
            // Header ("Crew" Changa One + circular Search button + pill tabs).
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(crewGutter, topPad + crewGap, crewGutter, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Text(
                              'Crew',
                              style: MeetifyyFonts.changaOneStyle(
                                size: 28.8,
                                height: 1.15,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ),
                        Pressable(
                          onTap: () => unawaited(
                            context.openPage(Routes.crewSearch, effect: PageEffect.none),
                          ),
                          pressedScale: 0.94,
                          semanticLabel: 'Search activities',
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: colors.isDark
                                  ? const Color.fromRGBO(255, 255, 255, 0.08)
                                  : colors.bgWhite,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: colors.isDark
                                    ? const Color.fromRGBO(255, 255, 255, 0.10)
                                    : colors.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: MeetifyyIcon(
                              MeetifyyIcons.search,
                              size: 20,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: crewKindGap),
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: tabs.length,
                        separatorBuilder: (_, _) => const SizedBox(width: crewGap),
                        itemBuilder: (context, index) {
                          final t = tabs[index];
                          final active = effectiveTab == t;
                          return Pressable(
                            onTap: () => _selectTab(t),
                            semanticLabel: t.label(collegeName: collegeName),
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: active
                                    ? colors.primary
                                    : (colors.isDark
                                        ? const Color.fromRGBO(
                                            255,
                                            255,
                                            255,
                                            0.04,
                                          )
                                        : colors.bgWhite),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: active
                                      ? colors.primary
                                      : (colors.isDark
                                          ? const Color.fromRGBO(
                                              255,
                                              255,
                                              255,
                                              0.10,
                                            )
                                          : colors.border),
                                ),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                t.label(collegeName: collegeName),
                                style: MeetifyyFonts.interStyle(
                                  size: 12.5,
                                  weight: FontWeight.w600,
                                  color: active
                                      ? const Color(0xFFFFFFFF)
                                      : (colors.isDark
                                          ? const Color(0xFFF1F5F9)
                                          : colors.textMuted),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Top cards: InstantMatchCard (verified, every tab) + CreateActivityCard (All tab).
            // 16 below the tabs, 8 between the two cards, 16 before the body.
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(crewGutter, crewKindGap, crewGutter, 0),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (user?.isVerified == true) const InstantMatchCard(),
                    if (user?.isVerified == true && effectiveTab == CrewTab.all)
                      const SizedBox(height: crewGap),
                    if (effectiveTab == CrewTab.all) CreateActivityCard(onCreateTap: _onCreateTap),
                    if (user?.isVerified == true || effectiveTab == CrewTab.all)
                      const SizedBox(height: crewKindGap),
                  ],
                ),
              ),
            ),

            // Active tab body.
            SliverPadding(
              padding: EdgeInsets.fromLTRB(crewGutter, 0, crewGutter, bottomPad + 24),
              sliver: SliverToBoxAdapter(
                child: _buildTabBody(
                  context,
                  tab: effectiveTab,
                  collegeName: collegeName,
                  discover: discover,
                ),
              ),
            ),
          ],
        ),
      ),
          if (topPad > 0)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: topPad,
              child: IgnorePointer(child: ColoredBox(color: stripColor)),
            ),
        ],
      ),
    );
  }

  Widget _buildTabBody(
    BuildContext context, {
    required CrewTab tab,
    required String? collegeName,
    required CrewDiscoverState discover,
  }) {
    switch (tab) {
      case CrewTab.all:
        if (_allView == CrewAllView.forYou) {
          final forYou = ref.watch(crewScopedFeedProvider('for_you'));
          return _ForYouFullView(
            feed: forYou,
            onBack: () => setState(() => _allView = CrewAllView.sections),
            onOpen: _openDetail,
          );
        }
        if (discover.loading && !discover.loaded) {
          return const _CrewSkeletonList();
        }
        if (discover.error != null && !discover.loaded) {
          return ErrorState(
            onRetry: () => unawaited(
              ref.read(crewDiscoverProvider.notifier).refresh(),
            ),
          );
        }
        final data = discover.data;
        if (data.isEmpty) {
          return const _DashedEmptyCard(message: 'No activities yet.', kind: _EmptyKind.all);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (data.forYou.items.isNotEmpty) ...[
              _SectionBlock(
                title: 'For You',
                onSeeAll: data.forYou.hasMore ? _openForYouFull : null,
                items: data.forYou.items,
                onOpen: _openDetail,
              ),
              const SizedBox(height: crewKindGap),
            ],
            if (data.college.items.isNotEmpty) ...[
              _SectionBlock(
                title: 'From ${collegeName ?? 'Your College'}',
                onSeeAll: data.college.hasMore && collegeName != null
                    ? () => _selectTab(CrewTab.college)
                    : null,
                items: data.college.items,
                onOpen: _openDetail,
              ),
              const SizedBox(height: crewKindGap),
            ],
            if (data.oneOnOne.items.isNotEmpty)
              _SectionBlock(
                title: '1-on-1',
                onSeeAll: data.oneOnOne.hasMore
                    ? () => _selectTab(CrewTab.oneOnOne)
                    : null,
                items: data.oneOnOne.items,
                onOpen: _openDetail,
              ),
          ],
        );

      case CrewTab.college:
        return _ScopedFeedBody(
          feed: ref.watch(crewScopedFeedProvider('college')),
          emptyMessage: 'No activities yet.',
          onRetry: () => unawaited(
            ref.read(crewScopedFeedProvider('college').notifier).refresh(),
          ),
          onOpen: _openDetail,
        );

      case CrewTab.oneOnOne:
        return _ScopedFeedBody(
          feed: ref.watch(crewScopedFeedProvider('one_on_one')),
          emptyMessage: 'No activities yet.',
          onRetry: () => unawaited(
            ref.read(crewScopedFeedProvider('one_on_one').notifier).refresh(),
          ),
          onOpen: _openDetail,
        );

      case CrewTab.myActivities:
        final mine = ref.watch(myActivitiesProvider);
        if (mine.loading && !mine.loaded) return const _CrewSkeletonList();
        if (mine.error != null && !mine.loaded) {
          return ErrorState(
            onRetry: () =>
                unawaited(ref.read(myActivitiesProvider.notifier).refresh()),
          );
        }
        final buckets = partitionCrewMyActivities(mine.items);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _MyBucketSection(
              title: 'Ongoing Activities',
              count: buckets.ongoing.length,
              pulsingDot: true,
              emptyMessage: 'No ongoing activities right now.',
              items: buckets.ongoing,
              onOpen: _openDetail,
            ),
            const SizedBox(height: crewKindGap),
            _MyBucketSection(
              title: 'Upcoming Activities',
              count: buckets.upcoming.length,
              emptyMessage: 'No upcoming activities scheduled.',
              items: buckets.upcoming,
              onOpen: _openDetail,
            ),
            const SizedBox(height: crewKindGap),
            _MyBucketSection(
              title: 'Past Activities',
              count: buckets.past.length,
              emptyMessage: 'No past activities yet.',
              items: buckets.past,
              onOpen: _openDetail,
            ),
          ],
        );

      case CrewTab.saved:
        final savedFeed = ref.watch(savedActivitiesFeedProvider);
        final savedIds = ref.watch(savedActivitiesProvider);
        if (savedFeed.loading && !savedFeed.loaded && savedIds.isEmpty) {
          return const _CrewSkeletonList();
        }
        final items = ref
            .read(savedActivitiesFeedProvider.notifier)
            .mergedWithLocalSaved();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Saved Activities',
              style: MeetifyyFonts.interStyle(
                size: 16.5,
                weight: FontWeight.w700,
                color: context.colors.textMain,
              ),
            ),
            const SizedBox(height: crewGap),
            if (items.isEmpty)
              const _DashedEmptyCard(
                message: 'Nothing saved yet. Bookmark an activity to find it here.',
              )
            else ...[
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: crewGap),
                CrewCard(
                  activity: items[i],
                  onTap: () => _openDetail(items[i]),
                ),
              ],
              if (savedFeed.loadingMore)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: MeetifyySpinner(size: 20)),
                ),
            ],
          ],
        );
    }
  }
}

class _SectionBlock extends StatelessWidget {
  const _SectionBlock({
    required this.title,
    required this.items,
    required this.onOpen,
    this.onSeeAll,
  });

  final String title;
  final List<CrewActivity> items;
  final ValueChanged<CrewActivity> onOpen;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: MeetifyyFonts.interStyle(
                  size: 16.5,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
            ),
            if (onSeeAll != null)
              Pressable(
                onTap: onSeeAll,
                semanticLabel: 'See all $title',
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'See All',
                      style: MeetifyyFonts.interStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        color: colors.primary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    MeetifyyIcon(
                      MeetifyyIcons.chevronRight,
                      size: 16,
                      color: colors.primary,
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: crewGap),
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: crewGap),
          CrewCard(activity: items[i], onTap: () => onOpen(items[i])),
        ],
      ],
    );
  }
}

class _ForYouFullView extends StatelessWidget {
  const _ForYouFullView({
    required this.feed,
    required this.onBack,
    required this.onOpen,
  });

  final CrewFeedState feed;
  final VoidCallback onBack;
  final ValueChanged<CrewActivity> onOpen;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Pressable(
              onTap: onBack,
              semanticLabel: 'Back to All sections',
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.bgSoft,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: MeetifyyIcon(
                  MeetifyyIcons.chevronLeft,
                  size: 18,
                  color: colors.textMain,
                ),
              ),
            ),
            const SizedBox(width: crewGap),
            Text(
              'For You',
              style: MeetifyyFonts.interStyle(
                size: 17,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
          ],
        ),
        const SizedBox(height: crewGap),
        if (feed.loading && !feed.loaded)
          const _CrewSkeletonList()
        else if (feed.items.isEmpty)
          const _DashedEmptyCard(message: 'Nothing to recommend just yet.', kind: _EmptyKind.all)
        else ...[
          for (var i = 0; i < feed.items.length; i++) ...[
            if (i > 0) const SizedBox(height: crewGap),
            CrewCard(
              activity: feed.items[i],
              onTap: () => onOpen(feed.items[i]),
            ),
          ],
          if (feed.loadingMore)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: MeetifyySpinner(size: 20)),
            ),
        ],
      ],
    );
  }
}

class _ScopedFeedBody extends StatelessWidget {
  const _ScopedFeedBody({
    required this.feed,
    required this.emptyMessage,
    required this.onRetry,
    required this.onOpen,
  });

  final CrewFeedState feed;
  final String emptyMessage;
  final VoidCallback onRetry;
  final ValueChanged<CrewActivity> onOpen;

  @override
  Widget build(BuildContext context) {
    if (feed.loading && !feed.loaded) return const _CrewSkeletonList();
    if (feed.error != null && !feed.loaded) {
      return ErrorState(onRetry: onRetry);
    }
    if (feed.items.isEmpty) {
      return _DashedEmptyCard(message: emptyMessage);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < feed.items.length; i++) ...[
          if (i > 0) const SizedBox(height: crewGap),
          CrewCard(
            activity: feed.items[i],
            onTap: () => onOpen(feed.items[i]),
          ),
        ],
        if (feed.loadingMore)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: MeetifyySpinner(size: 20)),
          ),
      ],
    );
  }
}

class _MyBucketSection extends StatelessWidget {
  const _MyBucketSection({
    required this.title,
    required this.count,
    required this.emptyMessage,
    required this.items,
    required this.onOpen,
    this.pulsingDot = false,
  });

  final String title;
  final int count;
  final String emptyMessage;
  final List<CrewActivity> items;
  final ValueChanged<CrewActivity> onOpen;
  final bool pulsingDot;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (pulsingDot) ...[
              const _PulsingBlueDot(),
              const SizedBox(width: 8),
            ],
            Text(
              title,
              style: MeetifyyFonts.interStyle(
                size: 16.5,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colors.bgSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$count',
                style: MeetifyyFonts.interStyle(
                  size: 12.5,
                  weight: FontWeight.w600,
                  color: colors.textMuted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: crewGap),
        if (items.isEmpty)
          _DashedEmptyCard(message: emptyMessage, kind: _EmptyKind.card)
        else
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) const SizedBox(height: crewGap),
            CrewCard(activity: items[i], onTap: () => onOpen(items[i])),
          ],
      ],
    );
  }
}

class _PulsingBlueDot extends StatefulWidget {
  const _PulsingBlueDot();

  @override
  State<_PulsingBlueDot> createState() => _PulsingBlueDotState();
}

class _PulsingBlueDotState extends State<_PulsingBlueDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disable) {
      _ctrl.stop();
      _ctrl.value = 0;
    } else if (!_ctrl.isAnimating) {
      unawaited(_ctrl.repeat(reverse: true));
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: const Color(0xFF3B82F6)
              .withValues(alpha: 0.45 + 0.55 * _ctrl.value),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _CrewSkeletonList extends StatelessWidget {
  const _CrewSkeletonList();

  @override
  Widget build(BuildContext context) => const Column(
        children: [
          CrewCardSkeleton(),
          SizedBox(height: crewGap),
          CrewCardSkeleton(),
          SizedBox(height: crewGap),
          CrewCardSkeleton(),
        ],
      );
}

/// Which of the website's empty boxes (FindYourCrewPage.module.css at phone
/// width) a list shows.
enum _EmptyKind {
  /// `.subEmptyFull.subEmptyAll`: the All tab, under the Create card.
  all,

  /// `.subEmptyFull`: a tab of its own (College, 1-on-1, Saved).
  full,

  /// `.subEmptyCard`: a My Activities subsection.
  card,
}

/// An empty Crew list: a faint dashed box, as the website draws it (measured
/// on the I2208 in dark: fill 0.02 white, border 0.08 white, dashed 6 on 4
/// off). `--color-bg-secondary` and `--color-border-subtle` are not defined
/// in the web's styles, so its fallbacks are the colours.
class _DashedEmptyCard extends StatelessWidget {
  const _DashedEmptyCard({required this.message, this.kind = _EmptyKind.full});

  final String message;
  final _EmptyKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final viewport = MediaQuery.sizeOf(context).height;
    final card = kind == _EmptyKind.card;
    final radius = card ? 14.0 : 18.0;
    final border = CssDashedBorder(
      color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : const Color.fromRGBO(0, 0, 0, 0.1),
      radius: radius,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final inset = border.drawnWidth;
    final minHeight = switch (kind) {
      _EmptyKind.all => math.max(160.0, viewport - 485),
      _EmptyKind.full => viewport - 250,
      _EmptyKind.card => 90.0,
    };
    return CustomPaint(
      foregroundPainter: border,
      child: Container(
        width: double.infinity,
        constraints: BoxConstraints(minHeight: minHeight),
        padding: (card
                ? const EdgeInsets.symmetric(horizontal: 13.6, vertical: 16)
                : const EdgeInsets.symmetric(horizontal: 20, vertical: 32)) +
            EdgeInsets.all(inset),
        decoration: BoxDecoration(
          color: colors.isDark ? const Color.fromRGBO(255, 255, 255, 0.02) : const Color.fromRGBO(0, 0, 0, 0.02),
          borderRadius: BorderRadius.circular(radius),
        ),
        alignment: Alignment.center,
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: card ? 13.44 : 15.2,
            height: card ? null : 1.5,
            color: colors.textMuted,
          ),
        ),
      ),
    );
  }
}
