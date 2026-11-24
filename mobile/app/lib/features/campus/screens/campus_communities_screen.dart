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
import '../widgets/affiliation_gate.dart';
import '../widgets/campus_banner.dart';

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
    final colors = context.colors;
    final state = ref.watch(campusCommunitiesProvider);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 24;
    final query = state.search.trim();

    return ColoredBox(
      color: colors.isDark ? const Color(0xFF000000) : colors.bgMain,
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
                  compact: true,
                  onTap: () => unawaited(_openCreate()),
                ),
              ],
            ),
            Expanded(
              child: PullToRefresh(
                onRefresh: () =>
                    ref.read(campusCommunitiesProvider.notifier).refresh(),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    if (state.loading && state.communities.isEmpty)
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(8, 12, 8, bottomPad),
                        sliver: const SliverToBoxAdapter(
                          child: CommunityRowSkeleton(count: 5),
                        ),
                      )
                    else if (state.communities.isEmpty)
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
                        padding: EdgeInsets.fromLTRB(8, 12, 8, bottomPad),
                        sliver: SliverList.separated(
                          itemCount: state.communities.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 10),
                          itemBuilder: (context, index) => CommunityRow(
                            community: state.communities[index],
                            showMembership: false,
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
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: colors.isDark
                    ? const Color.fromRGBO(255, 255, 255, 0.06)
                    : colors.bgSoft,
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: MeetifyyIcon(
                searching ? MeetifyyIcons.search : MeetifyyIcons.users,
                size: 22,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              searching ? 'No matches' : 'No communities yet',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 16.5,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              searching
                  ? 'Nothing on campus matches "$query".'
                  : 'Start one for people at your college.',
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14,
                height: 1.45,
                color: colors.textMuted,
              ),
            ),
            if (!searching) ...[
              const SizedBox(height: 16),
              ActionButton(
                label: 'Create community',
                tone: ActionButtonTone.primary,
                icon: MeetifyyIcons.plus,
                onPressed: onCreate,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
