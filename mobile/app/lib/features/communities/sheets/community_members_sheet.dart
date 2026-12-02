import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/badges/college_rep_badge.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/community_detail_controller.dart';
import '../domain/community_meta.dart';
import 'moderation_sheets.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// Opens the searchable Members drag sheet (`CommunityMembersModal.jsx`) with
/// live role badges, profile navigation, and Owner/Moderator/Member actions.
Future<void> showCommunityMembersSheet(
  BuildContext context, {
  required String communityId,
}) {
  return showDragSheet<void>(
    context: context,
    scrollable: false,
    handle: false,
    semanticLabel: 'Community members',
    style: const DragSheetStyle(
      padding: EdgeInsets.zero,
      bottomPadding: 0,
      topRadius: Radii.postCard,
      dialogWidth: 440,
      dialogPadding: EdgeInsets.zero,
    ),
    builder: (sheetCtx) => _CommunityMembersSheetBody(
      communityId: communityId,
      onClose: () => DragSheet.of(sheetCtx).close(),
    ),
  );
}

class _CommunityMembersSheetBody extends ConsumerStatefulWidget {
  const _CommunityMembersSheetBody({
    required this.communityId,
    required this.onClose,
  });

  final String communityId;
  final VoidCallback onClose;

  @override
  ConsumerState<_CommunityMembersSheetBody> createState() =>
      _CommunityMembersSheetBodyState();
}

class _CommunityMembersSheetBodyState
    extends ConsumerState<_CommunityMembersSheetBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  final Set<String> _reportedIds = <String>{};

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<CommunityMember> _resolvedMembers(CommunityDetail? comm, CurrentUser? me) {
    if (comm == null) return const <CommunityMember>[];
    if (comm.members.isNotEmpty) {
      return sortCommunityMembers(comm.members, ownerId: comm.ownerId);
    }
    if (comm.ownerId == null) return const <CommunityMember>[];
    final ownerRef = comm.owner ??
        (me != null && me.id == comm.ownerId
            ? CommunityUserRef(
                id: me.id,
                username: me.username,
                displayName: me.displayName ?? me.username,
                avatar: me.avatar,
                isCampusRep: me.isCampusRep,
              )
            : CommunityUserRef(
                id: comm.ownerId!,
                username: '',
                displayName: 'Owner',
              ));
    return [
      CommunityMember(
        userId: comm.ownerId!,
        communityId: comm.id,
        role: 'OWNER',
        user: ownerRef,
      ),
    ];
  }

  Future<void> _confirmRemove(
    CommunityDetailController ctrl,
    CommunityMember member,
  ) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Remove Member',
      description: 'They will be removed and temporarily banned for 7 days.',
      confirmText: 'Remove',
      cancelText: 'Cancel',
      destructive: true,
      icon: MeetifyyIcons.userX,
    );
    if (!confirmed || !mounted) return;
    await ctrl.removeMember(member);
  }

  Future<void> _confirmTransferOwner(
    CommunityDetailController ctrl,
    CommunityMember member,
  ) async {
    final transferred = await showDragSheet<bool>(
      context: context,
      centered: true,
      handle: false,
      drag: false,
      dismissible: true,
      semanticLabel: 'Transfer ownership confirmation',
      style: const DragSheetStyle(
        dialogWidth: 420,
        dialogPadding: EdgeInsets.all(24),
      ),
      builder: (sheetCtx) => _TransferOwnershipBody(
        memberName: member.shownName,
        onConfirm: () => ctrl.transferOwnership(member),
        onCancel: () => Navigator.of(sheetCtx).pop(false),
        onSuccess: () => Navigator.of(sheetCtx).pop(true),
      ),
    );
    if (transferred == true && mounted) {
      widget.onClose();
    }
  }

  Future<void> _confirmBlock(
    CommunityDetailController ctrl,
    CommunityMember member,
  ) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: 'Block ${member.shownName}?',
      description:
          "They won't be able to see your posts, message you, or find your profile.",
      confirmText: 'Block',
      cancelText: 'Cancel',
      destructive: true,
      icon: MeetifyyIcons.shieldOff,
    );
    if (!confirmed || !mounted) return;
    await ctrl.blockMember(member);
  }

  Future<void> _openMemberReport(CommunityMember member) async {
    final ok = await showReportSheet(
      context: context,
      targetType: ReportTargetType.user,
      targetId: member.userId,
      targetTitle: member.shownName,
      targetSubtitle: member.username.isNotEmpty ? '@${member.username}' : null,
    );
    if (ok == true && mounted) {
      setState(() => _reportedIds.add(member.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final me = ref.watch(sessionControllerProvider.select((s) => s.user));
    final state = ref.watch(communityDetailProvider(widget.communityId));
    final ctrl = ref.read(communityDetailProvider(widget.communityId).notifier);
    final comm = state.community;
    final all = _resolvedMembers(comm, me);
    final rawQ = _query.trim();
    final q = rawQ.replaceFirst(RegExp(r'^@+'), '').toLowerCase();
    final filtered = q.isEmpty
        ? all
        : [
            for (final m in all)
              if (m.shownName.toLowerCase().contains(q) ||
                  m.username.toLowerCase().contains(q) ||
                  (m.user.branch ?? '').toLowerCase().contains(q))
                m,
          ];

    final viewerIsOwner = comm != null &&
        ((me != null && comm.ownerId == me.id) || comm.userRole == 'OWNER');
    final viewerIsMod = comm != null &&
        (viewerIsOwner ||
            comm.userRole == 'MODERATOR' ||
            comm.userRole == 'ADMIN');
    final screenSize = MediaQuery.sizeOf(context);
    final isDialog = screenSize.width >= LayoutTokens.compactMaxWidth;

    return LayoutBuilder(
      builder: (context, constraints) {
        final desiredH = isDialog
            ? math.min(screenSize.height * 0.76, 580.0)
            : screenSize.height * 0.85;
        final minH = math.min(260.0, constraints.maxHeight);
        final sheetH = desiredH.clamp(minH, constraints.maxHeight);

        return SizedBox(
          height: sheetH,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header (acts as a drag handle on phones even when the list is scrolled)
              DragSheetHandle(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isDialog)
                      Padding(
                        padding: const EdgeInsets.only(top: 10, bottom: 2),
                        child: Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.sheetHandle,
                              borderRadius: const BorderRadius.all(Radius.circular(2)),
                            ),
                            child: const SizedBox(width: 40, height: 4),
                          ),
                        ),
                      ),
                    Container(
                      padding: isDialog
                          ? const EdgeInsets.fromLTRB(20, 18, 14, 14)
                          : const EdgeInsets.fromLTRB(20, 8, 14, 12),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(color: colors.borderLight),
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Members',
                              style: MeetifyyFonts.interStyle(
                                size: 18,
                                weight: FontWeight.w700,
                                color: colors.textMain,
                              ),
                            ),
                          ),
                          Pressable(
                            onTap: widget.onClose,
                            semanticLabel: 'Close',
                            child: SizedBox.square(
                              dimension: 34,
                              child: Center(
                                child: MeetifyyIcon(
                                  MeetifyyIcons.x,
                                  size: 20,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                child: GestureDetector(
                  onTap: _searchFocus.requestFocus,
                  child: ListenableBuilder(
                    listenable: _searchFocus,
                    builder: (context, _) => Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: colors.bgSoft,
                        borderRadius: BorderRadius.circular(Radii.full),
                        border: Border.all(
                          color: _searchFocus.hasFocus
                              ? colors.primary.withValues(alpha: 0.5)
                              : colors.borderLight,
                        ),
                      ),
                      child: Row(
                        children: [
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
                                if (_query.isEmpty)
                                  IgnorePointer(
                                    child: Text(
                                      'Search members',
                                      style: MeetifyyFonts.interStyle(
                                        size: 14.5,
                                        color: colors.textLight,
                                      ),
                                    ),
                                  ),
                                EditableText(
                                  controller: _searchCtrl,
                                  focusNode: _searchFocus,
                                  style: MeetifyyFonts.interStyle(
                                    size: 14.5,
                                    color: colors.textMain,
                                  ),
                                  cursorColor: colors.primary,
                                  selectionColor:
                                      colors.primary.withValues(alpha: 0.25),
                                  backgroundCursorColor: colors.bgSoft,
                                  onChanged: (v) => setState(() => _query = v),
                                ),
                              ],
                            ),
                          ),
                          if (_query.isNotEmpty)
                            Pressable(
                              onTap: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                              semanticLabel: 'Clear member search',
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: colors.bgWhite,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: colors.borderLight),
                                ),
                                child: Center(
                                  child: MeetifyyIcon(
                                    MeetifyyIcons.x,
                                    size: 14,
                                    color: colors.textMuted,
                                  ),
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
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 32,
                          ),
                          child: q.isEmpty
                              ? Text(
                                  'No members found.',
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 14,
                                    color: colors.textMuted,
                                  ),
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'No matches',
                                      textAlign: TextAlign.center,
                                      style: MeetifyyFonts.interStyle(
                                        size: 15,
                                        weight: FontWeight.w700,
                                        color: colors.textMain,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'No member matches “$rawQ”.',
                                      textAlign: TextAlign.center,
                                      style: MeetifyyFonts.interStyle(
                                        size: 13.5,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(12, 6, 12, 16),
                        itemCount: filtered.length,
                        separatorBuilder: (context, index) =>
                            const SizedBox(height: 2),
                        itemBuilder: (context, index) {
                          final m = filtered[index];
                          final isSelf = me != null && m.userId == me.id;
                          final isTargetOwner = m.role == 'OWNER' ||
                              (comm?.ownerId != null &&
                                  m.userId == comm!.ownerId);
                          final isTargetMod = !isTargetOwner &&
                              (m.role == 'MODERATOR' || m.role == 'ADMIN');
                          final busy =
                              state.removingMemberIds.contains(m.userId) ||
                                  state.promotingMemberIds.contains(m.userId);
                          final reported = _reportedIds.contains(m.userId);

                          final canRemove = !isSelf &&
                              !isTargetOwner &&
                              (viewerIsOwner || (viewerIsMod && !isTargetMod));

                          final academicParts = <String>[
                            if ((m.user.branch ?? '').isNotEmpty)
                              m.user.branch!,
                            if ((m.user.year ?? '').isNotEmpty) m.user.year!,
                          ];
                          final academicLine = academicParts.join(' • ');

                          return Padding(
                            padding: const EdgeInsets.only(left: 8, right: 2),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Pressable(
                                    onTap: m.username.isEmpty
                                        ? null
                                        : () {
                                            final username = m.username;
                                            FocusManager
                                                .instance.primaryFocus
                                                ?.unfocus();
                                            DragSheet.of(context)
                                                .closeInstantly();
                                            unawaited(
                                              context.openPage<void>(
                                                Routes.userProfile(username),
                                                effect: PageEffect.centre,
                                              ),
                                            );
                                          },
                                    pressedScale: 0.99,
                                    semanticLabel: m.shownName,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          Stack(
                                            clipBehavior: Clip.none,
                                            children: [
                                              UserAvatar(
                                                avatar: m.avatar,
                                                size: 46,
                                                name: m.shownName,
                                              ),
                                              if (m.user.isCampusRep)
                                                Positioned(
                                                  right: -2,
                                                  bottom: -2,
                                                  child:
                                                      CollegeRepresentativeBadge(
                                                    collegeName:
                                                        m.user.collegeName,
                                                    // The modal's slot CSS: 20 px (0.97 zoom), no margin.
                                                    size: 20 * 0.97,
                                                    inline: false,
                                                  ),
                                                ),
                                            ],
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  children: [
                                                    Flexible(
                                                      child: Text(
                                                        m.shownName,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: MeetifyyFonts
                                                            .interStyle(
                                                          size: 14.5,
                                                          weight:
                                                              FontWeight.w600,
                                                          height: 1.25,
                                                          color:
                                                              colors.textMain,
                                                        ),
                                                      ),
                                                    ),
                                                    if (isTargetOwner ||
                                                        isTargetMod) ...[
                                                      const SizedBox(width: 6),
                                                      _RoleBadge(
                                                        label: isTargetOwner
                                                            ? 'Owner'
                                                            : 'Moderator',
                                                        isOwner: isTargetOwner,
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                                if (m.username.isNotEmpty) ...[
                                                  const SizedBox(height: 1.5),
                                                  Text(
                                                    '@${m.username}',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: MeetifyyFonts
                                                        .interStyle(
                                                      size: 12.6,
                                                      height: 1.25,
                                                      color: colors.textMuted,
                                                    ),
                                                  ),
                                                ],
                                                if (academicLine
                                                    .isNotEmpty) ...[
                                                  const SizedBox(height: 1.5),
                                                  Text(
                                                    academicLine,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: MeetifyyFonts
                                                        .interStyle(
                                                      size: 12,
                                                      height: 1.25,
                                                      color: colors.textMuted,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (!isSelf) ...[
                                  const SizedBox(width: 6),
                                  PopoverMenuAnchor(
                                    semanticLabel: 'Actions for ${m.shownName}',
                                    menuChildren: [
                                      if (viewerIsOwner && !isTargetOwner) ...[
                                        PopoverMenuItem(
                                          label: isTargetMod
                                              ? 'Remove as moderator'
                                              : 'Make moderator',
                                          icon: isTargetMod
                                              ? MeetifyyIcons.shieldMinus
                                              : MeetifyyIcons.shieldPlus,
                                          enabled: !busy,
                                          onSelected: () {
                                            if (isTargetMod) {
                                              unawaited(
                                                ctrl.setMemberRole(m, 'MEMBER'),
                                              );
                                            } else {
                                              unawaited(
                                                showPromoteModeratorSheet(
                                                  context,
                                                  memberName: m.shownName,
                                                  onConfirm: () =>
                                                      ctrl.setMemberRole(
                                                    m,
                                                    'MODERATOR',
                                                  ),
                                                ),
                                              );
                                            }
                                          },
                                        ),
                                        PopoverMenuItem(
                                          label: 'Make owner',
                                          icon: MeetifyyIcons.userCheck,
                                          enabled: !busy,
                                          onSelected: () => unawaited(
                                            _confirmTransferOwner(ctrl, m),
                                          ),
                                        ),
                                      ],
                                      if (canRemove)
                                        PopoverMenuItem(
                                          label: 'Remove',
                                          icon: MeetifyyIcons.userX,
                                          danger: true,
                                          enabled: !busy,
                                          onSelected: () =>
                                              unawaited(_confirmRemove(ctrl, m)),
                                        ),
                                      PopoverMenuItem(
                                        label: 'Block',
                                        icon: MeetifyyIcons.ban,
                                        onSelected: () =>
                                            unawaited(_confirmBlock(ctrl, m)),
                                      ),
                                      PopoverMenuItem(
                                        label: reported ? 'Reported' : 'Report',
                                        icon: MeetifyyIcons.flag,
                                        enabled: !reported,
                                        onSelected: () =>
                                            unawaited(_openMemberReport(m)),
                                      ),
                                    ],
                                    builder: (ctx, menu) => Pressable(
                                      onTap: menu.toggle,
                                      semanticLabel: 'Member actions',
                                      child: SizedBox.square(
                                        dimension: 34,
                                        child: Center(
                                          child: busy
                                              ? const MeetifyySpinner(size: 14)
                                              : MeetifyyIcon(
                                                  menuLinesIcon,
                                                  size: 18,
                                                  color: colors.textMuted,
                                                ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TransferOwnershipBody extends StatefulWidget {
  const _TransferOwnershipBody({
    required this.memberName,
    required this.onConfirm,
    required this.onCancel,
    required this.onSuccess,
  });

  final String memberName;
  final Future<bool> Function() onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onSuccess;

  @override
  State<_TransferOwnershipBody> createState() => _TransferOwnershipBodyState();
}

class _TransferOwnershipBodyState extends State<_TransferOwnershipBody> {
  bool _busy = false;

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await widget.onConfirm();
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      widget.onSuccess();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: colors.primary.withValues(alpha: 0.12),
            shape: BoxShape.circle,
          ),
          child: Center(
            child: MeetifyyIcon(
              MeetifyyIcons.userCheck,
              size: 24,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Make ${widget.memberName} the owner?',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 17.5,
            weight: FontWeight.w700,
            height: 1.3,
            color: colors.textMain,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${widget.memberName} will be able to edit and delete this community and manage its moderators. You will stay on as a moderator and can then leave.',
          textAlign: TextAlign.center,
          style: MeetifyyFonts.interStyle(
            size: 13.8,
            height: 1.45,
            color: colors.textMuted,
          ),
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: Pressable(
                enabled: !_busy,
                onTap: widget.onCancel,
                semanticLabel: 'Cancel',
                child: Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: colors.bgSoft,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.border),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'Cancel',
                    style: MeetifyyFonts.interStyle(
                      size: 14.5,
                      weight: FontWeight.w600,
                      color: colors.textMain,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Pressable(
                enabled: !_busy,
                onTap: () => unawaited(_submit()),
                semanticLabel: 'Make owner',
                child: Opacity(
                  opacity: _busy ? 0.65 : 1.0,
                  child: Container(
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primary,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _busy ? 'Transferring…' : 'Make owner',
                      style: MeetifyyFonts.interStyle(
                        size: 14.5,
                        weight: FontWeight.w600,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RoleBadge extends StatelessWidget {
  const _RoleBadge({required this.label, required this.isOwner});

  final String label;
  final bool isOwner;

  @override
  Widget build(BuildContext context) {
    final tint = isOwner
        ? const Color(0xFFEC4899)
        : const Color(0xFF3B82F6);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(Radii.full),
      ),
      child: Text(
        label,
        style: MeetifyyFonts.interStyle(
          size: 10.5,
          weight: FontWeight.w700,
          color: tint,
        ),
      ),
    );
  }
}
