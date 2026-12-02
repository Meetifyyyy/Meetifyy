import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/conversations_controller.dart';
import '../domain/conversation_url.dart';
import '../sheets/new_message_sheet.dart';
import '../widgets/conversation_tile.dart';
import '../../../app/router/transitions/meetifyy_page.dart';

/// Primary `/messages` inbox tab (`MessagesRoute.jsx` + `ConversationList.module.css`).
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key});

  @override
  ConsumerState<ConversationsScreen> createState() =>
      _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen> {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _searchDebounce;
  List<ConversationSummary>? _serverSearchResults;
  bool _searchingServer = false;
  int _searchSeq = 0;
  double _lastKeyboardInset = 0;

  @override
  void initState() {
    super.initState();
    _searchFocus.addListener(_onSearchFocusChanged);
    _scroll.addListener(_handleScroll);
  }

  void _handleScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 320) {
      unawaited(ref.read(conversationsProvider.notifier).loadMore());
    }
  }

  void _onSearchChanged(String raw) {
    _searchDebounce?.cancel();
    final q = raw.trim();
    if (q.length < 2) {
      _searchSeq++;
      setState(() {
        _serverSearchResults = null;
        _searchingServer = false;
      });
      return;
    }
    final seq = ++_searchSeq;
    setState(() => _searchingServer = true);
    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      final hits = await ref
          .read(conversationsProvider.notifier)
          .searchConversations(q);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _serverSearchResults = hits;
        _searchingServer = false;
      });
    });
  }

  void _clearSearch() {
    _search.clear();
    _searchDebounce?.cancel();
    _searchSeq++;
    setState(() {
      _serverSearchResults = null;
      _searchingServer = false;
    });
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  void _unfocusSearch() {
    if (_searchFocus.hasFocus) {
      _searchFocus.unfocus();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchFocus
      ..removeListener(_onSearchFocusChanged)
      ..dispose();
    _search.dispose();
    _scroll
      ..removeListener(_handleScroll)
      ..dispose();
    super.dispose();
  }

  List<ConversationSummary> _filtered(List<ConversationSummary> items) {
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return items;
    final localMatches = [
      for (final c in items)
        if (c.displayTitle.toLowerCase().contains(q) ||
            (c.targetUser?.username.toLowerCase().contains(q) ?? false))
          c,
    ];
    final remote = _serverSearchResults;
    if (remote == null || remote.isEmpty) return localMatches;
    final seen = <String>{for (final c in localMatches) c.canonicalId};
    final merged = List<ConversationSummary>.of(localMatches);
    for (final c in remote) {
      if (seen.add(c.canonicalId)) {
        merged.add(c);
      }
    }
    return merged;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final keyboardInset = math.max(
      KeyboardInset.of(context),
      MediaQuery.viewInsetsOf(context).bottom,
    );
    if (_lastKeyboardInset > 0 && keyboardInset == 0 && _searchFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _unfocusSearch();
      });
    }
    _lastKeyboardInset = keyboardInset;

    final state = ref.watch(
      conversationsProvider.select(
        (s) => (
          items: s.items,
          loading: s.loading,
          loadingMore: s.loadingMore,
          error: s.error,
        ),
      ),
    );
    final notifier = ref.read(conversationsProvider.notifier);
    final items = _filtered(state.items);
    final indexById = <String, int>{
      for (var i = 0; i < items.length; i++) items[i].canonicalId: i,
    };
    final showLoadMoreRow =
        state.loadingMore && _search.text.trim().isEmpty;
    final bottomClearance = padding.bottom + 88;
    final focused = _searchFocus.hasFocus;

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Stack(
        fit: StackFit.expand,
        children: [
          AppPullToRefresh(
            surface: PullSurface.sheet,
            topOffset: padding.top,
            onRefresh: notifier.refresh,
            child: NotificationListener<ScrollStartNotification>(
              onNotification: (n) {
                if (n.dragDetails != null) _unfocusSearch();
                return false;
              },
              child: Column(
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16 + padding.left,
                      // The same place as the Crew title: 10 below the status
                      // bar, centred in a 44 px row, Changa 32.
                      padding.top + 10,
                      16 + padding.right,
                      // 14 between the title text and the search box (the
                      // centred 44 px row leaves 5 below the text).
                      9,
                    ),
                    child: SizedBox(
                      height: 44,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Messages',
                          style: MeetifyyFonts.changaOneStyle(
                            size: 32,
                            height: 1.05,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16 + padding.left,
                      0,
                      16 + padding.right,
                      10,
                    ),
                    child: TapRegion(
                      onTapOutside: (_) => _unfocusSearch(),
                      child: TouchTarget(child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _searchFocus.requestFocus,
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: focused ? colors.bgWhite : colors.bgSoft,
                            borderRadius: BorderRadius.circular(9999),
                            border: Border.all(
                              color: focused
                                  ? colors.primaryInk.withValues(alpha: 0.55)
                                  : colors.borderLight,
                              width: focused ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              MeetifyyIcon(
                                MeetifyyIcons.search,
                                size: 17,
                                color: focused
                                    ? colors.textMuted
                                    : colors.textLight,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [
                                    if (_search.text.isEmpty)
                                      IgnorePointer(
                                        child: Text(
                                          'Search conversations…',
                                          style: MeetifyyFonts.interStyle(
                                            size: 14,
                                            color: colors.textMuted,
                                          ),
                                        ),
                                      ),
                                    EditableText(
                                      controller: _search,
                                      focusNode: _searchFocus,
                                      maxLines: 1,
                                      textInputAction: TextInputAction.search,
                                      onChanged: _onSearchChanged,
                                      onSubmitted: (_) => _unfocusSearch(),
                                      style: MeetifyyFonts.interStyle(
                                        size: 14,
                                        color: colors.textMain,
                                      ),
                                      cursorColor: colors.primaryInk,
                                      backgroundCursorColor: colors.primaryInk,
                                    ),
                                  ],
                                ),
                              ),
                              if (_searchingServer)
                                const Padding(
                                  padding: EdgeInsets.only(right: 4),
                                  child: MeetifyySpinner(size: 14),
                                ),
                              if (_search.text.isNotEmpty)
                                Pressable(
                                  onTap: _clearSearch,
                                  semanticLabel: 'Clear search',
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: MeetifyyIcon(
                                      MeetifyyIcons.x,
                                      size: 15,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      )),
                    ),
                  ),
                  Expanded(
                    child: CustomScrollView(
                      controller: _scroll,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: [
                        if (state.loading && state.items.isEmpty)
                          SliverPadding(
                            padding: EdgeInsets.only(bottom: bottomClearance),
                            sliver: SliverList.builder(
                              itemCount: 8,
                              itemBuilder: (_, _) =>
                                  const _ConversationSkeletonRow(),
                            ),
                          )
                        else if (state.error != null && state.items.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: EdgeInsets.only(bottom: bottomClearance),
                              child: ErrorState(
                                title: 'Could not load messages',
                                message: state.error!,
                                onRetry: notifier.refresh,
                              ),
                            ),
                          )
                        else if (items.isEmpty)
                          SliverFillRemaining(
                            hasScrollBody: false,
                            child: Padding(
                              padding: EdgeInsets.only(bottom: bottomClearance),
                              child: Center(
                                child: EmptyState(
                                  icon: MeetifyyIcons.messageCircle,
                                  title: _search.text.trim().isNotEmpty
                                      ? 'No matching chats'
                                      : 'No conversations yet',
                                  message: _search.text.trim().isNotEmpty
                                      ? 'Try searching with a different name or username.'
                                      : 'Start a chat with classmates or create a group.',
                                  action: _search.text.trim().isEmpty
                                      ? ActionButton(
                                          label: 'Start a conversation',
                                          icon: MeetifyyIcons.messageSquarePlus,
                                          onPressed: () {
                                            _unfocusSearch();
                                            unawaited(
                                              showNewMessageSheet(context),
                                            );
                                          },
                                        )
                                      : null,
                                ),
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.only(bottom: bottomClearance),
                            sliver: SliverList.builder(
                              itemCount:
                                  items.length + (showLoadMoreRow ? 1 : 0),
                              addAutomaticKeepAlives: false,
                              findChildIndexCallback: (key) {
                                if (key is ValueKey<String>) {
                                  return indexById[key.value];
                                }
                                return null;
                              },
                              itemBuilder: (context, index) {
                                if (index >= items.length) {
                                  return const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 16),
                                    child: Center(
                                      child: MeetifyySpinner(size: 20),
                                    ),
                                  );
                                }
                                final conv = items[index];
                                return ConversationTile(
                                  key: ValueKey(conv.canonicalId),
                                  conversation: conv,
                                  onTap: () {
                                    _unfocusSearch();
                                    unawaited(
                                      context.openPage<void>(
                                        generateConversationUrl(conv),
                                        effect: PageEffect.none,
                                      ),
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Positioned(
            right: 16 + padding.right,
            bottom: padding.bottom + 16,
            child: Pressable(
              onTap: () {
                _unfocusSearch();
                unawaited(showNewMessageSheet(context));
              },
              semanticLabel: 'New message',
              pressedScale: 0.94,
              child: const SizedBox.square(
                dimension: 52,
                child: GlassSurface(
                  tone: GlassTone.primary,
                  shape: GlassShape.circle,
                  child: Center(
                    child: MeetifyyIcon(
                      MeetifyyIcons.plus,
                      size: 26,
                      strokeWidth: 2.4,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConversationSkeletonRow extends StatelessWidget {
  const _ConversationSkeletonRow();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Skeleton.circle(size: 52),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Skeleton.text(width: 120, height: 15),
                    Spacer(),
                    Skeleton.text(width: 34, height: 12),
                  ],
                ),
                SizedBox(height: 8),
                Skeleton.text(width: 190, height: 13),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
