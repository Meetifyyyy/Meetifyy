import 'dart:async';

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
import '../../campus/campus.dart';
import '../application/crew_controller.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../widgets/create_activity_card.dart';
import '../widgets/crew_card.dart';
import '../widgets/crew_style.dart';

/// `/crew` — Find Your Crew (redesign, 2026-11-27): the blue top box with
/// the title, search and filter tabs stays pinned; under it the Create and
/// Instant Match tiles, then the activity sections in the Campus style.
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
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final discover = ref.watch(crewDiscoverProvider);
    final collegeName = _resolveCollegeName(user, discover.data.collegeName);
    final tabs = CrewTab.visibleTabs(hasCollege: collegeName != null);
    final effectiveTab = (collegeName == null && _tab == CrewTab.college) ? CrewTab.all : _tab;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final verified = user?.isVerified == true;

    return CrewAccent(
      child: PageGradient(
        child: Column(
          children: [
            CrewTopBox(
              top: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Crew',
                      style: MeetifyyFonts.changaOneStyle(size: 32, height: 1.05, color: const Color(0xFFFFFFFF)),
                    ),
                  ),
                  CrewBoxButton(
                    icon: MeetifyyIcons.search,
                    semanticLabel: 'Search activities',
                    onTap: () => unawaited(context.openPage(Routes.crewSearch, effect: PageEffect.none)),
                  ),
                ],
              ),
              bottom: CrewTabPills<CrewTab>(
                items: tabs,
                selected: effectiveTab,
                label: (t) => t.label(collegeName: collegeName),
                onSelect: _selectTab,
              ),
            ),
            Expanded(
              child: AppPullToRefresh(
                onRefresh: _onRefresh,
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(CrewSpace.gutter, CrewSpace.gutter, CrewSpace.gutter, bottomPad + 28),
                  children: [
                    if (effectiveTab == CrewTab.all && _allView == CrewAllView.sections) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: CreateActivityCard(onCreateTap: _onCreateTap)),
                          if (verified) ...[
                            const SizedBox(width: CrewSpace.item),
                            const Expanded(child: InstantMatchTile()),
                          ],
                        ],
                      ),
                      const SizedBox(height: CrewSpace.section),
                    ],
                    _buildTabBody(context, tab: effectiveTab, collegeName: collegeName, discover: discover),
                  ],
                ),
              ),
            ),
          ],
        ),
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
        if (discover.loading && !discover.loaded) return const _CrewSkeletonList();
        if (discover.error != null && !discover.loaded) {
          return ErrorState(onRetry: () => unawaited(ref.read(crewDiscoverProvider.notifier).refresh()));
        }
        final data = discover.data;
        if (data.isEmpty) {
          return const CampusEmptyCard(icon: MeetifyyIcons.activity, text: 'No activities yet.');
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (data.forYou.items.isNotEmpty)
              _Section(
                title: 'For you',
                onSeeAll: data.forYou.hasMore ? _openForYouFull : null,
                items: data.forYou.items,
                onOpen: _openDetail,
              ),
            if (data.college.items.isNotEmpty)
              _Section(
                title: collegeName ?? 'Your college',
                onSeeAll: data.college.hasMore && collegeName != null ? () => _selectTab(CrewTab.college) : null,
                items: data.college.items,
                onOpen: _openDetail,
              ),
            if (data.oneOnOne.items.isNotEmpty)
              _Section(
                title: '1-on-1',
                onSeeAll: data.oneOnOne.hasMore ? () => _selectTab(CrewTab.oneOnOne) : null,
                items: data.oneOnOne.items,
                onOpen: _openDetail,
              ),
          ],
        );

      case CrewTab.college:
        return _ScopedFeedBody(
          feed: ref.watch(crewScopedFeedProvider('college')),
          emptyMessage: 'No activities yet.',
          onRetry: () => unawaited(ref.read(crewScopedFeedProvider('college').notifier).refresh()),
          onOpen: _openDetail,
        );

      case CrewTab.oneOnOne:
        return _ScopedFeedBody(
          feed: ref.watch(crewScopedFeedProvider('one_on_one')),
          emptyMessage: 'No activities yet.',
          onRetry: () => unawaited(ref.read(crewScopedFeedProvider('one_on_one').notifier).refresh()),
          onOpen: _openDetail,
        );

      case CrewTab.myActivities:
        final mine = ref.watch(myActivitiesProvider);
        if (mine.loading && !mine.loaded) return const _CrewSkeletonList();
        if (mine.error != null && !mine.loaded) {
          return ErrorState(onRetry: () => unawaited(ref.read(myActivitiesProvider.notifier).refresh()));
        }
        final buckets = partitionCrewMyActivities(mine.items);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Section(
              title: 'Happening now',
              live: true,
              count: buckets.ongoing.length,
              emptyMessage: 'Nothing happening right now.',
              items: buckets.ongoing,
              onOpen: _openDetail,
            ),
            _Section(
              title: 'Upcoming',
              count: buckets.upcoming.length,
              emptyMessage: 'No upcoming activities.',
              items: buckets.upcoming,
              onOpen: _openDetail,
            ),
            _Section(
              title: 'Past',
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
        if (savedFeed.loading && !savedFeed.loaded && savedIds.isEmpty) return const _CrewSkeletonList();
        final items = ref.read(savedActivitiesFeedProvider.notifier).mergedWithLocalSaved();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Section(
              title: 'Saved',
              count: items.length,
              emptyMessage: 'Nothing saved yet. Bookmark an activity to find it here.',
              emptyIcon: MeetifyyIcons.bookmark,
              items: items,
              onOpen: _openDetail,
            ),
            if (savedFeed.loadingMore) const _MoreSpinner(),
          ],
        );
    }
  }
}

/// A titled list of activity cards, with the section spacing under it.
class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.items,
    required this.onOpen,
    this.onSeeAll,
    this.count,
    this.emptyMessage,
    this.emptyIcon = MeetifyyIcons.activity,
    this.live = false,
  });

  final String title;
  final List<CrewActivity> items;
  final ValueChanged<CrewActivity> onOpen;
  final VoidCallback? onSeeAll;
  final int? count;
  final String? emptyMessage;
  final IconPathData emptyIcon;

  /// Marks the section with a pulsing dot while it has activities.
  final bool live;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: CrewSpace.section),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (live && items.isNotEmpty) ...[const _PulsingDot(), const SizedBox(width: 8)],
              Expanded(
                child: CampusSectionTitle(
                  title: title,
                  count: count,
                  onSeeAll: onSeeAll,
                  seeAllLabel: 'See all $title',
                ),
              ),
            ],
          ),
          const SizedBox(height: CrewSpace.titleToList),
          if (items.isEmpty && emptyMessage != null)
            CampusEmptyCard(icon: emptyIcon, text: emptyMessage!)
          else
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(height: CrewSpace.item),
              CrewCard(activity: items[i], onTap: () => onOpen(items[i])),
            ],
        ],
      ),
    );
  }
}

class _ForYouFullView extends StatelessWidget {
  const _ForYouFullView({required this.feed, required this.onBack, required this.onOpen});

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
            CampusCircleButton(icon: MeetifyyIcons.chevronLeft, semanticLabel: 'Back to All sections', size: 38, onTap: onBack),
            const SizedBox(width: 10),
            Text('For you', style: campusHeading(22, colors.textMain)),
          ],
        ),
        const SizedBox(height: CrewSpace.titleToList),
        if (feed.loading && !feed.loaded)
          const _CrewSkeletonList()
        else if (feed.items.isEmpty)
          const CampusEmptyCard(icon: MeetifyyIcons.activity, text: 'Nothing to recommend just yet.')
        else ...[
          for (var i = 0; i < feed.items.length; i++) ...[
            if (i > 0) const SizedBox(height: CrewSpace.item),
            CrewCard(activity: feed.items[i], onTap: () => onOpen(feed.items[i])),
          ],
          if (feed.loadingMore) const _MoreSpinner(),
        ],
      ],
    );
  }
}

class _ScopedFeedBody extends StatelessWidget {
  const _ScopedFeedBody({required this.feed, required this.emptyMessage, required this.onRetry, required this.onOpen});

  final CrewFeedState feed;
  final String emptyMessage;
  final VoidCallback onRetry;
  final ValueChanged<CrewActivity> onOpen;

  @override
  Widget build(BuildContext context) {
    if (feed.loading && !feed.loaded) return const _CrewSkeletonList();
    if (feed.error != null && !feed.loaded) return ErrorState(onRetry: onRetry);
    if (feed.items.isEmpty) return CampusEmptyCard(icon: MeetifyyIcons.activity, text: emptyMessage);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < feed.items.length; i++) ...[
          if (i > 0) const SizedBox(height: CrewSpace.item),
          CrewCard(activity: feed.items[i], onTap: () => onOpen(feed.items[i])),
        ],
        if (feed.loadingMore) const _MoreSpinner(),
      ],
    );
  }
}

class _MoreSpinner extends StatelessWidget {
  const _MoreSpinner();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: MeetifyySpinner(size: 20)),
      );
}

/// A green dot that breathes, for "Happening now".
class _PulsingDot extends StatefulWidget {
  const _PulsingDot();

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disable = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (disable) {
      _ctrl.stop();
      _ctrl.value = 1;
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
  Widget build(BuildContext context) => FadeTransition(
        opacity: Tween<double>(begin: 0.45, end: 1).animate(_ctrl),
        child: Container(
          width: 9,
          height: 9,
          decoration: const BoxDecoration(color: Color(0xFF22C55E), shape: BoxShape.circle),
        ),
      );
}

class _CrewSkeletonList extends StatelessWidget {
  const _CrewSkeletonList();

  @override
  Widget build(BuildContext context) => const Column(
        children: [
          CrewCardSkeleton(),
          SizedBox(height: CrewSpace.item),
          CrewCardSkeleton(),
          SizedBox(height: CrewSpace.item),
          CrewCardSkeleton(),
        ],
      );
}
