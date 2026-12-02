import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/network/connectivity.dart';
import '../../communities/communities.dart';
import '../application/campus_communities_controller.dart';
import '../application/campus_hub_controller.dart';
import '../widgets/affiliation_gate.dart';
import '../widgets/campus_3d_icons.dart';
import '../widgets/campus_banner.dart';
import '../widgets/campus_community_tile.dart';
import '../widgets/campus_skeleton.dart';
import '../widgets/campus_style.dart';

/// Searchable Campus Communities directory (`/campus/communities`,
/// `CampusCommunitiesPage.jsx`).
class CampusCommunitiesScreen extends ConsumerStatefulWidget {
  const CampusCommunitiesScreen({super.key});

  @override
  ConsumerState<CampusCommunitiesScreen> createState() =>
      _CampusCommunitiesScreenState();
}

class _CampusCommunitiesScreenState
    extends ConsumerState<CampusCommunitiesScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(campusCommunitiesProvider.notifier).ensureLoaded());
      }
    });
  }

  void _goBack(BuildContext context) {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.campus);
    }
  }

  Future<void> _openCreate() async {
    if (!ref.read(onlineProvider)) {
      ref.read(toastsProvider).notice(offlineMessage);
      return;
    }
    await showCreateCommunitySheet(context, isCampusCommunity: true);
    if (mounted) {
      unawaited(ref.read(campusCommunitiesProvider.notifier).refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(campusCommunitiesProvider);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 24;
    final query = state.search.trim();
    // Until the first fetch lands, show the communities the Campus page
    // already has (no "No communities yet" flash, no skeleton swap) and
    // treat an empty list as loading rather than empty.
    final hubCommunities = ref.watch(campusHubProvider.select((h) => h.communities));
    final fetched = state.hasFetched || query.isNotEmpty;
    final communities = fetched || state.communities.isNotEmpty ? state.communities : hubCommunities;
    final loading = (state.loading || !fetched) && communities.isEmpty;

    return ColoredBox(
      color: CampusPalette.page(context.colors),
      child: CampusAffiliationGate(
        child: Column(
          children: [
            CampusCompactHeader(
              title: 'Communities',
              searchable: true,
              searchPlaceholder: 'Search communities...',
              searchValue: state.search,
              onSearchChanged: (q) =>
                  ref.read(campusCommunitiesProvider.notifier).setSearch(q),
              onBack: () => _goBack(context),
              trailing: [
                CampusHeaderSquareButton(
                  icon: MeetifyyIcons.plus,
                  semanticLabel: 'Create Community',
                  onTap: () => unawaited(_openCreate()),
                ),
              ],
            ),
            Expanded(
              child: PullToRefresh(
                ringBackdrop: CampusPalette.pullBackdrop,
                ringTrack: CampusPalette.pullTrack,
                onRefresh: () =>
                    ref.read(campusCommunitiesProvider.notifier).refresh(),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (loading)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(12, 14, 12, bottomPad),
                        sliver: SliverList.separated(
                          itemCount: 6,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (_, i) => CampusRowSkeleton(nameWidth: const <double>[130, 96, 150, 112, 140, 104][i]),
                        ),
                      )
                    else if (communities.isEmpty)
                      SliverFillRemaining(
                        hasScrollBody: false,
                        child: _EmptyCampusCommunities(
                          searching: query.isNotEmpty,
                          query: query,
                          onCreate: () => unawaited(_openCreate()),
                        ),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(12, 14, 12, bottomPad),
                        sliver: SliverList.separated(
                          itemCount: communities.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 10),
                          itemBuilder: (context, index) => CampusCommunityTile(
                            community: communities[index],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyCampusCommunities extends StatelessWidget {
  const _EmptyCampusCommunities({
    required this.searching,
    required this.query,
    required this.onCreate,
  });

  final bool searching;
  final String query;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (searching)
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: CampusPalette.control(colors), shape: BoxShape.circle),
                alignment: Alignment.center,
                child: MeetifyyIcon(MeetifyyIcons.search, size: 24, color: colors.textMuted),
              )
            else
              const Campus3DIcon(Campus3DKind.people, size: 84),
            const SizedBox(height: 16),
            Text(
              searching ? 'No matches' : 'No communities yet',
              textAlign: TextAlign.center,
              style: campusHeading(22, colors.textMain),
            ),
            const SizedBox(height: 6),
            Text(
              searching ? 'Nothing on campus matches "$query".' : 'Start one for people at your college.',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(size: 14.5, height: 1.45, color: colors.textMuted),
            ),
            if (!searching) ...[
              const SizedBox(height: 20),
              Pressable(
                onTap: onCreate,
                semanticLabel: 'Create community',
                child: Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  decoration: BoxDecoration(
                    color: CampusPalette.accentStrongFor(colors),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MeetifyyIcon(MeetifyyIcons.plus, size: 18, color: CampusPalette.onAccentStrong),
                      const SizedBox(width: 8),
                      Text(
                        'Create community',
                        style: MeetifyyFonts.interStyle(size: 15, weight: FontWeight.w800, color: CampusPalette.onAccentStrong),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
