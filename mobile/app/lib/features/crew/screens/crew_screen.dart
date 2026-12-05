import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../shared/errors/load_failed_state.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../campus/campus.dart';
import '../application/crew_controller.dart';
import '../application/saved_activities_controller.dart';
import '../domain/crew_tabs.dart';
import '../widgets/create_activity_card.dart';
import '../widgets/crew_card.dart';
import '../widgets/crew_style.dart';
import '../../../core/network/offline_guard.dart';
import '../../../core/session/session_controller.dart';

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
  final PullToRefreshController _pullController = PullToRefreshController();
  CrewTab _tab = CrewTab.all;
  CrewAllView _allView = CrewAllView.sections;

  /// True for the frame where the tab changed by navigation (Campus's
  /// Activities card, the bottom nav), so the tab highlight doesn't animate.
  bool _tabFromRoute = false;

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
      _tabFromRoute = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _tabFromRoute = false);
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
    if (ref.read(offlineGuardProvider).refuseOffline()) {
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
    if (ref.read(offlineGuardProvider).refuseOffline()) {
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
    final effectiveTab = (collegeName == null && _tab == CrewTab.college) ? CrewTab.all : _tab;
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final verified = user?.isVerified == true;
    final topBoxHeight = CrewTopBox.heightFor(context);

    return CrewAccent(
      child: ColoredBox(
        color: CampusPalette.page(colors),
        child: AppPullToRefresh(
          ringDisc: true,
          controller: _pullController,
          topOffset: topBoxHeight,
          onRefresh: _onRefresh,
          child: Stack(
            children: [
              Positioned.fill(
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    CrewSpace.gutter,
                    topBoxHeight + CrewSpace.gutter,
                    CrewSpace.gutter,
                    bottomPad + 28,
                  ),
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
                    // Spread, not nested: each card is its own lazily built
                    // list child (own repaint layer), so long paged feeds
                    // build and lay out only what is on screen.
                    ..._buildTabBody(context, tab: effectiveTab, collegeName: collegeName, discover: discover),
                  ],
                ),
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                // Stays put while a pull brings the page down.
                child: AnimatedBuilder(
                  animation: _pullController.pullDistance,
                  builder: (_, child) => Transform.translate(
                    offset: Offset(0, -_pullController.pullDistance.value),
                    child: child,
                  ),
                  child: CrewTopBox(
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
                      animate: !_tabFromRoute,
                      items: tabs,
                      selected: effectiveTab,
                      label: (t) => t.label(collegeName: collegeName),
                      onSelect: _selectTab,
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

  List<Widget> _buildTabBody(
    BuildContext context, {
    required CrewTab tab,
    required String? collegeName,
    required CrewDiscoverState discover,
  }) {
    switch (tab) {
      case CrewTab.all:
        if (_allView == CrewAllView.forYou) {
          final forYou = ref.watch(crewScopedFeedProvider('for_you'));
          return [
            _ForYouHeader(onBack: () => setState(() => _allView = CrewAllView.sections)),
            const SizedBox(height: CrewSpace.titleToList),
            ..._feedChildren(forYou, emptyMessage: 'Nothing to recommend just yet.', onRetry: ref.read(crewScopedFeedProvider('for_you').notifier).refresh, onOpen: _openDetail),
          ];
        }
        if (discover.loading && !discover.loaded) return const [_CrewSkeletonList()];
        if (discover.error != null && !discover.loaded) {
          return [LoadFailed(error: discover.error, offlineMessage: _offlineMessage, onRetry: ref.read(crewDiscoverProvider.notifier).refresh)];
        }
        final data = discover.data;
        // Sections hold a handful of cards each: one child per section.
        if (data.isEmpty) {
          return const [CampusEmptyCard(boxed: false, icon: MeetifyyIcons.activity, text: 'No activities yet.')];
        }
        return [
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
          ];

      case CrewTab.college:
        return _feedChildren(
          ref.watch(crewScopedFeedProvider('college')),
          emptyMessage: 'No activities yet.',
          onRetry: ref.read(crewScopedFeedProvider('college').notifier).refresh,
          onOpen: _openDetail,
        );

      case CrewTab.oneOnOne:
        return _feedChildren(
          ref.watch(crewScopedFeedProvider('one_on_one')),
          emptyMessage: 'No activities yet.',
          onRetry: ref.read(crewScopedFeedProvider('one_on_one').notifier).refresh,
          onOpen: _openDetail,
        );

      case CrewTab.myActivities:
        final mine = ref.watch(myActivitiesProvider);
        if (mine.loading && !mine.loaded) return const [_CrewSkeletonList()];
        if (mine.error != null && !mine.loaded) {
          return [LoadFailed(error: mine.error, offlineMessage: _offlineMessage, onRetry: ref.read(myActivitiesProvider.notifier).refresh)];
        }
        final buckets = partitionCrewMyActivities(mine.items);
        return [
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
        ];

      case CrewTab.saved:
        final savedFeed = ref.watch(savedActivitiesFeedProvider);
        final savedIds = ref.watch(savedActivitiesProvider);
        if (savedFeed.loading && !savedFeed.loaded && savedIds.isEmpty) return const [_CrewSkeletonList()];
        final items = ref.read(savedActivitiesFeedProvider.notifier).mergedWithLocalSaved();
        // A failed load with nothing to show is not "nothing saved".
        if (items.isEmpty && savedFeed.error != null && !savedFeed.loaded) {
          return [LoadFailed(error: savedFeed.error, offlineMessage: _offlineMessage, onRetry: ref.read(savedActivitiesFeedProvider.notifier).refresh)];
        }
        if (items.isEmpty) {
          return const [
            _Section(
              title: 'Saved',
              count: 0,
              emptyMessage: 'Nothing saved yet. Bookmark an activity to find it here.',
              emptyIcon: MeetifyyIcons.bookmark,
              items: [],
              onOpen: _noop,
            ),
          ];
        }
        // Paged: title, then each card as its own list child.
        return [
          Padding(
            padding: const EdgeInsets.only(bottom: CrewSpace.titleToList),
            child: CampusSectionTitle(title: 'Saved', count: items.length),
          ),
          ..._cardChildren(items, _openDetail, loadingMore: savedFeed.loadingMore),
        ];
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
            CampusEmptyCard(boxed: false, icon: emptyIcon, text: emptyMessage!)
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



void _noop(CrewActivity _) {}

const _offlineMessage = 'Activities will load when you are back online.';


/// A paged feed as list children: skeleton, error, empty, or one child per
/// card (each lazily built with its own repaint layer) plus the spinner.
List<Widget> _feedChildren(
  CrewFeedState feed, {
  required String emptyMessage,
  required Future<void> Function()? onRetry,
  required ValueChanged<CrewActivity> onOpen,
}) {
  if (feed.loading && !feed.loaded) return const [_CrewSkeletonList()];
  if (feed.error != null && !feed.loaded && onRetry != null) return [LoadFailed(error: feed.error, offlineMessage: _offlineMessage, onRetry: onRetry)];
  if (feed.items.isEmpty) return [CampusEmptyCard(boxed: false, icon: MeetifyyIcons.activity, text: emptyMessage)];
  return _cardChildren(feed.items, onOpen, loadingMore: feed.loadingMore);
}

List<Widget> _cardChildren(List<CrewActivity> items, ValueChanged<CrewActivity> onOpen, {bool loadingMore = false}) => [
      for (var i = 0; i < items.length; i++)
        Padding(
          key: ValueKey<String>('crew-card-${items[i].id}'),
          padding: EdgeInsets.only(top: i > 0 ? CrewSpace.item : 0),
          child: CrewCard(activity: items[i], onTap: () => onOpen(items[i])),
        ),
      // Own layer: the spinning arc doesn't repaint the cards around it.
      if (loadingMore) const RepaintBoundary(child: _MoreSpinner()),
    ];

class _ForYouHeader extends StatelessWidget {
  const _ForYouHeader({required this.onBack});

  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          CrewBoxButton(icon: MeetifyyIcons.chevronLeft, semanticLabel: 'Back to All sections', onTap: onBack),
          const SizedBox(width: 10),
          Text('For you', style: campusHeading(20, context.colors.textMain)),
        ],
      );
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
