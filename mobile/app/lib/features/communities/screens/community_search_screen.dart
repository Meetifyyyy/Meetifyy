import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/network/connectivity.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/community_search_controller.dart';
import '../application/explore_communities_controller.dart';
import '../widgets/community_row.dart';
import '../widgets/community_skeletons.dart';
import '../../../core/network/retry_hint.dart';

/// `/communities/search` (`CommunitySearchRoute.jsx`):
/// glass Back pill beside rounded search pill, initial random suggestions
/// ("Communities to discover"), and debounced live community search.
class CommunitySearchScreen extends ConsumerStatefulWidget {
  const CommunitySearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  @override
  ConsumerState<CommunitySearchScreen> createState() =>
      _CommunitySearchScreenState();
}

class _CommunitySearchScreenState extends ConsumerState<CommunitySearchScreen> {
  late final String _scopeId;
  late final TextEditingController _inputController;
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  Timer? _autoFocusTimer;
  bool _focused = false;

  CommunitySearchController get _ctrl =>
      ref.read(communitySearchControllerProvider(_scopeId).notifier);

  @override
  void initState() {
    super.initState();
    _scopeId = widget.initialQuery.trim();
    _inputController = TextEditingController(text: widget.initialQuery);
    _focusNode.addListener(_onFocusChanged);
    unawaited(
      Future.microtask(
        () => ref.read(exploreCommunitiesProvider.notifier).ensureLoaded(),
      ),
    );
    _autoFocusTimer = Timer(const Duration(milliseconds: 50), () {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  @override
  void dispose() {
    _autoFocusTimer?.cancel();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _scrollController.dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.communities);
    }
  }

  void _clearInput() {
    _inputController.clear();
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(communitySearchControllerProvider(_scopeId));
    final recsAsync = ref.watch(communityRecommendationsProvider);
    final exploreState = ref.watch(exploreCommunitiesProvider);
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final surface = colors.surfaceScreen(width);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final query = state.debouncedQuery.trim();
    final showingSuggestions = query.isEmpty;
    final recs = recsAsync.value ?? const <CommunitySummary>[];
    final suggestions = recs.isNotEmpty ? recs : exploreState.communities;
    final list = showingSuggestions ? suggestions : state.results;
    final isLoading = showingSuggestions
        ? (recsAsync.isLoading || (recs.isEmpty && exploreState.loading)) &&
            list.isEmpty
        : state.loading;
    final isUpdating =
        !showingSuggestions && state.searching && state.results.isNotEmpty;
    final bottomInset = math.max(viewPadding.bottom, viewInsets.bottom) + 24;

    return ColoredBox(
      color: surface,
      child: GestureDetector(
        // A pointer convenience (tap outside to close the keyboard), not a
        // control: TalkBack would otherwise offer the whole page as a button.
        excludeFromSemantics: true,
        behavior: HitTestBehavior.translucent,
        onTap: _focusNode.unfocus,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: surface),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  8 + viewPadding.left,
                  viewPadding.top + 8,
                  8 + viewPadding.right,
                  8,
                ),
                child: Row(
                  children: [
                    Pressable(
                      onTap: _goBack,
                      semanticLabel: 'Back to communities',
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
                              strokeWidth: 2.0,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 9.6),
                    Expanded(
                      child: TouchTarget(child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _focusNode.requestFocus,
                        child: AnimatedContainer(
                          duration: reduceMotion
                              ? Duration.zero
                              : const Duration(milliseconds: 150),
                          curve: const Cubic(0.4, 0, 0.2, 1),
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 14.4),
                          decoration: BoxDecoration(
                            color: _focused ? colors.bgWhite : colors.bgSoft,
                            borderRadius: BorderRadius.circular(9999),
                            border: Border.all(
                              color: _focused
                                  ? colors.primaryInk
                                  : const Color(0x00000000),
                              width: 1.5,
                            ),
                          ),
                          child: ValueListenableBuilder<TextEditingValue>(
                            valueListenable: _inputController,
                            builder: (context, val, _) {
                              final hasText = val.text.isNotEmpty;
                              return Row(
                                children: [
                                  MeetifyyIcon(
                                    MeetifyyIcons.search,
                                    size: 18,
                                    color: _focused
                                        ? colors.primaryInk
                                        : colors.textLight,
                                  ),
                                  const SizedBox(width: 9.6),
                                  Expanded(
                                    child: Stack(
                                      alignment: Alignment.centerLeft,
                                      children: [
                                        if (!hasText)
                                          IgnorePointer(
                                            child: Text(
                                              'Search communities',
                                              style: MeetifyyFonts.interStyle(
                                                size: 14.72,
                                                color: colors.textLight,
                                              ),
                                            ),
                                          ),
                                        EditableText(
                                          controller: _inputController,
                                          focusNode: _focusNode,
                                          style: MeetifyyFonts.interStyle(
                                            size: 14.72,
                                            color: colors.textMain,
                                          ),
                                          cursorColor: colors.primaryInk,
                                          selectionColor: colors.primaryInk
                                              .withValues(alpha: 0.25),
                                          backgroundCursorColor: colors.bgSoft,
                                          textInputAction:
                                              TextInputAction.search,
                                          onChanged: _ctrl.onQueryChanged,
                                          onSubmitted: _ctrl.submit,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (state.showUpdating) ...[
                                    const SizedBox(width: 9.6),
                                    const SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: Center(
                                        child: MeetifyySpinner(size: 16),
                                      ),
                                    ),
                                  ],
                                  if (hasText) ...[
                                    const SizedBox(width: 9.6),
                                    Pressable(
                                      onTap: _clearInput,
                                      semanticLabel: 'Clear search',
                                      child: SizedBox.square(
                                        dimension: 22,
                                        child: Center(
                                          child: MeetifyyIcon(
                                            MeetifyyIcons.x,
                                            size: 16,
                                            color: colors.textLight,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      )),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                12 + viewPadding.left,
                4,
                12 + viewPadding.right,
                10,
              ),
              child: Text(
                showingSuggestions
                    ? 'Communities to discover'
                    : 'Results for “$query”',
                style: MeetifyyFonts.interStyle(
                  size: 12.8,
                  weight: FontWeight.w600,
                  color: colors.textMuted,
                ),
              ),
            ),
            Expanded(
              child: AppPullToRefresh(
                surface: PullSurface.sheet,
                onRefresh: () async {
                  if (showingSuggestions) {
                    ref.invalidate(communityRecommendationsProvider);
                    await ref
                        .read(exploreCommunitiesProvider.notifier)
                        .refresh();
                  } else {
                    await _ctrl.retry();
                  }
                },
                child: isLoading ||
                        (!showingSuggestions &&
                            state.error != null &&
                            list.isEmpty) ||
                        (showingSuggestions && !online && list.isEmpty) ||
                        (showingSuggestions &&
                            exploreState.error != null &&
                            list.isEmpty) ||
                        list.isEmpty
                    ? ListView(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          8 + viewPadding.left,
                          0,
                          8 + viewPadding.right,
                          bottomInset,
                        ),
                        children: [
                          if (isLoading)
                            const CommunityRowSkeleton(count: 6, radius: Radii.postCard)
                          else if (!showingSuggestions &&
                              state.error != null &&
                              list.isEmpty)
                            _SearchNoticeCard(
                              icon: MeetifyyIcons.alertCircle,
                              title: 'Couldn’t search right now',
                              subtitle: retryHint(state.error),
                              actionLabel: 'Try again',
                              onAction: () => unawaited(_ctrl.retry()),
                            )
                          else if (showingSuggestions &&
                              !online &&
                              list.isEmpty)
                            const OfflineState(
                              message:
                                  'Connect to the internet to discover communities.',
                            )
                          else if (showingSuggestions &&
                              exploreState.error != null &&
                              list.isEmpty)
                            _SearchNoticeCard(
                              icon: MeetifyyIcons.alertCircle,
                              title: 'Couldn’t load communities',
                              subtitle: retryHint(exploreState.error),
                              actionLabel: 'Try again',
                              onAction: () => unawaited(_ctrl.retry()),
                            )
                          else
                            _SearchNoticeCard(
                              icon: MeetifyyIcons.users,
                              title: showingSuggestions
                                  ? 'Nothing to suggest yet'
                                  : 'No communities match',
                              subtitle: showingSuggestions
                                  ? 'There are no communities to discover right now.'
                                  : 'Try a shorter or different word.',
                            ),
                        ],
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(
                          8 + viewPadding.left,
                          0,
                          8 + viewPadding.right,
                          bottomInset,
                        ),
                        itemCount: list.length +
                            (!showingSuggestions && state.hasMore && online
                                ? 1
                                : 0),
                        itemBuilder: (context, index) {
                          if (index < list.length) {
                            return Padding(
                              padding: EdgeInsets.only(top: index > 0 ? 8 : 0),
                              child: Opacity(
                                opacity: isUpdating ? 0.6 : 1.0,
                                child: CommunityRow(
                                  key: ValueKey(list[index].id),
                                  community: list[index],
                                  // Search pages match the Home feed's post cards.
                                  radius: Radii.postCard,
                                ),
                              ),
                            );
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 16, bottom: 12),
                            child: Center(
                              child: Pressable(
                                enabled: !state.loadingMore,
                                onTap: () => unawaited(_ctrl.loadMore()),
                                semanticLabel: 'Show more',
                                child: Opacity(
                                  opacity: state.loadingMore ? 0.6 : 1.0,
                                  child: Container(
                                    height: 44,
                                    constraints:
                                        const BoxConstraints(minWidth: 176),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 24,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.bgWhite,
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: colors.border),
                                    ),
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        Opacity(
                                          opacity: state.loadingMore ? 0 : 1,
                                          child: Text(
                                            'Show more',
                                            style: MeetifyyFonts.interStyle(
                                              size: 14.4,
                                              weight: FontWeight.w600,
                                              color: colors.textMain,
                                            ),
                                          ),
                                        ),
                                        if (state.loadingMore)
                                          const MeetifyySpinner(size: 16),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchNoticeCard extends StatelessWidget {
  const _SearchNoticeCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final IconPathData icon;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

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
              child: MeetifyyIcon(icon, size: 22, color: colors.textMuted),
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
              subtitle,
              textAlign: TextAlign.center,
              style: MeetifyyFonts.interStyle(
                size: 14.4,
                height: 1.5,
                color: colors.textMuted,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 24),
            Pressable(
              onTap: onAction,
              semanticLabel: actionLabel!,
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
                  actionLabel!,
                  style: MeetifyyFonts.interStyle(
                    size: 14.4,
                    weight: FontWeight.w600,
                    color: colors.textMain,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
