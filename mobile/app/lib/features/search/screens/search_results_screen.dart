import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart' show isConnectionFailure;
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/network/connectivity.dart';
import '../../posts/posts.dart';
import '../application/recent_searches_controller.dart';
import '../application/search_controller.dart';
import '../widgets/search_result_tiles.dart';

/// `/search?q=...&type=...` (`SearchResultsRoute.jsx` + `.module.css`).
class SearchResultsScreen extends ConsumerStatefulWidget {
  const SearchResultsScreen({
    super.key,
    this.initialQuery = '',
    this.initialType = 'all',
    this.autoFocus = false,
  });

  final String initialQuery;
  final String initialType;
  final bool autoFocus;

  @override
  ConsumerState<SearchResultsScreen> createState() =>
      _SearchResultsScreenState();
}

class _SearchResultsScreenState extends ConsumerState<SearchResultsScreen> {
  static int _nextScopeSeq = 0;

  late final String _scopeId = 'search-${++_nextScopeSeq}';
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  bool _focused = false;
  Timer? _autoFocusTimer;

  GlobalSearchController get _ctrl =>
      ref.read(globalSearchProvider(_scopeId).notifier);

  @override
  void initState() {
    super.initState();
    _inputController.text = widget.initialQuery;
    _focusNode.addListener(_onFocusChanged);
    _scrollController.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ctrl.initRouteParams(
        query: widget.initialQuery,
        type: widget.initialType,
      );
      if (widget.autoFocus) {
        _scheduleAutoFocus();
      }
    });
  }

  @override
  void didUpdateWidget(SearchResultsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialQuery != widget.initialQuery ||
        oldWidget.initialType != widget.initialType) {
      if (!_focused && _inputController.text != widget.initialQuery) {
        _inputController.text = widget.initialQuery;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _ctrl.initRouteParams(
          query: widget.initialQuery,
          type: widget.initialType,
        );
      });
    }
  }

  void _scheduleAutoFocus() {
    final route = ModalRoute.of(context);
    final anim = route?.animation;
    if (anim != null && !anim.isCompleted) {
      void listener(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          anim.removeStatusListener(listener);
          _focusAfterDelay();
        }
      }

      anim.addStatusListener(listener);
      return;
    }
    _focusAfterDelay();
  }

  void _focusAfterDelay() {
    _autoFocusTimer?.cancel();
    _autoFocusTimer = Timer(const Duration(milliseconds: 50), () {
      if (mounted) _focusNode.requestFocus();
    });
  }

  void _onFocusChanged() {
    if (_focused != _focusNode.hasFocus) {
      setState(() => _focused = _focusNode.hasFocus);
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.pixels >= pos.maxScrollExtent - 200) {
      unawaited(_ctrl.loadMore());
    }
  }

  @override
  void dispose() {
    _autoFocusTimer?.cancel();
    _focusNode
      ..removeListener(_onFocusChanged)
      ..dispose();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _inputController.dispose();
    super.dispose();
  }

  void _goBack() {
    final router = GoRouter.of(context);
    if (router.canPop()) {
      router.pop();
    } else {
      router.go(Routes.home);
    }
  }

  void _selectRecentOrClear(String value) {
    _inputController.text = value;
    _inputController.selection = TextSelection.collapsed(offset: value.length);
    _ctrl.setImmediateQuery(value);
    if (value.trim().length >= 2) {
      unawaited(ref.read(recentSearchesProvider.notifier).addTerm(value.trim()));
    }
  }

  void _clearInput() {
    _inputController.clear();
    _ctrl.setImmediateQuery('');
  }

  void _onSubmit(String value) {
    final trimmed = value.trim();
    _ctrl.setImmediateQuery(value);
    if (trimmed.length >= 2) {
      unawaited(ref.read(recentSearchesProvider.notifier).addTerm(trimmed));
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(globalSearchProvider(_scopeId));
    final recents = ref.watch(recentSearchesProvider);
    final recentCtrl = ref.read(recentSearchesProvider.notifier);
    final online = ref.watch(onlineProvider);
    final colors = context.colors;
    final width = MediaQuery.sizeOf(context).width;
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final surface = colors.surfaceScreen(width);
    final maxRecentWidth = math.max(120.0, width - 36.0);
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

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
                  12,
                  viewPadding.top + 8,
                  12,
                  8,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Pressable(
                          onTap: _goBack,
                          semanticLabel: 'Go back',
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
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14.4,
                              ),
                              decoration: BoxDecoration(
                                color: _focused ? colors.bgWhite : colors.bgSoft,
                                borderRadius: BorderRadius.circular(9999),
                                border: Border.all(
                                  color: _focused
                                      ? colors.primary
                                      : const Color(0x00000000),
                                  width: 1.5,
                                ),
                              ),
                              child: ValueListenableBuilder<TextEditingValue>(
                                valueListenable: _inputController,
                                builder: (context, value, _) {
                                  final hasText = value.text.isNotEmpty;
                                  return Row(
                                    children: [
                                      MeetifyyIcon(
                                        MeetifyyIcons.search,
                                        size: 18,
                                        color: _focused
                                            ? colors.primary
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
                                                  'Search...',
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
                                              cursorColor: colors.primary,
                                              selectionColor: colors.primary
                                                  .withValues(alpha: 0.25),
                                              backgroundCursorColor:
                                                  colors.bgSoft,
                                              textInputAction:
                                                  TextInputAction.search,
                                              inputFormatters: [
                                                LengthLimitingTextInputFormatter(
                                                  100,
                                                ),
                                              ],
                                              onChanged: _ctrl.onQueryChanged,
                                              onSubmitted: _onSubmit,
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
                                          child: SizedBox(
                                            width: 22,
                                            height: 22,
                                            child: Center(
                                              child: MeetifyyIcon(
                                                MeetifyyIcons.x,
                                                size: 16,
                                                color: colors.textMuted,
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
                    if (state.hasQuery || recents.isNotEmpty)
                      const SizedBox(height: 8),
                    if (state.hasQuery)
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 34),
                          child: Row(
                            children: [
                              for (var index = 0;
                                  index < searchFilterChips.length;
                                  index++) ...[
                                if (index > 0) const SizedBox(width: 7.2),
                                _buildFilterChip(
                                  context,
                                  chip: searchFilterChips[index],
                                  active: state.type ==
                                      searchFilterChips[index].id,
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    else if (recents.isNotEmpty)
                      ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 54),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                MeetifyyIcon(
                                  MeetifyyIcons.clock,
                                  size: 13,
                                  color: colors.textMuted,
                                ),
                                const SizedBox(width: 5.6),
                                Text(
                                  'Recent searches',
                                  style: MeetifyyFonts.interStyle(
                                    size: 12.8,
                                    weight: FontWeight.w500,
                                    color: colors.textMuted,
                                  ),
                                ),
                                const Spacer(),
                                Pressable(
                                  onTap: () =>
                                      unawaited(recentCtrl.clearAll()),
                                  child: Text(
                                    'Clear all',
                                    style: MeetifyyFonts.interStyle(
                                      size: 11.52,
                                      weight: FontWeight.w600,
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 7.2,
                              runSpacing: 7.2,
                              children: [
                                for (final term in recents)
                                  ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxWidth: maxRecentWidth,
                                    ),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: colors.bgSoft,
                                        borderRadius:
                                            BorderRadius.circular(9999),
                                        border: Border.all(
                                          color: colors.border,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Pressable(
                                              onTap: () =>
                                                  _selectRecentOrClear(term),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                  12,
                                                  5.12,
                                                  6,
                                                  5.12,
                                                ),
                                                child: Text(
                                                  term,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: MeetifyyFonts.interStyle(
                                                    size: 12.48,
                                                    color: colors.textMain,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          Pressable(
                                            onTap: () => unawaited(
                                              recentCtrl.removeTerm(term),
                                            ),
                                            semanticLabel:
                                                'Remove recent search $term',
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                2,
                                                5.12,
                                                10,
                                                5.12,
                                              ),
                                              child: MeetifyyIcon(
                                                MeetifyyIcons.x,
                                                size: 11,
                                                color: colors.textMain,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Builder(
                builder: (context) {
                  final bottomSpace = 8.0 +
                      math.max(
                        viewPadding.bottom,
                        MediaQuery.viewInsetsOf(context).bottom,
                      );
                  return _buildBody(
                    context,
                    state: state,
                    recentCtrl: recentCtrl,
                    online: online,
                    bottomSpace: bottomSpace,
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterChip(
    BuildContext context, {
    required ({String id, String label}) chip,
    required bool active,
  }) {
    final colors = context.colors;
    final icon = switch (chip.id) {
      'people' => MeetifyyIcons.users,
      'activities' => MeetifyyIcons.activity,
      'communities' => MeetifyyIcons.globe2,
      'posts' => MeetifyyIcons.fileText,
      _ => null,
    };
    return Pressable(
      onTap: () => _ctrl.setFilterType(chip.id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13.6, vertical: 6.4),
        decoration: BoxDecoration(
          color: active ? colors.primary : colors.bgSoft,
          borderRadius: BorderRadius.circular(9999),
          border: Border.all(
            color: active ? colors.primary : const Color(0x00000000),
            width: 1.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              MeetifyyIcon(
                icon,
                size: 14,
                color: active ? const Color(0xFFFFFFFF) : colors.textMuted,
              ),
              const SizedBox(width: 5.6),
            ],
            Text(
              chip.label,
              style: MeetifyyFonts.interStyle(
                size: 12.48,
                weight: FontWeight.w600,
                color: active ? const Color(0xFFFFFFFF) : colors.textMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required GlobalSearchState state,
    required RecentSearchesController recentCtrl,
    required bool online,
    required double bottomSpace,
  }) {
    final colors = context.colors;
    final entries = state.feedEntries;

    if ((state.loading || state.searching || !state.hasFetched) &&
        entries.isEmpty &&
        state.error == null) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(9.6, 8, 9.6, bottomSpace),
        child: const SearchSkeleton(),
      );
    }

    if (!online && entries.isEmpty) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 64, 24, bottomSpace + 24),
        child: const OfflineState(
          message: 'Connect to the internet to search.',
        ),
      );
    }

    if (state.error != null && entries.isEmpty) {
      // "Check your connection" only when the connection failed: a server or
      // decoding failure says so instead (the website shows "Network error"
      // for every failure).
      final networkFailure = isConnectionFailure(state.error);
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 64, 24, bottomSpace + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Color.fromRGBO(239, 68, 68, 0.10),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: MeetifyyIcon(
                  MeetifyyIcons.alertCircle,
                  size: 28,
                  color: colors.danger,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              networkFailure ? 'Network error' : 'Something went wrong',
              style: MeetifyyFonts.interStyle(
                size: 16.8,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                networkFailure
                    ? 'Could not load search results. Check your connection and try again.'
                    : 'Could not load search results. Please try again.',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.6,
                  color: colors.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Pressable(
              onTap: () => unawaited(_ctrl.retry()),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20.8,
                  vertical: 9.6,
                ),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(9999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const MeetifyyIcon(
                      MeetifyyIcons.refreshCw,
                      size: 14,
                      color: Color(0xFFFFFFFF),
                    ),
                    const SizedBox(width: 6.4),
                    Text(
                      'Retry',
                      style: MeetifyyFonts.interStyle(
                        size: 13.6,
                        weight: FontWeight.w600,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (state.hasFetched && entries.isEmpty) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 64, 24, bottomSpace + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Color.fromRGBO(37, 99, 235, 0.10),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: MeetifyyIcon(
                  MeetifyyIcons.search,
                  size: 28,
                  color: colors.primary,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'No results found',
              style: MeetifyyFonts.interStyle(
                size: 16.8,
                weight: FontWeight.w700,
                color: colors.textMain,
              ),
            ),
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Text(
                'Try searching for another keyword or browse popular communities.',
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.6,
                  color: colors.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 20),
            Pressable(
              onTap: () => _selectRecentOrClear(''),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20.8,
                  vertical: 9.6,
                ),
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(9999),
                ),
                child: Text(
                  'Show all items',
                  style: MeetifyyFonts.interStyle(
                    size: 13.6,
                    weight: FontWeight.w600,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final trimmedQuery = state.inputQuery.trim();
    final sectionLabel = trimmedQuery.isNotEmpty
        ? 'Showing results for "$trimmedQuery"'
        : 'Suggested for you';

    return ListView.separated(
      controller: _scrollController,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(9.6, 8, 9.6, bottomSpace),
      itemCount: entries.length + 1 + (state.hasMore ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(5.6, 8, 5.6, 0),
            child: Text(
              sectionLabel,
              style: MeetifyyFonts.interStyle(
                size: 12.8,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          );
        }

        final entryIndex = index - 1;
        if (entryIndex >= entries.length) {
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: state.loadingMore
                  ? const MeetifyySpinner(size: 18)
                  : Pressable(
                      onTap: () => unawaited(_ctrl.loadMore()),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: colors.bgWhite,
                          borderRadius: BorderRadius.circular(9999),
                          border: Border.all(
                            color: colors.border,
                            width: 1.5,
                          ),
                        ),
                        child: Text(
                          'Load more',
                          style: MeetifyyFonts.interStyle(
                            size: 13.12,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
            ),
          );
        }

        final entry = entries[entryIndex];
        return switch (entry) {
          SearchUserEntry(:final user) => SearchUserTile(
              key: ValueKey('search-user-${user.id}'),
              user: user,
              onTap: () {
                if (user.username.isNotEmpty) {
                  unawaited(recentCtrl.addTerm(user.username));
                  unawaited(
                    context.openPage<void>(
                      Routes.userProfile(user.username),
                      effect: PageEffect.centre,
                    ),
                  );
                }
              },
            ),
          SearchCommunityEntry(:final community) => SearchCommunityTile(
              key: ValueKey('search-comm-${community.id}'),
              community: community,
              onTap: () {
                if (community.name.isNotEmpty) {
                  unawaited(recentCtrl.addTerm(community.name));
                }
                unawaited(
                  context.openPage<void>(
                    Routes.community(community.id),
                    effect: PageEffect.centre,
                  ),
                );
              },
            ),
          SearchActivityEntry(:final activity) => SearchActivityTile(
              key: ValueKey('search-act-${activity.id}'),
              activity: activity,
              onTap: () {
                if (activity.title.isNotEmpty) {
                  unawaited(recentCtrl.addTerm(activity.title));
                }
                unawaited(
                  context.openPage<void>(
                    Routes.activity(activity.id),
                    effect: PageEffect.centre,
                  ),
                );
              },
            ),
          SearchPostEntry(:final post) => SearchResultShell(
              key: ValueKey('search-post-${post.id}'),
              child: PostCard(
                post: post,
                embedded: true,
                onDeleted: () => _ctrl.removePost(post.id),
                onTapPost: () => unawaited(
                  context.openPage<void>(
                    Routes.post(post.id),
                    effect: PageEffect.centre,
                  ),
                ),
                onCommentTap: () => unawaited(
                  context.openPage<void>(
                    Routes.post(post.id),
                    effect: PageEffect.centre,
                  ),
                ),
              ),
            ),
        };
      },
    );
  }
}
