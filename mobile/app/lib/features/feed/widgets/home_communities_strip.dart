import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../communities/communities.dart';

/// Sorts joined communities for the Home strip (`communityMeta.js`
/// `sortCommunitiesForHome`): most recently active (`lastPostAt`) first,
/// tie-broken by `memberCount` descending, capped at [maxCount] (10).
List<CommunitySummary> sortCommunitiesForHome(
  List<CommunitySummary> list, {
  int maxCount = 10,
}) {
  final joined = [for (final c in list) if (c.isJoined) c];
  joined.sort((a, b) {
    final aTime = a.lastPostAt?.millisecondsSinceEpoch;
    final bTime = b.lastPostAt?.millisecondsSinceEpoch;
    if (aTime != null && bTime != null && aTime != bTime) {
      return bTime.compareTo(aTime);
    }
    if (aTime != null && bTime == null) return -1;
    if (aTime == null && bTime != null) return 1;
    return b.memberCount.compareTo(a.memberCount);
  });
  return joined.length <= maxCount ? joined : joined.sublist(0, maxCount);
}

/// `"Your communities"` horizontal strip on Home
/// (`features/feed/components/HomeCommunities.jsx` + `.module.css`).
///
/// Follows the 0.97-scaled reference measurements in
/// `mobile/docs/reference/home-and-posts.md` §1.4:
/// - Card: `borderRadius: 24`, `bgWhite`, `border: 1 px borderLight`
/// - Populated: `11.64 px 13.58 px` padding, `"Your communities"` (`12.61 px / w600`)
///   + `"See all"` (`12.61 px / w600 / primary`), horizontal strip of `65.95 px`-wide
///   tiles (`50.44 × 50.44` [CommunityAvatar] + `11.64 px / w500` name).
/// - Loading: 5 ghost tiles.
/// - Empty: `"Find your communities"` card (`377 × 68.18`).
class HomeCommunitiesStrip extends ConsumerStatefulWidget {
  const HomeCommunitiesStrip({super.key});

  @override
  ConsumerState<HomeCommunitiesStrip> createState() =>
      _HomeCommunitiesStripState();
}

class _HomeCommunitiesStripState extends ConsumerState<HomeCommunitiesStrip> {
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
    unawaited(context.openPage<void>(Routes.communities));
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
    final state = ref.watch(myCommunitiesProvider);
    final colors = context.colors;
    final items = sortCommunitiesForHome(state.communities);

    if (state.loading && items.isEmpty) {
      return _CommunitiesCardShell(
        onSeeAll: _openAllCommunities,
        child: SizedBox(
          height: 70.81,
          child: Row(
            children: [
              for (var i = 0; i < 5; i++) ...[
                if (i > 0) const SizedBox(width: 3.88),
                SizedBox(
                  width: 65.95,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Skeleton(
                        width: 50.44,
                        height: 50.44,
                        radius: Radii.communityAvatar(50.44),
                      ),
                      const SizedBox(height: 6),
                      const Skeleton.text(width: 42, height: 9),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return Pressable(
        onTap: _openAllCommunities,
        pressedScale: 0.99,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bgWhite,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: colors.borderLight),
            boxShadow: Shadows.sm(colors),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 13.58,
              vertical: 13.58,
            ),
            child: Row(
              children: [
                Container(
                  width: 38.8,
                  height: 38.8,
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(
                      alpha: colors.isDark ? 0.18 : 0.10,
                    ),
                    borderRadius: BorderRadius.circular(11.64),
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(
                    MeetifyyIcons.compass,
                    size: 19.4,
                    color: colors.primary,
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
                          size: 13.58,
                          weight: FontWeight.w600,
                          color: colors.textMain,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Join spaces from your campus',
                        style: MeetifyyFonts.interStyle(
                          size: 11.83,
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                MeetifyyIcon(
                  MeetifyyIcons.chevronRight,
                  size: 17.46,
                  color: colors.textLight,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return _CommunitiesCardShell(
      onSeeAll: _openAllCommunities,
      child: SizedBox(
        height: 70.81,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 3.88),
          itemBuilder: (context, index) {
            final community = items[index];
            return Pressable(
              onTap: () => _openCommunity(community.id),
              pressedScale: 0.96,
              semanticLabel: community.name,
              child: SizedBox(
                width: 65.95,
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
                        size: 11.64,
                        weight: FontWeight.w500,
                        height: 1.15,
                        color: colors.textMain,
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
  });

  final VoidCallback onSeeAll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bgWhite,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.borderLight),
        boxShadow: Shadows.sm(colors),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(13.58, 11.64, 13.58, 11.64),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Your communities',
                  style: MeetifyyFonts.interStyle(
                    size: 12.61,
                    weight: FontWeight.w600,
                    letterSpacingEm: -0.01,
                    color: colors.textMuted,
                  ),
                ),
                Pressable(
                  onTap: onSeeAll,
                  semanticLabel: 'See all communities',
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'See all',
                        style: MeetifyyFonts.interStyle(
                          size: 12.61,
                          weight: FontWeight.w600,
                          color: colors.primary,
                        ),
                      ),
                      const SizedBox(width: 2),
                      MeetifyyIcon(
                        MeetifyyIcons.chevronRight,
                        size: 13.58,
                        color: colors.primary,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8.73),
            child,
          ],
        ),
      ),
    );
  }
}
