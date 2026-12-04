import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/widgets/floating_glass_card.dart';
import '../../communities/communities.dart';

/// Sorts joined communities for the Home strip (`communityMeta.js`
/// `sortCommunitiesForHome`): most recently active (`lastPostAt`) first,
/// preserving join order on ties, capped at [maxCount] (10).
List<CommunitySummary> sortCommunitiesForHome(
  List<CommunitySummary> list, {
  int maxCount = 10,
}) {
  final joined = [for (final c in list) if (c.isJoined) c];
  joined.sort((a, b) {
    final aTime = a.lastPostAt?.millisecondsSinceEpoch;
    final bTime = b.lastPostAt?.millisecondsSinceEpoch;
    if (aTime != null && bTime != null) {
      return bTime.compareTo(aTime);
    }
    if (aTime != null && bTime == null) return -1;
    if (aTime == null && bTime != null) return 1;
    return 0;
  });
  return joined.length <= maxCount ? joined : joined.sublist(0, maxCount);
}

/// `"Your communities"` horizontal strip on Home
/// (`features/feed/components/HomeCommunities.jsx` + `.module.css`).
class HomeCommunitiesStrip extends ConsumerStatefulWidget {
  const HomeCommunitiesStrip({super.key});

  @override
  ConsumerState<HomeCommunitiesStrip> createState() =>
      _HomeCommunitiesStripState();
}

class _HomeCommunitiesStripState extends ConsumerState<HomeCommunitiesStrip> {
  List<CommunitySummary>? _lastSource;
  List<CommunitySummary> _sortedItems = const [];

  List<CommunitySummary> _memoizedSort(List<CommunitySummary> source) {
    if (identical(source, _lastSource)) return _sortedItems;
    _lastSource = source;
    _sortedItems = sortCommunitiesForHome(source);
    return _sortedItems;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ref.read(sessionControllerProvider).user != null) {
        unawaited(ref.read(myCommunitiesProvider.notifier).prime());
      }
    });
  }

  void _openAllCommunities() {
    unawaited(
      context.openPage<void>(
        Routes.communities,
        effect: PageEffect.centre,
      ),
    );
  }

  void _openExploreCommunities() {
    unawaited(
      context.openPage<void>(
        '${Routes.communities}?tab=explore',
        effect: PageEffect.centre,
      ),
    );
  }

  void _openCommunity(String id) {
    unawaited(
      context.openPage<void>(
        Routes.community(id),
        effect: PageEffect.centre,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final card = _card(context);
    // The feed's 8 px gap belongs to the box (the web's flex `gap`): when the
    // box is hidden, no gap is left behind. Home's padding used to stay, so a
    // failed load put 16 px above the first post.
    if (card == null) return const SizedBox.shrink();
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: card);
  }

  /// The box, or null when it is hidden (a failed load with nothing to show).
  Widget? _card(BuildContext context) {
    final state = ref.watch(myCommunitiesProvider);
    final colors = context.colors;
    final items = _memoizedSort(state.communities);

    if (state.error != null && items.isEmpty) {
      return null;
    }

    if ((state.loading || !state.hasFetched) && items.isEmpty) {
      return _CommunitiesCardShell(
        onSeeAll: _openAllCommunities,
        child: SizedBox(
          height: 70.81,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 9.7),
            child: Row(
              children: [
                for (var i = 0; i < 5; i++) ...[
                  if (i > 0) const SizedBox(width: 3.88),
                  SizedBox(
                    width: 62.08,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Skeleton(
                          width: 50.44,
                          height: 50.44,
                          radius: Radii.communityAvatar(50.44),
                        ),
                        const SizedBox(height: 5.82),
                        const Skeleton.text(width: 42, height: 9),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return Pressable(
        onTap: _openExploreCommunities,
        pressedScale: 0.99,
        semanticLabel: 'Find your communities',
        child: FloatingGlassCard(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 15.52,
              vertical: 13.19,
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.users,
                    size: 19.4,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(width: 11.64),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Find your communities',
                        style: MeetifyyFonts.interStyle(
                          size: 14.28,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Join a few and their posts show up here.',
                        style: MeetifyyFonts.interStyle(
                          size: 12.73,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                MeetifyyIcon(
                  MeetifyyIcons.chevronRight,
                  size: 17.46,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return _CommunitiesCardShell(
      onSeeAll: _openAllCommunities,
      clip: items.length * (62.08 + 3.88) + 2 * 9.7 > MediaQuery.sizeOf(context).width - 2 * 8,
      child: SizedBox(
        // 70.81 at the default font size, plus what the one-line name grows
        // by, so a larger font never clips it (D-099).
        height: 70.81 +
            MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 10.67, height: 1.25) -
            10.67 * 1.25,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 9.7),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 3.88),
          itemBuilder: (context, index) {
            final community = items[index];
            return Pressable(
              onTap: () => _openCommunity(community.id),
              pressedScale: 0.94,
              semanticLabel: community.name,
              child: SizedBox(
                width: 62.08,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CommunityAvatar(
                      community: community,
                      size: 50.44,
                    ),
                    const SizedBox(height: 5.82),
                    Text(
                      community.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: MeetifyyFonts.interStyle(
                        size: 10.67,
                        weight: FontWeight.w500,
                        height: 1.25,
                        color: colors.isDark
                            ? const Color(0xFFFFFFFF)
                            : colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CommunitiesCardShell extends StatelessWidget {
  const _CommunitiesCardShell({
    required this.onSeeAll,
    required this.child,
    this.clip = true,
  });

  /// Off when nothing in the card can scroll under its corners.
  final bool clip;

  final VoidCallback onSeeAll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return FloatingGlassCard(
      clipChild: clip,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11.64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 13.58),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Your communities',
                    style: MeetifyyFonts.interStyle(
                      size: 13.19,
                      weight: FontWeight.w600,
                      letterSpacingEm: -0.01,
                      color: colors.textMain,
                    ),
                  ),
                  Pressable(
                    onTap: onSeeAll,
                    semanticLabel: 'See all communities',
                    child: Text(
                      'See all',
                      style: MeetifyyFonts.interStyle(
                        size: 12.61,
                        weight: FontWeight.w600,
                        color: colors.primaryInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8.73),
            child,
          ],
        ),
      ),
    );
  }
}
