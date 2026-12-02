import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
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
import '../../../core/system_ui/system_bars.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../../campus_events/campus_events.dart';
import '../../communities/communities.dart';
import '../application/affiliation_controller.dart';
import '../application/campus_hub_controller.dart';
import '../domain/campus_shuffle.dart';
import '../widgets/campus_banner.dart';
import '../widgets/campus_3d_icons.dart';
import '../widgets/campus_community_tile.dart';
import '../widgets/campus_skeleton.dart';
import '../widgets/campus_style.dart';
import '../widgets/join_flow.dart';

const int _minSuggestedUsers = 4;
const int _maxSuggestedUsers = 12;

/// Main Campus tab (`/campus`, `CampusPage.jsx`).
///
/// Renders:
/// - `CampusJoinFlow` when unaffiliated or when opened with `?verify=change`
/// - the verified Campus hub (redesign 2026-11-27): the yellow college block
///   with "You may know", four colour blocks (Events, Confessions,
///   Communities, Activities), then Up next, Communities and Activities.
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
  final ScrollController _scroll = ScrollController();
  final PullToRefreshController _pullController = PullToRefreshController();

  final ValueNotifier<double> _scrollOffset = ValueNotifier(0);

  /// Measured heights of the pinned college header and the scrollable
  /// "You may know" section inside the shared crimson top box.
  double? _measuredHeaderHeight;
  double? _measuredPeopleHeight;

  /// Heights measured earlier this session, by layout key (width, text
  /// scale, college name, rep badge). The first frame uses them, so the top
  /// box never opens at a guessed size and jumps a frame later (the flicker
  /// seen when Campus opened).
  static final Map<String, (double, double)> _heightCache = {};
  String _layoutKey = '';

  void _remember() {
    final h = _measuredHeaderHeight, p = _measuredPeopleHeight;
    if (h != null && p != null) _heightCache[_layoutKey] = (h, p);
  }

  void _onScroll() {
    final next = _scroll.hasClients ? math.max(0.0, _scroll.offset) : 0.0;
    if ((_scrollOffset.value - next).abs() > 0.1) {
      _scrollOffset.value = next;
    }
  }

  void _onHeaderHeight(double h) {
    if (h > 0 && (_measuredHeaderHeight == null || (_measuredHeaderHeight! - h).abs() > 0.5)) {
      setState(() => _measuredHeaderHeight = h);
      _remember();
    }
  }

  void _onPeopleHeight(double h) {
    if (h > 0 && (_measuredPeopleHeight == null || (_measuredPeopleHeight! - h).abs() > 0.5)) {
      setState(() => _measuredPeopleHeight = h);
      _remember();
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _scrollOffset.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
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
    final user = ref.watch(sessionControllerProvider.select((s) => s.user));
    final aff = ref.watch(campusAffiliationProvider);
    final colors = context.colors;
    final hub = ref.watch(campusHubProvider);
    final online = ref.watch(onlineProvider);
    final upcomingEvents = ref.watch(campusEventsProvider(CampusEventScope.upcoming));
    final collegeName = aff.collegeNameFor(user) ?? 'Campus';
    final isCampusRep = user?.isCampusRep ?? false;
    final padding = MediaQuery.paddingOf(context);

    final suggestedUsers = partialCampusShuffle(
      hub.users,
      _maxSuggestedUsers,
      makeCampusRng(campusSessionShuffleSeed),
    ).take(_maxSuggestedUsers).toList(growable: false);

    final shownCommunities = partialCampusShuffle(
      hub.communities,
      _shownCommunities,
      makeCampusRng(campusSessionShuffleSeed),
    ).take(_shownCommunities).toList(growable: false);

    final hasUpcoming = upcomingEvents.events.isNotEmpty;
    final hasAnyContent = suggestedUsers.isNotEmpty || hub.communities.isNotEmpty || hasUpcoming || hub.activities.isNotEmpty;

    if (!online && !hasAnyContent && !hub.loadingUsers && !hub.loadingCommunities) {
      return const OfflineScreen(message: 'Campus will load when you are back online.');
    }

    void open(String route) => unawaited(context.openPage<void>(route, effect: PageEffect.none));

    // Exact initial estimates for frame 0 (updated automatically if text wraps
    // or font scale changes).
    final scaler = MediaQuery.textScalerOf(context);
    _layoutKey = '${MediaQuery.sizeOf(context).width}|${scaler.scale(100)}|$collegeName|$isCampusRep|${padding.top}';
    final cached = _heightCache[_layoutKey];
    // Exact for a one-line college name: 12 + the 44 px create button + 14.
    final headerHeight = _measuredHeaderHeight ?? cached?.$1 ?? (padding.top + 68.0);
    final nameGrowth = MeetifyyFonts.scaledLine(scaler, size: 12, height: 1.2) - 12 * 1.2;
    final peopleHeight = _measuredPeopleHeight ?? cached?.$2 ?? (152.0 + nameGrowth);

    final topBoxMotion = _scrollOffset;

    // The page sets the navigation bar's icons (it sits over the page); the
    // crimson header below claims the status bar with light icons.
    return SystemBarsRegion(
      child: ColoredBox(
        color: CampusPalette.page(colors),
        child: AppPullToRefresh(
          ringBackdrop: CampusPalette.pullBackdrop,
          ringTrack: CampusPalette.pullTrack,
          // Only the ring comes down; the page and its red stay put.
          moveContent: false,
          controller: _pullController,
          topOffset: headerHeight,
          onRefresh: () async {
            await Future.wait([
              ref.read(campusHubProvider.notifier).refresh(),
              ref.read(campusEventsProvider(CampusEventScope.upcoming).notifier).refresh(),
            ]);
          },
          child: Stack(
            children: [
              // Layer 0: Seamless edge-free fuzzy crimson-red top aura that sits
              // directly on PageGradient behind "You may know" and scrolls up
              // cleanly with the list so it never collides with Layer 2's
              // feathered pinned backdrop (zero horizontal interference bands).
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedBuilder(
                  animation: topBoxMotion,
                  builder: (_, _) {
                    final scroll = _scrollOffset.value;
                    final auraHeight = headerHeight + peopleHeight + 40.0;
                    // The red stays still (the pinned bar paints the same
                    // glow over it, so the header's shade never shifts). A
                    // page-coloured curtain with a soft top edge scrolls up
                    // with the list instead, so the red still recedes.
                    const feather = 90.0;
                    final curtainTop = math.max(
                      headerHeight - feather * 0.5,
                      auraHeight - feather - scroll,
                    );
                    return IgnorePointer(
                      child: SizedBox(
                        height: auraHeight,
                        child: Stack(
                          clipBehavior: Clip.hardEdge,
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: CampusTopGlowPainter(
                                    isDark: colors.isDark,
                                    glowHeight: auraHeight,
                                  ),
                                ),
                              ),
                            ),
                            Positioned(
                              top: curtainTop,
                              left: 0,
                              right: 0,
                              height: auraHeight,
                              child: RepaintBoundary(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: [0.0, (feather / auraHeight).clamp(0.0, 1.0), 1.0],
                                      colors: [
                                        CampusPalette.page(colors).withValues(alpha: 0),
                                        CampusPalette.page(colors),
                                        CampusPalette.page(colors),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),

              // Layer 1: Scrollable list ("You may know" sits transparently over
              // Layer 0 so vertical & horizontal gestures work natively; cards
              // below glide smoothly behind Layer 2's rounded bottom corners).
              Positioned.fill(
                child: ListView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.only(top: headerHeight, bottom: padding.bottom + 28),
                  children: [
                    _MeasureHeight(
                      onHeight: _onPeopleHeight,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
                        child: _PeopleRow(
                          people: suggestedUsers,
                          // Not fetched yet counts as loading, so the row never
                          // flashes its empty state before the first load.
                          loading: hub.loadingUsers || !hub.hasLoaded,
                          onOpenDirectory: () => open(Routes.campusDirectory),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SizedBox(height: 12),
                          _HubGrid(
                            upcomingCount: upcomingEvents.events.length,
                            communityCount: hub.communities.length,
                            activityCount: hub.activities.length,
                            onEvents: () => open(Routes.campusEvents),
                            onConfessions: () => open(Routes.confessions),
                            onCommunities: () => open(Routes.campusCommunities),
                            onActivities: () => context.go('${Routes.crew}?tab=college'),
                          ),
                          // The same 10 px the four tiles keep between them.
                          const SizedBox(height: 10),

                          CampusSectionTitle(
                            title: 'Up next',
                            onSeeAll: hasUpcoming ? () => open(Routes.campusEvents) : null,
                            seeAllLabel: 'See all campus events',
                          ),
                          const SizedBox(height: 12),
                          CampusEventSection(
                            scope: CampusEventScope.upcoming,
                            showHeader: false,
                            emptyText: 'No events yet.',
                            canManage: isCampusRep,
                          ),
                          const SizedBox(height: 26),

                          CampusSectionTitle(
                            title: 'Communities',
                            count: hub.communities.length,
                            onSeeAll: hub.communities.isNotEmpty ? () => open(Routes.campusCommunities) : null,
                            seeAllLabel: 'See all campus communities',
                          ),
                          const SizedBox(height: 12),
                          if (hub.communities.isEmpty && hub.loadingCommunities)
                            const Padding(
                              padding: EdgeInsets.only(bottom: 10),
                              child: CampusRowSkeletonList(count: 2),
                            )
                          else
                            for (final comm in shownCommunities) ...[
                              CampusCommunityTile(community: comm),
                              const SizedBox(height: 10),
                            ],
                          _StartCommunityButton(onTap: () => unawaited(_openCreateCommunity())),
                          const SizedBox(height: 26),

                          CampusSectionTitle(
                            title: 'Activities',
                            count: hub.activities.length,
                            onSeeAll: hub.activities.isNotEmpty ? () => context.go('${Routes.crew}?tab=college') : null,
                            seeAllLabel: 'See all campus activities',
                          ),
                          const SizedBox(height: 12),
                          if (hub.loadingActivities && hub.activities.isEmpty)
                            const CampusRowSkeletonList(count: 2)
                          else if (hub.activities.isEmpty)
                            CampusEmptyCard(
                              boxed: false,
                              icon: MeetifyyIcons.heroBoltSolid,
                              text: online ? 'No activities yet.' : "You're offline. Activities will load when you're back online.",
                            )
                          else
                            for (var i = 0; i < hub.activities.length; i++) ...[
                              if (i > 0) const SizedBox(height: 10),
                              _ActivityTile(
                                activity: hub.activities[i],
                                accent: CampusPalette.cycle(i + 1),
                                onTap: () => unawaited(context.openPage<void>(Routes.activity(hub.activities[i].id))),
                              ),
                            ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Layer 2: Pinned college bar. At rest (scroll == 0) its backdrop
              // is transparent so Layer 0 paints one unbroken fuzzy red aura; as
              // the page scrolls, a softly feathered crimson-over-page scrim
              // fades in so cards glide beneath the header with zero sharp edge.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: AnimatedBuilder(
                  animation: topBoxMotion,
                  // Own layer: the glow under it repaints while it fades
                  // and shrinks; the title and + button don't.
                  child: RepaintBoundary(
                    child: _MeasureHeight(
                    onHeight: _onHeaderHeight,
                    child: SystemBarsRegion(
                      dark: true,
                      child: CampusBannerHeader(
                        collegeName: collegeName,
                        isCampusRep: isCampusRep,
                        createButtonKey: _createBtnKey,
                        transparent: true,
                        onCreatePressed: () => unawaited(_openCreateMenu(isCampusRep)),
                      ),
                    ),
                  ),
                  ),
                  builder: (_, headerChild) {
                    final scroll = _scrollOffset.value;
                    // Smooth cosine crossfade into the pinned feathered scrim
                    // over the first 64 px of scroll, with a generous 56 px
                    // feather below the header so scrolled cards dissolve
                    // softly with zero horizontal banding.
                    final rawT = (scroll / 64.0).clamp(0.0, 1.0);
                    final pinnedFade = 0.5 - 0.5 * math.cos(math.pi * rawT);
                    final scrimBase = CampusPalette.page(colors);
                    // The red tail below the pinned bar shrinks from 110 px to
                    // 40 px (cosine-eased) as "You may know" scrolls away, so
                    // with only the college name left the red stays short.
                    final shrinkT = (scroll / math.max(1.0, peopleHeight)).clamp(0.0, 1.0);
                    final shrinkEase = 0.5 - 0.5 * math.cos(math.pi * shrinkT);
                    final tail = 110.0 - (110.0 - 40.0) * shrinkEase;
                    final pinnedHeight = headerHeight + tail;
                    return SizedBox(
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          if (pinnedFade > 0.005)
                            Positioned(
                              top: 0,
                              left: 0,
                              right: 0,
                              height: pinnedHeight,
                              child: IgnorePointer(
                                // Faded through paint alpha, not an Opacity
                                // layer (an offscreen pass every frame).
                                child: RepaintBoundary(
                                  child: CustomPaint(
                                    painter: CampusTopGlowPainter(
                                      isDark: colors.isDark,
                                      scrimColor: scrimBase,
                                      scrimOpacity: 1.0,
                                      scrimSolidEnd: headerHeight / pinnedHeight,
                                      opacity: pinnedFade,
                                      // The still red's exact copy, revealed
                                      // through the bar's fade profile.
                                      glowHeight: headerHeight + peopleHeight + 40.0,
                                      maskGlowToScrim: true,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          headerChild!,
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

const int _shownCommunities = 2;

/// Reports a child's laid-out height after layout when it changes.
class _MeasureHeight extends SingleChildRenderObjectWidget {
  const _MeasureHeight({required this.onHeight, required super.child});

  final ValueChanged<double> onHeight;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderMeasureHeight(onHeight);

  @override
  void updateRenderObject(BuildContext context, _RenderMeasureHeight renderObject) {
    renderObject.onHeight = onHeight;
  }
}

class _RenderMeasureHeight extends RenderProxyBox {
  _RenderMeasureHeight(this.onHeight);

  ValueChanged<double> onHeight;
  double? _lastHeight;

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if (_lastHeight == null || (_lastHeight! - h).abs() > 0.5) {
      _lastHeight = h;
      WidgetsBinding.instance.addPostFrameCallback((_) => onHeight(h));
    }
  }
}

/// "You may know" inside the crimson top box: round faces with first names.
class _PeopleRow extends StatelessWidget {
  const _PeopleRow({required this.people, required this.loading, required this.onOpenDirectory});

  final List<CampusUserItem> people;
  final bool loading;
  final VoidCallback onOpenDirectory;

  static const double _face = 60;
  static const double _ringStroke = 2.2;
  static const double _ringGap = 2.4;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final nameGrowth = MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 12, height: 1.2) - 12 * 1.2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text('You may know', style: campusHeading(15.5, const Color(0xFFFFFFFF))),
            const Spacer(),
            Pressable(
              onTap: onOpenDirectory,
              semanticLabel: 'View directory',
              pressedScale: 0.95,
              child: SizedBox(
                height: 32,
                child: Container(
                  decoration: CampusPalette.darkButtonDecoration(colors),
                  padding: const EdgeInsets.only(left: 13, right: 9),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Directory',
                        style: MeetifyyFonts.interStyle(
                          size: 12.6,
                          weight: FontWeight.w700,
                          color: CampusPalette.onDarkButton,
                        ),
                      ),
                      const SizedBox(width: 2),
                      const MeetifyyIcon(
                        MeetifyyIcons.chevronRight,
                        size: 14,
                        color: CampusPalette.onDarkButtonMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // Every state (skeletons, faces, empty) is the same height, so the
        // top box never changes size as the directory arrives.
        if (people.isEmpty && !loading)
          SizedBox(
            height: _face + 22 + nameGrowth,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'No suggestions available.',
                style: MeetifyyFonts.interStyle(size: 14, color: colors.textMuted),
              ),
            ),
          )
        else
          SizedBox(
            height: _face + 22 + nameGrowth,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              itemCount: people.isEmpty ? _minSuggestedUsers : people.length,
              separatorBuilder: (_, _) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                if (people.isEmpty) {
                  return const Column(
                    children: [
                      Skeleton.circle(size: _face),
                      SizedBox(height: 6),
                      Skeleton.text(width: 44, height: 11),
                    ],
                  );
                }
                final person = people[index];
                final first = person.shownName.trim().split(RegExp(r'\s+')).first;
                return Pressable(
                  onTap: () => unawaited(context.openPage<void>(Routes.userProfile(person.username))),
                  pressedScale: 0.94,
                  semanticLabel: person.shownName,
                  child: SizedBox(
                    width: _face + 4,
                    child: Column(
                      children: [
                        // Gradient ring, then a clear gap so the glow shows
                        // between ring and face (story-ring style).
                        CustomPaint(
                          painter: _RingPainter(CampusPalette.ringOnCrimson(index), stroke: _ringStroke),
                          child: Padding(
                            padding: const EdgeInsets.all(_ringStroke + _ringGap),
                            child: UserAvatar(
                              avatar: person.avatar,
                              size: _face - 2 * (_ringStroke + _ringGap),
                              name: person.shownName,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          first,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            weight: FontWeight.w600,
                            height: 1.2,
                            // Black in light mode (the red fades to white
                            // under the names); white in dark, where it fades
                            // to black.
                            color: colors.isDark ? const Color(0xFFFFFFFF) : CampusPalette.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

/// A gradient circle outline drawn inside its box (stroke centred inset).
class _RingPainter extends CustomPainter {
  const _RingPainter(this.gradient, {required this.stroke});

  final Gradient gradient;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawCircle(
      rect.center,
      size.shortestSide / 2 - stroke / 2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..isAntiAlias = true
        ..shader = gradient.createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.gradient != gradient || old.stroke != stroke;
}

/// Four colour blocks, one per place on campus.
class _HubGrid extends StatelessWidget {
  const _HubGrid({
    required this.upcomingCount,
    required this.communityCount,
    required this.activityCount,
    required this.onEvents,
    required this.onConfessions,
    required this.onCommunities,
    required this.onActivities,
  });

  final int upcomingCount;
  final int communityCount;
  final int activityCount;
  final VoidCallback onEvents;
  final VoidCallback onConfessions;
  final VoidCallback onCommunities;
  final VoidCallback onActivities;

  @override
  Widget build(BuildContext context) {
    String count(int n, String one, String many, String none) =>
        n == 0 ? none : (n == 1 ? '1 $one' : '$n $many');
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: _HubTile(
                color: CampusPalette.blue,
                icon: Campus3DKind.ticket,
                title: 'Events',
                subtitle: count(upcomingCount, 'upcoming', 'upcoming', "See what's on"),
                onTap: onEvents,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _HubTile(
                color: CampusPalette.pink,
                icon: Campus3DKind.bubble,
                title: 'Confessions',
                subtitle: 'Say it anonymously',
                onTap: onConfessions,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _HubTile(
                color: CampusPalette.lime,
                icon: Campus3DKind.people,
                title: 'Communities',
                subtitle: count(communityCount, 'group', 'groups', 'Start the first'),
                onTap: onCommunities,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _HubTile(
                color: CampusPalette.violet,
                icon: Campus3DKind.bolt,
                title: 'Activities',
                subtitle: count(activityCount, 'open', 'open', 'Plan something'),
                onTap: onActivities,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _HubTile extends StatelessWidget {
  const _HubTile({
    required this.color,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Color color;
  final Campus3DKind icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.97,
      semanticLabel: title,
      // No child clip: the tint draws its own rounded shape and nothing in
      // the tile overflows.
      child: FloatingGlassCard(
        clipChild: false,
        child: CustomPaint(
          painter: CampusTileTintPainter(color: color, isDark: colors.isDark),
          child: Container(
          constraints: const BoxConstraints(minHeight: 126),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(Radii.postCard),
            border: Border.all(
              // Neutral hairline, as on the app's other cards.
              color: colors.isDark ? const Color(0x1AFFFFFF) : const Color(0x1F000000),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Campus3DIcon(icon, size: 52),
              const SizedBox(height: 12),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(title, maxLines: 1, style: campusHeading(17, colors.textMain)),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MeetifyyFonts.interStyle(size: 12.5, weight: FontWeight.w500, color: colors.textMuted),
              ),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

class _StartCommunityButton extends StatelessWidget {
  const _StartCommunityButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final accent = CampusPalette.accent(colors);
    // No background: a dotted pill outline, icon and label in the blue accent.
    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      semanticLabel: 'Create a campus community',
      child: CustomPaint(
        painter: _DottedPillPainter(color: accent),
        child: SizedBox(
          height: 48,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              MeetifyyIcon(MeetifyyIcons.plus, size: 17, color: accent),
              const SizedBox(width: 8),
              Text(
                'Start a campus community',
                style: MeetifyyFonts.interStyle(size: 14, weight: FontWeight.w700, color: accent),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A dotted (round-capped short dash) pill outline, evenly spaced all the way
/// round so the dots never bunch up where the path closes.
class _DottedPillPainter extends CustomPainter {
  const _DottedPillPainter({required this.color});

  final Color color;

  static const double _stroke = 1.6;
  static const double _dash = 0.01; // round caps turn this into a dot
  static const double _gap = 5.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(_stroke / 2);
    final path = Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.round;
    for (final metric in path.computeMetrics()) {
      final count = (metric.length / (_dash + _gap)).floor();
      final step = metric.length / count;
      for (var i = 0; i < count; i++) {
        final d = i * step;
        canvas.drawPath(metric.extractPath(d, d + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DottedPillPainter old) => old.color != color;
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.activity, required this.accent, required this.onTap});

  final CampusActivityPreview activity;
  final Color accent;
  final VoidCallback onTap;

  String _metaLine() {
    final parts = <String>[
      if (activity.location != null && activity.location!.isNotEmpty) activity.location!,
      if (activity.participantsCount > 0)
        activity.maxParticipants != null
            ? '${activity.participantsCount}/${activity.maxParticipants} going'
            : '${activity.participantsCount} going',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final meta = _metaLine();
    final type = activity.type;
    final initial = (type != null && type.isNotEmpty ? type : activity.title).trim().characters.first.toUpperCase();
    return Pressable(
      onTap: onTap,
      pressedScale: 0.985,
      semanticLabel: activity.title,
      child: FloatingGlassCard(
        child: Padding(
          padding: const EdgeInsets.all(11),
          child: Row(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: colors.isDark ? 0.18 : 0.22),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: accent.withValues(alpha: colors.isDark ? 0.28 : 0.35)),
                ),
                alignment: Alignment.center,
                child: Text(
                  initial,
                  style: campusHeading(21, colors.isDark ? accent : CampusPalette.ink),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (type != null && type.isNotEmpty)
                      Text(
                        type.toUpperCase(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 10.5,
                          weight: FontWeight.w700,
                          letterSpacingEm: 0.08,
                          color: colors.textMuted,
                        ),
                      ),
                    Text(
                      activity.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MeetifyyFonts.interStyle(size: 15.5, weight: FontWeight.w700, color: colors.textMain),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(size: 13, color: colors.textMuted),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: CampusPalette.accentSoft(colors), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: MeetifyyIcon(MeetifyyIcons.chevronRight, size: 16, color: CampusPalette.accent(colors)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
