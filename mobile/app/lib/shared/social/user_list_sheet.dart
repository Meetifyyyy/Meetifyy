import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../app/router/routes.dart';
import '../../app/router/transitions/meetifyy_page.dart';
import '../../core/network/api_provider.dart';
import '../../core/session/session_controller.dart';
import '../badges/college_rep_badge.dart';
import '../widgets/user_avatar.dart';
import 'follow_button.dart';
import 'follow_state.dart';
import '../../core/network/retry_hint.dart';

enum UserListTab { followers, following }

/// Opens the Followers / Following modal sheet (`UserListModal.jsx`):
/// - Two tabs (`Followers`, `Following`) with animated primary indicator.
/// - Debounced (`250 ms`) server-side search input.
/// - `RowSkeleton` on initial open (never renders a stale cached list).
/// - Paginated infinite scroll (`PAGE_SIZE = 20`).
/// - Tapping a row closes the sheet and navigates to `/profile/:username`.
Future<void> showUserListSheet({
  required BuildContext context,
  required String profileUsername,
  required UserListTab initialTab,
  UserProfile? profileUser,
  ValueChanged<UserListTab>? onTabChanged,
}) {
  return showDragSheet<void>(
    context: context,
    scrollable: false,
    handle: false,
    semanticLabel: '@$profileUsername connections',
    style: const DragSheetStyle(
      padding: EdgeInsets.zero,
      bottomPadding: 0,
      dialogWidth: 480,
      dialogPadding: EdgeInsets.zero,
    ),
    builder: (sheetContext) => _UserListSheetBody(
      profileUsername: profileUsername,
      initialTab: initialTab,
      profileUser: profileUser,
      onTabChanged: onTabChanged,
    ),
  );
}

class _UserListSheetBody extends ConsumerStatefulWidget {
  const _UserListSheetBody({
    required this.profileUsername,
    required this.initialTab,
    this.profileUser,
    this.onTabChanged,
  });

  final String profileUsername;
  final UserListTab initialTab;
  final UserProfile? profileUser;
  final ValueChanged<UserListTab>? onTabChanged;

  @override
  ConsumerState<_UserListSheetBody> createState() => _UserListSheetBodyState();
}

class _TabListState {
  List<UserListItem> users = const <UserListItem>[];
  bool loaded = false;
  bool loading = false;
  bool loadingMore = false;
  bool hasMore = false;
  bool error = false;
  Object? failure;
  String? loadedQuery;
  int requestToken = 0;
  final ScrollController scrollCtrl = ScrollController();
}

class _UserListSheetBodyState extends ConsumerState<_UserListSheetBody> {
  static const int _pageSize = 20;

  late UserListTab _tab = widget.initialTab;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  late final Map<UserListTab, _TabListState> _tabs = {
    UserListTab.followers: _TabListState(),
    UserListTab.following: _TabListState(),
  };

  Timer? _debounce;
  String _appliedQuery = '';

  _TabListState get _active => _tabs[_tab]!;

  @override
  void initState() {
    super.initState();
    for (final entry in _tabs.entries) {
      entry.value.scrollCtrl.addListener(() => _onScroll(entry.key));
    }
    unawaited(_fetchPage(_tab, reset: true));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    for (final tab in _tabs.values) {
      tab.scrollCtrl.dispose();
    }
    super.dispose();
  }

  void _onScroll(UserListTab tab) {
    final s = _tabs[tab]!;
    if (!s.scrollCtrl.hasClients || s.loading || s.loadingMore || !s.hasMore) {
      return;
    }
    final pos = s.scrollCtrl.position;
    if (pos.pixels >= pos.maxScrollExtent - 220) {
      unawaited(_fetchPage(tab, reset: false));
    }
  }

  void _switchTab(UserListTab next) {
    if (_tab == next) return;
    setState(() => _tab = next);
    widget.onTabChanged?.call(next);

    final target = _tabs[next]!;
    final alreadyFresh = target.loaded &&
        !target.error &&
        target.loadedQuery == _appliedQuery;
    final alreadyLoadingSame =
        target.loading && target.loadedQuery == _appliedQuery;
    if (!alreadyFresh && !alreadyLoadingSame) {
      unawaited(
        _fetchPage(
          next,
          reset: true,
          keepExisting: target.loaded && !target.error,
        ),
      );
    }
  }

  void _onSearchChanged(String raw) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), () {
      final trimmed = raw.trim();
      if (trimmed == _appliedQuery) return;
      _appliedQuery = trimmed;
      unawaited(_fetchPage(_tab, reset: true, keepExisting: _active.loaded));
    });
  }

  void _clearSearch() {
    _searchCtrl.clear();
    _debounce?.cancel();
    final changed = _appliedQuery.isNotEmpty;
    _appliedQuery = '';
    if (changed) {
      unawaited(_fetchPage(_tab, reset: true, keepExisting: _active.loaded));
    }
  }

  Future<void> _fetchPage(
    UserListTab tab, {
    required bool reset,
    bool keepExisting = false,
  }) async {
    final s = _tabs[tab]!;
    final query = _appliedQuery;
    final token = ++s.requestToken;
    if (reset) {
      s.loadedQuery = query;
      if (!keepExisting) {
        setState(() {
          s
            ..loading = true
            ..error = false
            ..hasMore = false;
        });
      } else {
        setState(() => s.error = false);
      }
    } else {
      if (s.loadingMore || !s.hasMore) return;
      setState(() => s.loadingMore = true);
    }

    final offset = reset ? 0 : s.users.length;
    final requestedAt = DateTime.now().millisecondsSinceEpoch;
    try {
      final usersApi = ref.read(apiProvider).users;
      final page = tab == UserListTab.followers
          ? await usersApi.getFollowers(
              widget.profileUsername,
              limit: _pageSize,
              offset: offset,
              search: query,
            )
          : await usersApi.getFollowing(
              widget.profileUsername,
              limit: _pageSize,
              offset: offset,
              search: query,
            );
      if (!mounted || token != s.requestToken) return;
      ref.read(followGraphProvider.notifier).seedFromList(page, generatedAtMs: requestedAt);

      final List<UserListItem> merged;
      if (reset) {
        merged = page;
      } else {
        final seen = <(String, String)>{
          for (final e in s.users) (e.id, e.username),
        };
        merged = <UserListItem>[
          ...s.users,
          for (final u in page)
            if (seen.add((u.id, u.username))) u,
        ];
      }
      setState(() {
        s
          ..users = merged
          ..loaded = true
          ..loading = false
          ..loadingMore = false
          ..hasMore = page.length >= _pageSize
          ..error = false;
      });
    } on Object catch (failure) {
      if (!mounted || token != s.requestToken) return;
      setState(() {
        s
          ..loading = false
          ..loadingMore = false
          ..failure = failure
          ..error = reset && s.users.isEmpty;
      });
    }
  }

  void _openProfile(String username) {
    FocusManager.instance.primaryFocus?.unfocus();
    DragSheet.of(context).closeInstantly();
    unawaited(
      context.openPage<void>(
        Routes.userProfile(username),
        effect: PageEffect.centre,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final screenH = MediaQuery.sizeOf(context).height;
    final currentUsername =
        ref.watch(sessionControllerProvider.select((s) => s.user?.username))?.toLowerCase();
    final isOwnProfile = currentUsername != null &&
        currentUsername == widget.profileUsername.toLowerCase();
    final hiddenFromViewer =
        widget.profileUser?.isHiddenFromViewer(isOwnProfile: isOwnProfile) ?? false;

    // DragSheet already constrains maxHeight against status bar + keyboard and
    // supplies the bottom safe inset, so deriving height from constraints
    // avoids double-rebuilding on every keyboard frame.
    return LayoutBuilder(
      builder: (context, constraints) {
        final targetH = (screenH * 0.85).clamp(260.0, constraints.maxHeight);
        return SizedBox(
          height: targetH,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header (acts as a drag handle even when list is scrolled down)
              DragSheetHandle(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 14, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.profileUsername.isNotEmpty
                              ? '@${widget.profileUsername}'
                              : 'Connections',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 17.5,
                            weight: FontWeight.w700,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                      Pressable(
                        onTap: () => DragSheet.of(context).close(),
                        semanticLabel: 'Close',
                        child: SizedBox(
                          width: 34,
                          height: 34,
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.x,
                              size: 19,
                              color: colors.textMuted,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // Tabs
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: colors.borderLight)),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    children: [
                      _TabButton(
                        label: 'Followers',
                        active: _tab == UserListTab.followers,
                        onTap: () => _switchTab(UserListTab.followers),
                      ),
                      _TabButton(
                        label: 'Following',
                        active: _tab == UserListTab.following,
                        onTap: () => _switchTab(UserListTab.following),
                      ),
                    ],
                  ),
                ),
              ),

              // Search bar isolated on its own controller/focus listeners so typing
              // never rebuilds either tab's ListView.
              _UserListSearchBar(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                onChanged: _onSearchChanged,
                onClear: _clearSearch,
              ),

              // Body — keep both tabs mounted in an IndexedStack isolated in a
              // RepaintBoundary so tab indicator motion never repaints list rows.
              Expanded(
                child: RepaintBoundary(
                  child: IndexedStack(
                    index: _tab == UserListTab.followers ? 0 : 1,
                    children: [
                      _buildTabBody(
                        tab: UserListTab.followers,
                        colors: colors,
                        currentUsername: currentUsername,
                        hiddenFromViewer: hiddenFromViewer,
                      ),
                      _buildTabBody(
                        tab: UserListTab.following,
                        colors: colors,
                        currentUsername: currentUsername,
                        hiddenFromViewer: hiddenFromViewer,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTabBody({
    required UserListTab tab,
    required MeetifyyColors colors,
    required String? currentUsername,
    required bool hiddenFromViewer,
  }) {
    final s = _tabs[tab]!;
    final listLabel = tab == UserListTab.followers ? 'followers' : 'following';

    if (s.loading) {
      return const RepaintBoundary(
        child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: RowSkeleton(
            count: 6,
            avatarSize: 42,
            rowPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            label: 'Loading users',
          ),
        ),
      );
    }
    if (!s.loaded && !s.error) {
      return const SizedBox.shrink();
    }
    if (s.error) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Could not load list',
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                retryHint(s.failure),
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (s.users.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MeetifyyIcon(
                MeetifyyIcons.users,
                size: 40,
                color: colors.textMuted.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 12),
              Text(
                hiddenFromViewer
                    ? 'This account is private'
                    : _appliedQuery.isNotEmpty
                        ? 'No matches'
                        : 'No $listLabel yet',
                style: MeetifyyFonts.interStyle(
                  size: 15.5,
                  weight: FontWeight.w700,
                  color: colors.textMain,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                hiddenFromViewer
                    ? 'Follow this account to see who follows them and who they follow.'
                    : _appliedQuery.isNotEmpty
                        ? 'Nobody in $listLabel matches "$_appliedQuery".'
                        : tab == UserListTab.followers
                            ? "When someone follows this account, they'll show up here."
                            : "When this account follows someone, they'll show up here.",
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 13.5,
                  height: 1.4,
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      controller: s.scrollCtrl,
      scrollCacheExtent: const ScrollCacheExtent.pixels(400),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
      itemCount: s.users.length + (s.loadingMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= s.users.length) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Center(child: MeetifyySpinner(size: 18)),
          );
        }
        final user = s.users[index];
        final isSelf = currentUsername != null &&
            user.username.toLowerCase() == currentUsername;
        return _UserListRow(
          key: ValueKey('${tab.name}:${user.id}:${user.username}'),
          user: user,
          isSelf: isSelf,
          onTap: () => _openProfile(user.username),
        );
      },
    );
  }
}

class _UserListSearchBar extends StatelessWidget {
  const _UserListSearchBar({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: ListenableBuilder(
        listenable: Listenable.merge([controller, focusNode]),
        builder: (context, _) {
          final hasText = controller.text.isNotEmpty;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: colors.bgSoft,
              borderRadius: BorderRadius.circular(Radii.full),
              border: Border.all(
                color: focusNode.hasFocus
                    ? colors.primaryInk.withValues(alpha: 0.55)
                    : colors.borderLight,
              ),
            ),
            child: SizedBox(
              height: 40,
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  MeetifyyIcon(
                    MeetifyyIcons.search,
                    size: 16,
                    color: colors.textLight,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      children: [
                        if (!hasText)
                          IgnorePointer(
                            child: Text(
                              'Search',
                              style: MeetifyyFonts.interStyle(
                                size: 14.5,
                                color: colors.textLight,
                              ),
                            ),
                          ),
                        EditableText(
                          controller: controller,
                          focusNode: focusNode,
                          style: MeetifyyFonts.interStyle(
                            size: 14.5,
                            color: colors.textMain,
                          ),
                          cursorColor: colors.primaryInk,
                          backgroundCursorColor: colors.bgSoft,
                          onChanged: onChanged,
                        ),
                      ],
                    ),
                  ),
                  if (hasText)
                    Pressable(
                      onTap: onClear,
                      semanticLabel: 'Clear search',
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Center(
                          child: MeetifyyIcon(
                            MeetifyyIcons.x,
                            size: 14,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: 12),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Expanded(
      child: Pressable(
        onTap: onTap,
        pressedScale: 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                label,
                style: MeetifyyFonts.interStyle(
                  size: 14.5,
                  weight: FontWeight.w600,
                  color: active ? colors.textMain : colors.textMuted,
                ),
              ),
            ),
            // Compositor-only X scale (zero layout passes during tab switches).
            TweenAnimationBuilder<double>(
              tween: Tween<double>(end: active ? 1.0 : 0.0),
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              builder: (context, scaleX, child) => Transform.scale(
                scaleX: scaleX,
                scaleY: 1.0,
                child: child,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.primaryInk,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                ),
                child: const SizedBox(height: 3, width: 64),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UserListRow extends StatelessWidget {
  const _UserListRow({
    super.key,
    required this.user,
    required this.isSelf,
    required this.onTap,
  });

  final UserListItem user;
  final bool isSelf;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Pressable(
      onTap: onTap,
      pressedScale: 0.99,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          children: [
            UserAvatar(
              avatar: user.avatar,
              size: 42,
              name: user.shownName,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          user.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14.6,
                            weight: FontWeight.w600,
                            height: 1.2,
                            color: colors.textMain,
                          ),
                        ),
                      ),
                      if (user.isCampusRep) ...[
                        const SizedBox(width: 4),
                        CollegeRepresentativeBadge(
                          collegeName: user.collegeName,
                          size: CollegeRepresentativeBadge.sm,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '@${user.username}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 12.8,
                      height: 1.2,
                      color: colors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            if (!isSelf) ...[
              const SizedBox(width: 10),
              FollowButton(
                targetUsername: user.username,
                initialFollowing: user.isFollowing,
                initialRequested: user.followRequested,
                size: FollowButtonSize.sm,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
