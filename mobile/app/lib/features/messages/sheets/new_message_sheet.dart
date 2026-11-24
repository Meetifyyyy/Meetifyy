import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/gates/verification_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/conversations_controller.dart';
import '../application/open_direct_message.dart';
import '../domain/conversation_url.dart';
import '../domain/group_membership.dart';

const int _recentLimit = 10;
const int _groupNameMaxLength = 120;

enum _NewMessageStep { pick, name }

/// Opens the Instagram-DM-style two-step New Message / Group sheet (`NewMessageModal.jsx`).
Future<void> showNewMessageSheet(BuildContext context) {
  bool Function() onBackPressed = () => false;
  return showDragSheet<void>(
    context: context,
    semanticLabel: 'New message',
    scrollable: false,
    keyboardDock: false,
    onBack: () => onBackPressed(),
    style: const DragSheetStyle(
      padding: EdgeInsets.fromLTRB(0, 22, 0, 0),
      bottomPadding: 0,
    ),
    builder: (ctx) => _NewMessageSheetBody(
      hostContext: context,
      registerBack: (fn) => onBackPressed = fn,
    ),
  );
}

class _NewMessageSheetBody extends ConsumerStatefulWidget {
  const _NewMessageSheetBody({
    required this.hostContext,
    required this.registerBack,
  });

  final BuildContext hostContext;
  final void Function(bool Function() onBack) registerBack;

  @override
  ConsumerState<_NewMessageSheetBody> createState() =>
      _NewMessageSheetBodyState();
}

class _NewMessageSheetBodyState extends ConsumerState<_NewMessageSheetBody> {
  static final RegExp _wsRegex = RegExp(r'\s+');

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final TextEditingController _groupNameController = TextEditingController();
  final FocusNode _groupNameFocus = FocusNode();

  Timer? _debounce;
  _NewMessageStep _step = _NewMessageStep.pick;
  bool _loading = true;
  bool _creating = false;
  String? _loadError;
  String _createError = '';
  String? _noticeForUserId;
  double _lastKeyboardInset = 0;
  int _loadSeq = 0;

  List<ConnectionUser> _serverUsers = const <ConnectionUser>[];
  final List<ConnectionUser> _selected = <ConnectionUser>[];
  final Set<String> _selectedIds = <String>{};

  @override
  void initState() {
    super.initState();
    widget.registerBack(_handleHardwareBack);
    _searchFocus.addListener(_onFocusChange);
    _groupNameFocus.addListener(_onFocusChange);
    unawaited(_loadUsers('', skipSyncSetState: true));
  }

  void _onFocusChange() {
    if (mounted) setState(() {});
  }

  bool _handleHardwareBack() {
    if (_step == _NewMessageStep.name) {
      _goBack();
      return true;
    }
    return false;
  }

  void _goBack() {
    _unfocusInputs();
    setState(() {
      _step = _NewMessageStep.pick;
      _createError = '';
    });
  }

  void _unfocusInputs() {
    if (_searchFocus.hasFocus) _searchFocus.unfocus();
    if (_groupNameFocus.hasFocus) _groupNameFocus.unfocus();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchFocus
      ..removeListener(_onFocusChange)
      ..dispose();
    _groupNameFocus
      ..removeListener(_onFocusChange)
      ..dispose();
    _searchController.dispose();
    _groupNameController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers(String query, {bool skipSyncSetState = false}) async {
    final seq = ++_loadSeq;
    if (skipSyncSetState) {
      _loading = true;
      _loadError = null;
    } else if (mounted) {
      setState(() {
        _loading = true;
        _loadError = null;
      });
    }
    try {
      final list = await ref
          .read(apiProvider)
          .users
          .getConnections(query: query, audience: 'message', limit: 40);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _serverUsers = list;
        _loading = false;
      });
    } on ApiFailure catch (err) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _loadError =
            err.message.isNotEmpty ? err.message : 'Could not load people';
      });
    } on Object {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _loading = false;
        _loadError = 'Could not load people';
      });
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 220), () {
      if (mounted) unawaited(_loadUsers(value));
    });
  }

  List<ConnectionUser> _eligibleUsers(CurrentUser? self) {
    final needle = _searchController.text.trim().toLowerCase();
    final seen = <String>{};
    final out = <ConnectionUser>[];

    void addIfEligible(ConnectionUser u) {
      if (u.id.isEmpty) return;
      if (self != null &&
          (u.id == self.id ||
              (u.username.isNotEmpty && u.username == self.username))) {
        return;
      }
      if (!seen.add(u.id)) return;
      out.add(u);
    }

    for (final u in _serverUsers) {
      addIfEligible(u);
    }

    if (needle.isNotEmpty) {
      final conversations = ref.read(conversationsProvider).items;
      for (final c in conversations) {
        if (c.isGroup) continue;
        final partner = c.targetUser;
        if (partner == null || partner.id.isEmpty) continue;
        final matches = partner.shownName.toLowerCase().contains(needle) ||
            partner.username.toLowerCase().contains(needle);
        if (!matches) continue;
        addIfEligible(
          ConnectionUser(
            id: partner.id,
            username: partner.username,
            displayName: partner.displayName ?? partner.username,
            avatar: partner.avatar,
            contactable: !c.blocked,
          ),
        );
      }
    }

    return out;
  }

  bool _isSelected(String userId) => _selectedIds.contains(userId);

  void _toggleUser(ConnectionUser user) {
    const maxPicks = maxGroupMembers - 1;
    setState(() {
      if (_selectedIds.remove(user.id)) {
        _selected.removeWhere((u) => u.id == user.id);
      } else if (_selected.length < maxPicks) {
        _selectedIds.add(user.id);
        _selected.add(user);
      }
    });
  }

  String _firstName(ConnectionUser user) {
    final raw = user.shownName.trim();
    if (raw.isEmpty) return user.username;
    return raw.split(_wsRegex).first;
  }

  Future<void> _handlePrimary() async {
    if (_selected.isEmpty) return;
    if (_selected.length == 1) {
      await _openDm(_selected.first);
      return;
    }
    _unfocusInputs();
    setState(() {
      _step = _NewMessageStep.name;
      _createError = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _step == _NewMessageStep.name) {
        _groupNameFocus.requestFocus();
      }
    });
  }

  Future<void> _openDm(ConnectionUser user) async {
    final navContext =
        widget.hostContext.mounted ? widget.hostContext : context;
    final router = GoRouter.maybeOf(navContext) ?? GoRouter.maybeOf(context);
    DragSheet.maybeOf(context)?.close();
    if (navContext.mounted) {
      await openDirectMessage(
        navContext,
        ref,
        targetUserId: user.id,
        partner: user.toPartner(),
      );
    } else if (router != null) {
      await router.push<void>(
        '${Routes.messages}/new?user=${Uri.encodeQueryComponent(user.id)}',
      );
    }
  }

  /// One key per group, kept across "Try again" (useMessageActions.js).
  final SubmissionKey _groupKey = SubmissionKey();

  Future<void> _createGroup() async {
    final trimmed = _groupNameController.text.trim();
    if (trimmed.isEmpty || _creating) return;

    final self = ref.read(sessionControllerProvider).user;
    if (self?.isVerified != true) {
      await showVerificationSheet(
        context,
        message: 'Verify your account to create a group chat.',
        isPending: self?.isVerificationPending ?? false,
      );
      return;
    }

    setState(() {
      _creating = true;
      _createError = '';
    });
    try {
      final userIds = [for (final u in _selected) u.id];
      final created = await ref.read(apiProvider).messages.createGroup(
            name: trimmed,
            userIds: userIds,
            idempotencyKey: _groupKey.keyFor({'name': trimmed, 'userIds': userIds}),
          );
      _groupKey.done();
      if (!mounted) return;
      final nav = GoRouter.maybeOf(context);
      ref.read(conversationsProvider.notifier).upsertConversation(created);
      DragSheet.maybeOf(context)?.close();
      unawaited(ref.read(conversationsProvider.notifier).refresh());
      if (nav != null && created.canonicalId.isNotEmpty) {
        unawaited(nav.push<void>(generateConversationUrl(created)));
      }
    } on ApiFailure catch (err) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _createError = err.message.isNotEmpty
            ? err.message
            : "Couldn't create the group. Try again.";
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _createError = "Couldn't create the group. Try again.";
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final viewBottom = MediaQuery.viewPaddingOf(context).bottom;
    final size = MediaQuery.sizeOf(context);
    final self = ref.watch(sessionControllerProvider.select((s) => s.user));

    final keyboardInset = math.max(
      KeyboardInset.of(context),
      MediaQuery.viewInsetsOf(context).bottom,
    );
    if (_lastKeyboardInset > 0 && keyboardInset == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _unfocusInputs();
      });
    }
    _lastKeyboardInset = keyboardInset;

    final preferredHeight = math.min(680.0, size.height * 0.84);
    final visibleUsers = _eligibleUsers(self);
    final searching = _searchController.text.trim().isNotEmpty;
    final recentUsers = searching
        ? const <ConnectionUser>[]
        : visibleUsers.where((u) => u.contactable).take(_recentLimit).toList();
    const maxPicks = maxGroupMembers - 1;
    final atLimit = _selected.length >= maxPicks;

    return LayoutBuilder(
      builder: (context, constraints) {
        final targetHeight = constraints.hasBoundedHeight
            ? math.min(preferredHeight, constraints.maxHeight)
            : preferredHeight;
        return SizedBox(
          height: targetHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 2, 14, 6),
                child: Row(
                  children: [
                    if (_step == _NewMessageStep.name)
                      Pressable(
                        onTap: _goBack,
                        semanticLabel: 'Back',
                        pressedScale: 0.94,
                        child: SizedBox.square(
                          dimension: 36,
                          child: Center(
                            child: MeetifyyIcon(
                              MeetifyyIcons.chevronLeft,
                              size: 20,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      )
                    else
                      const SizedBox.square(dimension: 36),
                    Expanded(
                      child: Text(
                        _step == _NewMessageStep.name
                            ? 'Name your group'
                            : 'New message',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MeetifyyFonts.interStyle(
                          size: 16.8,
                          weight: FontWeight.w700,
                          color: colors.textMain,
                        ).copyWith(letterSpacing: -0.2),
                      ),
                    ),
                    const SizedBox.square(dimension: 36),
                  ],
                ),
              ),
              if (_step == _NewMessageStep.pick) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                  child: TapRegion(
                    onTapOutside: (_) {
                      if (_searchFocus.hasFocus) _searchFocus.unfocus();
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _searchFocus.requestFocus,
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: _searchFocus.hasFocus
                              ? colors.bgWhite
                              : colors.actionSecondaryBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _searchFocus.hasFocus
                                ? colors.primary.withValues(alpha: 0.5)
                                : const Color(0x00000000),
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            MeetifyyIcon(
                              MeetifyyIcons.search,
                              size: 16,
                              color: colors.textLight,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Stack(
                                alignment: Alignment.centerLeft,
                                children: [
                                  if (_searchController.text.isEmpty)
                                    IgnorePointer(
                                      child: Text(
                                        'Search...',
                                        style: MeetifyyFonts.interStyle(
                                          size: 15.2,
                                          color: colors.textLight,
                                        ),
                                      ),
                                    ),
                                  EditableText(
                                    controller: _searchController,
                                    focusNode: _searchFocus,
                                    maxLines: 1,
                                    textInputAction: TextInputAction.search,
                                    onChanged: (v) {
                                      setState(() {});
                                      _onQueryChanged(v);
                                    },
                                    onSubmitted: (_) => _searchFocus.unfocus(),
                                    style: MeetifyyFonts.interStyle(
                                      size: 15.2,
                                      color: colors.textMain,
                                    ),
                                    cursorColor: colors.primary,
                                    backgroundCursorColor: colors.primary,
                                  ),
                                ],
                              ),
                            ),
                            if (_searchController.text.isNotEmpty)
                              Pressable(
                                onTap: () {
                                  _searchController.clear();
                                  setState(() {});
                                  unawaited(_loadUsers(''));
                                  _searchFocus.requestFocus();
                                },
                                semanticLabel: 'Clear search',
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: colors.actionSecondaryBgActive,
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.x,
                                    size: 12,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: NotificationListener<ScrollStartNotification>(
                    onNotification: (n) {
                      if (n.dragDetails != null && _searchFocus.hasFocus) {
                        _searchFocus.unfocus();
                      }
                      return false;
                    },
                    child: _buildPickBody(
                      colors: colors,
                      searching: searching,
                      recentUsers: recentUsers,
                      visibleUsers: visibleUsers,
                      atLimit: atLimit,
                      extraBottomPadding: 0,
                    ),
                  ),
                ),
                if (_selected.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                    decoration: BoxDecoration(
                      color: colors.bgWhite,
                      border: Border(
                        top: BorderSide(color: colors.borderLight),
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (atLimit)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'A group can have up to $maxGroupMembers members, you included.',
                              textAlign: TextAlign.center,
                              style: MeetifyyFonts.interStyle(
                                size: 13,
                                height: 1.4,
                                color: colors.textMuted,
                              ),
                            ),
                          ),
                        SizedBox(
                          width: double.infinity,
                          child: ActionButton(
                            label: _selected.length == 1
                                ? 'Chat with ${_firstName(_selected.first)}'
                                : 'Create group · ${_selected.length}',
                            onPressed: () => unawaited(_handlePrimary()),
                          ),
                        ),
                      ],
                    ),
                  ),
              ] else ...[
                Expanded(
                  child: _buildNameStep(
                    colors: colors,
                    kbLift: 0,
                    viewBottom: viewBottom,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildPickBody({
    required MeetifyyColors colors,
    required bool searching,
    required List<ConnectionUser> recentUsers,
    required List<ConnectionUser> visibleUsers,
    required bool atLimit,
    required double extraBottomPadding,
  }) {
    if (_loading && visibleUsers.isEmpty) {
      return ListView.builder(
        padding: EdgeInsets.fromLTRB(20, 16, 20, 16 + extraBottomPadding),
        itemCount: 6,
        itemBuilder: (_, _) => const _UserSkeletonRow(),
      );
    }

    if (_loadError != null && visibleUsers.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 24, 24, 24 + extraBottomPadding),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _loadError!,
                textAlign: TextAlign.center,
                style: MeetifyyFonts.interStyle(
                  size: 14.4,
                  color: colors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              ActionButton(
                label: 'Try again',
                tone: ActionButtonTone.secondary,
                onPressed: () =>
                    unawaited(_loadUsers(_searchController.text.trim())),
              ),
            ],
          ),
        ),
      );
    }

    return CustomScrollView(
      slivers: [
        if (!searching && recentUsers.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                  child: Text(
                    'Recent',
                    style: MeetifyyFonts.interStyle(
                      size: 13.6,
                      weight: FontWeight.w600,
                      color: colors.textMuted,
                    ),
                  ),
                ),
                SizedBox(
                  // 94 at the default font size, plus what the first-name line
                  // grows by (Inter's line is 1.21 em), so it is never clipped
                  // (D-099).
                  height: 94 +
                      MeetifyyFonts.scaledLine(MediaQuery.textScalerOf(context), size: 12, height: 1.21) -
                      12 * 1.21,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                    itemCount: recentUsers.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 4),
                    itemBuilder: (context, index) {
                      final user = recentUsers[index];
                      final on = _isSelected(user.id);
                      return Pressable(
                        onTap: () => _toggleUser(user),
                        semanticLabel: user.shownName,
                        pressedScale: 0.96,
                        child: SizedBox(
                          width: 68,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 2,
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 180),
                                      width: 56,
                                      height: 56,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        boxShadow: on
                                            ? [
                                                BoxShadow(
                                                  color: colors.bgWhite,
                                                  spreadRadius: 2,
                                                ),
                                                BoxShadow(
                                                  color: colors.primary,
                                                  spreadRadius: 4,
                                                ),
                                              ]
                                            : const <BoxShadow>[],
                                      ),
                                      child: UserAvatar(
                                        avatar: user.avatar,
                                        size: 56,
                                        name: user.shownName,
                                      ),
                                    ),
                                    if (on)
                                      Positioned(
                                        right: -2,
                                        bottom: -2,
                                        child: _SelectMark(
                                          selected: true,
                                          size: 20,
                                          ringColor: colors.bgWhite,
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _firstName(user),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 12,
                                    weight:
                                        on ? FontWeight.w600 : FontWeight.w400,
                                    color: on
                                        ? colors.textMain
                                        : colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
            child: Text(
              searching ? 'Results' : 'All people',
              style: MeetifyyFonts.interStyle(
                size: 13.6,
                weight: FontWeight.w600,
                color: colors.textMuted,
              ),
            ),
          ),
        ),
        if (visibleUsers.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                24,
                36,
                24,
                36 + extraBottomPadding,
              ),
              child: _loading
                  ? const Center(child: MeetifyySpinner(size: 22))
                  : Text(
                      searching
                          ? 'No accounts found matching "${_searchController.text.trim()}".'
                          : 'People you follow and message will appear here. Search to find anyone else.',
                      textAlign: TextAlign.center,
                      style: MeetifyyFonts.interStyle(
                        size: 14.4,
                        color: colors.textMuted,
                      ),
                    ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.only(bottom: 16 + extraBottomPadding),
            sliver: SliverList.builder(
              itemCount: visibleUsers.length,
              addAutomaticKeepAlives: false,
              itemBuilder: (context, index) {
                final user = visibleUsers[index];
                final isSelected = _isSelected(user.id);
                return _PeopleListRow(
                  key: ValueKey('nm-${user.id}'),
                  user: user,
                  selected: isSelected,
                  dimmed: !user.contactable || (!isSelected && atLimit),
                  showNotice:
                      !user.contactable && _noticeForUserId == user.id,
                  onTap: () {
                    if (!user.contactable) {
                      setState(() {
                        _noticeForUserId =
                            _noticeForUserId == user.id ? null : user.id;
                      });
                    } else {
                      _toggleUser(user);
                    }
                  },
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildNameStep({
    required MeetifyyColors colors,
    required double kbLift,
    required double viewBottom,
  }) {
    final trimmed = _groupNameController.text.trim();
    final canCreate = trimmed.isNotEmpty && !_creating;
    final namesPreview = [
      _selected.take(3).map(_firstName).join(', '),
      if (_selected.length > 3) ' and ${_selected.length - 3} more',
    ].join();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + kbLift),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 12, bottom: 10),
                  child: Center(
                    child: _MemberAvatarStack(
                      users: _selected,
                      ringColor: colors.bgWhite,
                    ),
                  ),
                ),
                Text(
                  namesPreview,
                  textAlign: TextAlign.center,
                  style: MeetifyyFonts.interStyle(
                    size: 14,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'Group name',
                  style: MeetifyyFonts.interStyle(
                    size: 13.1,
                    weight: FontWeight.w600,
                    color: colors.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                TapRegion(
                  onTapOutside: (_) {
                    if (_groupNameFocus.hasFocus) _groupNameFocus.unfocus();
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _groupNameFocus.requestFocus,
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      decoration: BoxDecoration(
                        color: _groupNameFocus.hasFocus
                            ? colors.bgWhite
                            : colors.actionSecondaryBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _createError.isNotEmpty
                              ? colors.danger.withValues(alpha: 0.6)
                              : _groupNameFocus.hasFocus
                                  ? colors.primary.withValues(alpha: 0.5)
                                  : const Color(0x00000000),
                          width: 1.5,
                        ),
                      ),
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          if (_groupNameController.text.isEmpty)
                            IgnorePointer(
                              child: Text(
                                'E.g., Weekend Hike',
                                style: MeetifyyFonts.interStyle(
                                  size: 16,
                                  color: colors.textLight,
                                ),
                              ),
                            ),
                          EditableText(
                            controller: _groupNameController,
                            focusNode: _groupNameFocus,
                            maxLines: 1,
                            textInputAction: TextInputAction.done,
                            onChanged: (value) {
                              if (value.length > _groupNameMaxLength) {
                                _groupNameController.text =
                                    value.substring(0, _groupNameMaxLength);
                                _groupNameController.selection =
                                    const TextSelection.collapsed(
                                  offset: _groupNameMaxLength,
                                );
                              }
                              setState(() => _createError = '');
                            },
                            onSubmitted: (_) {
                              if (canCreate) unawaited(_createGroup());
                            },
                            style: MeetifyyFonts.interStyle(
                              size: 16,
                              color: colors.textMain,
                            ),
                            cursorColor: colors.primary,
                            backgroundCursorColor: colors.primary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (_createError.isNotEmpty)
                      Expanded(
                        child: Text(
                          _createError,
                          style: MeetifyyFonts.interStyle(
                            size: 12,
                            color: colors.danger,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                    Text(
                      '${_groupNameController.text.length}/$_groupNameMaxLength',
                      style: MeetifyyFonts.interStyle(
                        size: 12,
                        color: colors.textLight,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: ActionButton(
              label: _creating ? 'Creating…' : 'Create group',
              onPressed: canCreate ? () => unawaited(_createGroup()) : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _PeopleListRow extends StatelessWidget {
  const _PeopleListRow({
    super.key,
    required this.user,
    required this.selected,
    required this.dimmed,
    required this.showNotice,
    required this.onTap,
  });

  final ConnectionUser user;
  final bool selected;
  final bool dimmed;
  final bool showNotice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Pressable(
            onTap: onTap,
            pressedScale: 0.985,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Opacity(
                    opacity: user.contactable ? 1.0 : 0.55,
                    child: UserAvatar(
                      avatar: user.avatar,
                      size: 44,
                      name: user.shownName,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          user.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 15,
                            weight: FontWeight.w600,
                            color: user.contactable
                                ? colors.textMain
                                : colors.textMain.withValues(alpha: 0.55),
                          ),
                        ),
                        Text(
                          '@${user.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 13.1,
                            color: user.contactable
                                ? colors.textLight
                                : colors.textLight.withValues(alpha: 0.55),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (!user.contactable)
                    SizedBox.square(
                      dimension: 24,
                      child: Center(
                        child: MeetifyyIcon(
                          MeetifyyIcons.info,
                          size: 20,
                          color: colors.textMuted,
                        ),
                      ),
                    )
                  else
                    _SelectMark(
                      selected: selected,
                      borderColor: dimmed && !selected
                          ? colors.borderDark.withValues(alpha: 0.35)
                          : null,
                    ),
                ],
              ),
            ),
          ),
        ),
        if (showNotice)
          Container(
            margin: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.actionSecondaryBgActive,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${user.shownName} hasn’t verified their account yet, so they can’t receive messages. You’ll be able to message them once their verification is complete.',
              style: MeetifyyFonts.interStyle(
                size: 13,
                height: 1.45,
                color: colors.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

class _SelectMark extends StatelessWidget {
  const _SelectMark({
    required this.selected,
    this.size = 22,
    this.ringColor,
    this.borderColor,
  });

  final bool selected;
  final double size;
  final Color? ringColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 150),
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: selected ? colors.primary : null,
        shape: BoxShape.circle,
        border: Border.all(
          color: ringColor ??
              borderColor ??
              (selected ? colors.primary : colors.borderDark),
          width: 2,
        ),
      ),
      child: selected
          ? const Center(
              child: MeetifyyIcon(
                MeetifyyIcons.check,
                size: 12,
                color: Color(0xFFFFFFFF),
              ),
            )
          : null,
    );
  }
}

class _MemberAvatarStack extends StatelessWidget {
  const _MemberAvatarStack({
    required this.users,
    required this.ringColor,
  });

  final List<ConnectionUser> users;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final shown = users.take(5).toList();
    final extra = users.length - shown.length;
    final totalItems = shown.length + (extra > 0 ? 1 : 0);
    if (totalItems == 0) return const SizedBox.shrink();

    const itemSize = 52.0;
    const step = 40.0; // 52 - 12px overlap
    final width = itemSize + (totalItems - 1) * step;

    return SizedBox(
      width: width,
      height: itemSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: i * step,
              top: 0,
              child: Container(
                width: itemSize,
                height: itemSize,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ringColor, width: 3),
                ),
                child: ClipOval(
                  child: UserAvatar(
                    avatar: shown[i].avatar,
                    size: itemSize - 6,
                    name: shown[i].shownName,
                  ),
                ),
              ),
            ),
          if (extra > 0)
            Positioned(
              left: shown.length * step,
              top: 0,
              child: Container(
                width: itemSize,
                height: itemSize,
                decoration: BoxDecoration(
                  color: colors.actionSecondaryBgActive,
                  shape: BoxShape.circle,
                  border: Border.all(color: ringColor, width: 3),
                ),
                alignment: Alignment.center,
                child: Text(
                  '+$extra',
                  style: MeetifyyFonts.interStyle(
                    size: 13.6,
                    weight: FontWeight.w700,
                    color: colors.textMain,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _UserSkeletonRow extends StatelessWidget {
  const _UserSkeletonRow();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Skeleton.circle(size: 44),
          SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Skeleton.text(width: 140, height: 14),
                SizedBox(height: 6),
                Skeleton.text(width: 96, height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
