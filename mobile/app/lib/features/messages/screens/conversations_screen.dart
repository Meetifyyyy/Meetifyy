import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../shared/widgets/floating_glass_button.dart';
import '../../../shared/widgets/app_pull_to_refresh.dart';
import '../application/conversations_controller.dart';
import '../domain/conversation_url.dart';
import '../sheets/new_message_sheet.dart';
import '../widgets/conversation_tile.dart';
import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../shared/errors/load_failed_state.dart';

/// Primary `/messages` inbox tab (`MessagesRoute.jsx` + `ConversationList.module.css`).
class ConversationsScreen extends ConsumerStatefulWidget {
  const ConversationsScreen({super.key, this.requests = false});

  /// The Requests page: strangers' chats waiting to be accepted.
  final bool requests;

  @override
  ConsumerState<ConversationsScreen> createState() =>
      _ConversationsScreenState();
}

class _ConversationsScreenState extends ConsumerState<ConversationsScreen>
    with KeyboardWatcher {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scroll = ScrollController();
  Timer? _searchDebounce;
  List<ConversationSummary>? _serverSearchResults;
  bool _searchingServer = false;
  int _searchSeq = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_handleScroll);
  }

  void _handleScroll() {
    if (widget.requests || !_scroll.hasClients) return;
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

  void _unfocusSearch() {
    if (_searchFocus.hasFocus) {
      _searchFocus.unfocus();
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchFocus.dispose();
    _search.dispose();
    _scroll
      ..removeListener(_handleScroll)
      ..dispose();
    super.dispose();
  }

  bool _belongsHere(ConversationSummary c) =>
      widget.requests ? c.isWaitingRequest : !c.isRequest;

  List<ConversationSummary> _filtered(List<ConversationSummary> all) {
    final items = all.where(_belongsHere).toList(growable: false);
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
      if (_belongsHere(c) && seen.add(c.canonicalId)) {
        merged.add(c);
      }
    }
    return merged;
  }

  @override
  void onKeyboardChanged() {
    if (keyboardOpen || !_searchFocus.hasFocus) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _unfocusSearch();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final state = ref.watch(
      conversationsProvider.select(
        (s) => (
          items: s.items,
          loading: s.loading,
          loadingMore: s.loadingMore,
          error: s.error,
          errorIsConnection: s.errorIsConnection,
        ),
      ),
    );
    final notifier = ref.read(conversationsProvider.notifier);
    final items = _filtered(state.items);
    final newRequests = state.items
        .where((c) => c.isWaitingRequest && c.unreadCount > 0)
        .length;
    final searching = _search.text.trim().isNotEmpty;
    final indexById = <String, int>{
      for (var i = 0; i < items.length; i++) items[i].canonicalId: i,
    };
    final showLoadMoreRow =
        state.loadingMore && _search.text.trim().isEmpty;
    final bottomClearance = padding.bottom + 88;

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
                      child: Row(
                        children: [
                          if (widget.requests)
                            TouchTarget(
                              child: Pressable(
                                onTap: () =>
                                    unawaited(Navigator.maybePop(context)),
                                semanticLabel: 'Back to messages',
                                child: Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: SizedBox.square(
                                    dimension: 36,
                                    child: GlassSurface(
                                      shape: GlassShape.circle,
                                      child: Center(
                                        child: MeetifyyIcon(
                                          MeetifyyIcons.chevronLeft,
                                          size: 20,
                                          color: colors.textMain,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Flexible(
                            child: Text(
                              widget.requests ? 'Requests' : 'Messages',
                              style: MeetifyyFonts.changaOneStyle(
                                size: 32,
                                height: 1.05,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                        ],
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
                        onTap: () => openKeyboard(_searchFocus),
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: colors.bgSoft,
                            borderRadius: BorderRadius.circular(9999),
                            border: Border.all(color: colors.borderLight),
                          ),
                          child: Row(
                            children: [
                              MeetifyyIcon(
                                MeetifyyIcons.search,
                                size: 17,
                                color: colors.textLight,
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
                        if (!widget.requests &&
                            !searching &&
                            !(state.loading && state.items.isEmpty))
                          SliverToBoxAdapter(
                            child: _RequestsRow(
                              newCount: newRequests,
                              onTap: () {
                                _unfocusSearch();
                                unawaited(
                                  context.openPage<void>(
                                    Routes.messageRequests,
                                    effect: PageEffect.slide,
                                  ),
                                );
                              },
                            ),
                          ),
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
                              child: LoadFailed(
                                error: state.errorIsConnection ? const NetworkFailure('offline') : state.error,
                                offlineMessage: 'Your messages will load when you are back online.',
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
                                  icon: widget.requests
                                      ? MeetifyyIcons.inbox
                                      : MeetifyyIcons.messageCircle,
                                  title: searching
                                      ? 'No matching chats'
                                      : widget.requests
                                      ? 'No requests'
                                      : 'No conversations yet',
                                  message: searching
                                      ? 'Try searching with a different name or username.'
                                      : widget.requests
                                      ? 'Messages from people you don’t follow wait here until you accept them.'
                                      : 'Start a chat with classmates or create a group.',
                                  action: !searching && !widget.requests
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
          if (!widget.requests) Positioned(
            right: FloatingGlassButton.right + padding.right,
            bottom: padding.bottom + FloatingGlassButton.bottom,
            child: Pressable(
              onTap: () {
                _unfocusSearch();
                unawaited(showNewMessageSheet(context));
              },
              semanticLabel: 'New message',
              pressedScale: 0.92,
              child: const FloatingGlassButton(
                child: MeetifyyIcon(
                  MeetifyyIcons.plus,
                  size: FloatingGlassButton.iconSize,
                  strokeWidth: 2.4,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The way into Requests, above the inbox.
class _RequestsRow extends StatelessWidget {
  const _RequestsRow({required this.newCount, required this.onTap});

  final int newCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      semanticLabel: newCount > 0 ? 'Requests, $newCount new' : 'Requests',
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            MeetifyyIcon(MeetifyyIcons.inbox, size: 20, color: colors.textMuted),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Requests',
                style: MeetifyyFonts.interStyle(
                  size: 14.5,
                  weight: FontWeight.w600,
                  color: colors.textMain,
                ),
              ),
            ),
            if (newCount > 0)
              Container(
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.primary,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Text(
                  '$newCount',
                  style: MeetifyyFonts.interStyle(
                    size: 11,
                    weight: FontWeight.w700,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            const SizedBox(width: 6),
            MeetifyyIcon(MeetifyyIcons.chevronRight, size: 16, color: colors.textLight),
          ],
        ),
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
