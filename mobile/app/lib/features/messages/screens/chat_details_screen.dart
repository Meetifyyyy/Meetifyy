import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../app/router/routes.dart';
import '../../../app/router/transitions/meetifyy_page.dart';
import '../../../core/feedback/toasts.dart';
import '../../../core/media/media_image.dart';
import '../../../core/media/media_providers.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/conversation_media_controller.dart';
import '../application/conversations_controller.dart';
import '../application/group_details_controller.dart';
import '../domain/group_settings.dart';
import '../sheets/clear_chat_sheet.dart';
import '../sheets/invite_sheet.dart';
import 'group_edit_screen.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// Conversation details view (`?view=details`): matches `ChatDetailsPanel.jsx`,
/// `ChatDetailsPanel.module.css`, and `galleryShared.jsx` for both 1-on-1 DM
/// (`Chat details`) and Group (`Group info`) conversations.
class ChatDetailsScreen extends ConsumerStatefulWidget {
  const ChatDetailsScreen({
    super.key,
    required this.conversationKey,
    required this.conversation,
    required this.onBack,
    required this.onOpenGallery,
    required this.onOpenSettings,
    required this.onOpenRequests,
    this.onOpenEdit,
    required this.onClearChat,
    required this.onLeftOrEnded,
  });

  final String conversationKey;
  final ConversationSummary? conversation;
  final VoidCallback onBack;
  final VoidCallback onOpenGallery;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenRequests;
  final VoidCallback? onOpenEdit;
  final Future<void> Function() onClearChat;
  final VoidCallback onLeftOrEnded;

  @override
  ConsumerState<ChatDetailsScreen> createState() => _ChatDetailsScreenState();
}

class _ChatDetailsScreenState extends ConsumerState<ChatDetailsScreen> {
  bool _showEdit = false;

  static const List<String> _monthNames = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  static String? _formatCreatedDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final dt = DateTime.tryParse(raw.trim())?.toLocal();
    if (dt == null) return null;
    return '${_monthNames[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  static String? _formatAcademicSummary(ConversationPartner? user) {
    if (user == null) return null;
    final parts = <String>[];
    final degBranch = <String>[
      if (user.course != null && user.course!.trim().isNotEmpty)
        user.course!.trim(),
      if (user.branch != null && user.branch!.trim().isNotEmpty)
        user.branch!.trim(),
    ].join(' · ');
    if (degBranch.isNotEmpty) parts.add(degBranch);
    if (user.passingYear != null && user.passingYear! > 0) {
      parts.add('Class of ${user.passingYear}');
    }
    if (user.university != null && user.university!.trim().isNotEmpty) {
      parts.add(user.university!.trim());
    }
    return parts.isEmpty ? null : parts.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final conv = widget.conversation ??
        ref
            .read(conversationsProvider.notifier)
            .findById(widget.conversationKey);
    final convId = conv?.canonicalId ?? widget.conversationKey;
    final isGroup = conv?.isGroup ?? false;
    final viewerId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));

    final GroupDetailsState? groupState = isGroup
        ? ref.watch(groupDetailsControllerProvider(convId))
        : null;
    final details = groupState?.details;

    if (_showEdit && details != null) {
      return GroupEditScreen(
        groupId: convId,
        details: details,
        onBack: () => setState(() => _showEdit = false),
      );
    }

    final isOwner = isGroup &&
        ((details?.isOwner ?? false) ||
            (viewerId != null &&
                viewerId.isNotEmpty &&
                conv?.ownerId == viewerId));
    final isAdmin = isGroup &&
        (isOwner ||
            (details?.isAdmin ?? false) ||
            (viewerId != null &&
                (details?.admins.contains(viewerId) ?? false)));
    final isMember = isGroup ? (conv?.isMember ?? true) : true;
    final isClosed = isGroup &&
        ((details?.isClosed ?? false) ||
            (conv?.status.toLowerCase() == 'closed'));

    final whoCanJoin =
        GroupWhoCanJoin.normalize(details?.whoCanJoin ?? conv?.whoCanJoin);
    final editPerm = GroupEditPermission.normalize(
      details?.editGroupPermission ?? conv?.editGroupPermission,
    );
    final canEditInfo = isGroup &&
        !isClosed &&
        isMember &&
        (editPerm == GroupEditPermission.everyone || isAdmin);

    final pendingCount =
        details?.pendingRequests.length ?? conv?.pendingRequestCount ?? 0;
    final showRequestsBtn = isGroup &&
        !isClosed &&
        isMember &&
        isAdmin &&
        (whoCanJoin == GroupWhoCanJoin.approval || pendingCount > 0);

    final title = isGroup
        ? (details?.name ?? conv?.displayTitle ?? 'Group')
        : (conv?.displayTitle ?? 'Chat');
    final groupAvatar =
        details?.avatar ?? details?.avatarKey ?? conv?.avatar ?? conv?.avatarKey;
    final groupDescription =
        (details?.description ?? conv?.description ?? '').trim();
    final createdAtText =
        _formatCreatedDate(details?.createdAt ?? conv?.createdAt);

    final targetUser = conv?.targetUser;
    final targetBio = targetUser?.bio?.trim() ?? '';
    final academicSummary = _formatAcademicSummary(targetUser);
    final isBlockedByMe = conv?.isBlockedByMe ?? false;

    return ColoredBox(
      color: colors.surfaceScreenCompact,
      child: Column(
        children: [
          // Header (`ChatDetailsPanel.jsx` lines 451-492)
          Container(
            color: colors.surfaceScreenCompact,
            padding: EdgeInsets.fromLTRB(
              10 + padding.left,
              padding.top + 8,
              10 + padding.right,
              10,
            ),
            child: Row(
              children: [
                Pressable(
                  onTap: widget.onBack,
                  semanticLabel: 'Back to chat',
                  pressedScale: 0.94,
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
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isGroup ? 'Group info' : 'Chat details',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeetifyyFonts.interStyle(
                      size: 18,
                      weight: FontWeight.w700,
                      color: colors.textMain,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (isGroup && conv != null && !conv.isDraft)
                  PopoverMenuAnchor(
                    size: PopoverMenuSize.md,
                    semanticLabel: 'Group options',
                    menuChildren: [
                      PopoverMenuItem(
                        label: conv.pinned ? 'Unpin group' : 'Pin group',
                        icon: MeetifyyIcons.pin,
                        onSelected: () => unawaited(
                          ref
                              .read(conversationsProvider.notifier)
                              .togglePin(convId),
                        ),
                      ),
                      PopoverMenuItem(
                        label: 'Clear chat',
                        icon: MeetifyyIcons.trash2,
                        danger: true,
                        onSelected: () {
                          unawaited(() async {
                            final ok = await showClearChatSheet(
                              context,
                              title: title,
                            );
                            if (!ok || !mounted) return;
                            await widget.onClearChat();
                            if (mounted) widget.onBack();
                          }());
                        },
                      ),
                    ],
                    builder: (_, controller) => Pressable(
                      onTap: controller.toggle,
                      semanticLabel: 'More options',
                      pressedScale: 0.94,
                      child: SizedBox.square(
                        dimension: 36,
                        child: GlassSurface(
                          shape: GlassShape.circle,
                          child: Center(
                            child: MeetifyyIcon(
                              menuLinesIcon,
                              size: 20,
                              color: colors.textMain,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  const SizedBox.square(dimension: 36),
              ],
            ),
          ),

          // Scroll Body (`ChatDetailsPanel.jsx` lines 494-847)
          Expanded(
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16 + padding.left,
                    24,
                    16 + padding.right,
                    0,
                  ),
                  sliver: SliverList.list(
                    children: [
                      // `.avatarSection`
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Pressable(
                              onTap: (canEditInfo && details != null)
                                  ? () {
                                      if (widget.onOpenEdit != null) {
                                        widget.onOpenEdit!();
                                      } else {
                                        setState(() => _showEdit = true);
                                      }
                                    }
                                  : null,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                    isGroup ? 120 * 0.24 : 60,
                                  ),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x24000000),
                                      blurRadius: 24,
                                      offset: Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: isGroup
                                    ? UserAvatar(
                                        avatar: groupAvatar,
                                        size: 120,
                                        name: title,
                                        group: true,
                                        thumbnail: false,
                                      )
                                    : UserAvatar(
                                        avatar:
                                            targetUser?.avatar ?? conv?.avatar,
                                        size: 120,
                                        name: title,
                                        thumbnail: false,
                                        online: !(conv?.blocked ?? false) &&
                                            (targetUser?.isOnline ?? false),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                Text(
                                  title,
                                  textAlign: TextAlign.center,
                                  style: MeetifyyFonts.interStyle(
                                    size: 24,
                                    weight: FontWeight.w700,
                                    color: colors.textMain,
                                  ),
                                ),
                                if (isClosed)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colors.danger,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      'Closed',
                                      style: MeetifyyFonts.interStyle(
                                        size: 12.5,
                                        weight: FontWeight.w700,
                                        color: const Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (!isGroup &&
                                (targetUser?.username.isNotEmpty ??
                                    false)) ...[
                              const SizedBox(height: 4),
                              Text(
                                '@${targetUser!.username}',
                                textAlign: TextAlign.center,
                                style: MeetifyyFonts.interStyle(
                                  size: 14.4,
                                  weight: FontWeight.w500,
                                  color: colors.textMuted,
                                ),
                              ),
                            ],
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                if (!isGroup) ...[
                                  if (targetUser?.username.isNotEmpty ?? false)
                                    _ActionCircleButton(
                                      icon: MeetifyyIcons.user,
                                      label: 'Profile',
                                      onTap: () => unawaited(
                                        context.openPage<void>(
                                          Routes.userProfile(
                                            targetUser!.username,
                                          ),
                                          effect: PageEffect.slide,
                                        ),
                                      ),
                                    ),
                                  if (conv != null && targetUser != null)
                                    _ActionCircleButton(
                                      icon: MeetifyyIcons.ban,
                                      label:
                                          isBlockedByMe ? 'Unblock' : 'Block',
                                      danger: isBlockedByMe,
                                      onTap: () => unawaited(_toggleBlock(conv)),
                                    ),
                                ] else ...[
                                  if (!isClosed && isMember && details != null)
                                    _ActionCircleButton(
                                      icon: MeetifyyIcons.userPlus,
                                      label: 'Invite',
                                      onTap: () => unawaited(
                                        showGroupInviteSheet(
                                          context,
                                          groupId: convId,
                                          details: details,
                                        ),
                                      ),
                                    ),
                                  if (showRequestsBtn)
                                    _ActionCircleButton(
                                      icon: MeetifyyIcons.userCheck,
                                      label: 'Requests',
                                      semanticLabel: 'Join requests',
                                      badgeCount: pendingCount,
                                      onTap: widget.onOpenRequests,
                                    ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 24),

                      // 1. ONE-ON-ONE CHAT DETAILS (`ChatDetailsPanel.jsx` lines 638-660)
                      if (!isGroup) ...[
                        if (targetBio.isNotEmpty) ...[
                          _DetailsSectionCard(
                            title: 'Bio',
                            value: targetBio,
                          ),
                          const SizedBox(height: 20),
                        ],
                        if (academicSummary != null &&
                            academicSummary.isNotEmpty) ...[
                          _DetailsSectionCard(
                            title: 'Academics',
                            value: academicSummary,
                          ),
                          const SizedBox(height: 20),
                        ],
                        _GalleryPreviewCard(
                          conversationId: convId,
                          onOpenGallery: widget.onOpenGallery,
                        ),
                      ],

                      // 2. GROUP CHAT DETAILS (`ChatDetailsPanel.jsx` lines 663-846)
                      if (isGroup) ...[
                        if (groupDescription.isNotEmpty) ...[
                          _DetailsSectionCard(
                            title: 'Description',
                            value: groupDescription,
                          ),
                          const SizedBox(height: 20),
                        ],
                        _GalleryPreviewCard(
                          conversationId: convId,
                          onOpenGallery: widget.onOpenGallery,
                        ),
                        if (isMember) ...[
                          const SizedBox(height: 20),
                          Pressable(
                            onTap: widget.onOpenSettings,
                            semanticLabel: 'Group settings',
                            pressedOpacity: 0.85,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: colors.bgSoft,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: colors.borderLight),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  MeetifyyIcon(
                                    MeetifyyIcons.settings,
                                    size: 15,
                                    color: colors.textMain,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Group settings',
                                    style: MeetifyyFonts.interStyle(
                                      size: 14.4,
                                      weight: FontWeight.w600,
                                      color: colors.textMain,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                      ],
                    ],
                  ),
                ),
                if (isGroup) ...[
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      16 + padding.left,
                      0,
                      16 + padding.right,
                      0,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Container(
                        padding: EdgeInsets.fromLTRB(
                          18,
                          18,
                          18,
                          (details != null && details.memberDetails.isNotEmpty)
                              ? 10
                              : 14,
                        ),
                        decoration: BoxDecoration(
                          color: colors.isDark
                              ? const Color(0x08FFFFFF)
                              : colors.bgWhite,
                          borderRadius: (details != null &&
                                  details.memberDetails.isNotEmpty)
                              ? const BorderRadius.vertical(
                                  top: Radius.circular(14),
                                )
                              : BorderRadius.circular(14),
                          border: (details != null &&
                                  details.memberDetails.isNotEmpty)
                              ? Border(
                                  top: BorderSide(color: colors.borderLight),
                                  left: BorderSide(color: colors.borderLight),
                                  right: BorderSide(color: colors.borderLight),
                                )
                              : Border.all(color: colors.borderLight),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Members (${details?.memberDetails.length ?? conv?.memberCount ?? 0})',
                              style: MeetifyyFonts.interStyle(
                                size: 13.6,
                                weight: FontWeight.w600,
                                color: colors.textLight,
                              ),
                            ),
                            if (groupState != null &&
                                groupState.loading &&
                                details == null)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 20),
                                child: Center(child: MeetifyySpinner(size: 24)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (details != null && details.memberDetails.isNotEmpty)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16 + padding.left,
                        0,
                        16 + padding.right,
                        0,
                      ),
                      sliver: SliverList.builder(
                        itemCount: details.memberDetails.length,
                        addAutomaticKeepAlives: false,
                        itemBuilder: (context, index) {
                          final m = details.memberDetails[index];
                          final isLast =
                              index == details.memberDetails.length - 1;
                          return DecoratedBox(
                            key: ValueKey('member_${m.userId}'),
                            decoration: BoxDecoration(
                              color: colors.isDark
                                  ? const Color(0x08FFFFFF)
                                  : colors.bgWhite,
                              borderRadius: isLast
                                  ? const BorderRadius.vertical(
                                      bottom: Radius.circular(14),
                                    )
                                  : null,
                              border: isLast
                                  ? Border(
                                      left: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                      right: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                      bottom: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                    )
                                  : Border(
                                      left: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                      right: BorderSide(
                                        color: colors.borderLight,
                                      ),
                                    ),
                            ),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                10,
                                0,
                                10,
                                isLast ? 14 : 0,
                              ),
                              child: _GroupMemberRow(
                                groupId: convId,
                                member: m,
                                details: details,
                                viewerId: viewerId,
                                isClosed: isClosed,
                                isMember: isMember,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    16 + padding.left,
                    0,
                    16 + padding.right,
                    24 + padding.bottom,
                  ),
                  sliver: SliverList.list(
                    children: [
                      if (isGroup && !isClosed && isMember) ...[
                        const SizedBox(height: 20),
                        Pressable(
                          onTap: () => unawaited(() async {
                            final convNotifier =
                                ref.read(conversationsProvider.notifier);
                            if (isOwner) {
                              final ok = await showConfirmSheet(
                                context: context,
                                title: 'End group',
                                description:
                                    'This will close the group permanently for all members.',
                                confirmText: 'End group',
                                destructive: true,
                                icon: MeetifyyIcons.alertTriangle,
                              );
                              if (!ok || !mounted) return;
                              final ended =
                                  await convNotifier.endGroup(convId);
                              if (ended && mounted) widget.onLeftOrEnded();
                            } else {
                              final ok = await showConfirmSheet(
                                context: context,
                                title: 'Leave group',
                                description:
                                    'You will stop receiving messages from this group.',
                                confirmText: 'Leave',
                                cancelText: 'Stay',
                                destructive: true,
                                icon: MeetifyyIcons.logOut,
                              );
                              if (!ok || !mounted) return;
                              final left =
                                  await convNotifier.leaveGroup(convId);
                              if (left && mounted) widget.onLeftOrEnded();
                            }
                          }()),
                          pressedOpacity: 0.85,
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: colors.bgSoft,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: colors.danger.withValues(alpha: 0.22),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              isOwner ? 'End group' : 'Leave group',
                              style: MeetifyyFonts.interStyle(
                                size: 14.4,
                                weight: FontWeight.w600,
                                color: colors.danger,
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (isGroup && createdAtText != null) ...[
                        const SizedBox(height: 16),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: Text(
                            'Created on $createdAtText',
                            style: MeetifyyFonts.interStyle(
                              size: 12.8,
                              color: colors.textLight,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleBlock(ConversationSummary conv) async {
    final targetId = conv.targetUser?.id;
    if (targetId == null || targetId.isEmpty) return;
    final currentlyBlocked = conv.isBlockedByMe;
    final api = ref.read(apiProvider);
    final convNotifier = ref.read(conversationsProvider.notifier);
    final ok = await showConfirmSheet(
      context: context,
      title: currentlyBlocked
          ? 'Unblock ${conv.displayTitle}?'
          : 'Block ${conv.displayTitle}?',
      description: currentlyBlocked
          ? 'They will be able to message you again.'
          : 'You won\'t be able to send or receive messages from them.',
      confirmText: currentlyBlocked ? 'Unblock' : 'Block',
      destructive: !currentlyBlocked,
      icon: MeetifyyIcons.ban,
    );
    if (!ok || !mounted) return;
    try {
      if (currentlyBlocked) {
        await api.users.unblockUser(targetId);
      } else {
        await api.users.blockUser(targetId);
      }
      if (!mounted) return;
      unawaited(convNotifier.refresh());
    } on ApiFailure catch (err) {
      if (mounted) {
        ref.read(toastsProvider).error(
              err.message.isNotEmpty ? err.message : 'Action failed',
            );
      }
    }
  }
}

/// `52×52` circular outline quick-action button (`ChatDetailsPanel.module.css`
/// `.actionIconButton`, `.actionIconLabel`, `.blockedBtn`, `.requestBadge`).
class _ActionCircleButton extends StatelessWidget {
  const _ActionCircleButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.semanticLabel,
    this.danger = false,
    this.badgeCount = 0,
  });

  final IconPathData icon;
  final String label;
  final String? semanticLabel;
  final VoidCallback onTap;
  final bool danger;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final strokeColor = danger ? colors.danger : colors.borderLight;
    final iconColor = danger ? colors.danger : colors.textMain;
    final labelColor = danger ? colors.danger : colors.textMuted;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Pressable(
        onTap: onTap,
        semanticLabel: semanticLabel ?? label,
        pressedScale: 0.94,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: strokeColor),
                  ),
                  alignment: Alignment.center,
                  child: MeetifyyIcon(icon, size: 24, color: iconColor),
                ),
                if (badgeCount > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 18,
                        minHeight: 18,
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(9999),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '$badgeCount',
                        style: MeetifyyFonts.interStyle(
                          size: 11,
                          weight: FontWeight.w700,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 5.5),
            Text(
              label,
              style: MeetifyyFonts.interStyle(
                size: 12,
                weight: FontWeight.w500,
                color: labelColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bordered `.section` card (`ChatDetailsPanel.module.css` lines 227-255).
class _DetailsSectionCard extends StatelessWidget {
  const _DetailsSectionCard({
    required this.title,
    required this.value,
  });

  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0x08FFFFFF) : colors.bgWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: MeetifyyFonts.interStyle(
              size: 13.6,
              weight: FontWeight.w600,
              color: colors.textLight,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: MeetifyyFonts.interStyle(
              size: 15.2,
              height: 1.5,
              color: colors.textMain,
            ),
          ),
        ],
      ),
    );
  }
}

/// One-row `GalleryPreview` card (`galleryShared.jsx` + `ChatDetailsPanel.module.css`
/// `.galleryCard`, `.galleryHeader`, `.galleryRow`, `.noMediaContainer`).
class _GalleryPreviewCard extends ConsumerWidget {
  const _GalleryPreviewCard({
    required this.conversationId,
    required this.onOpenGallery,
  });

  final String conversationId;
  final VoidCallback onOpenGallery;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final mediaState = ref.watch(conversationMediaProvider(conversationId));
    void onRetry() => unawaited(
          ref.read(conversationMediaProvider(conversationId).notifier).refresh(),
        );
    final shown = mediaState.items.take(3).toList(growable: false);

    Widget body;
    if (mediaState.error != null && shown.isEmpty && !mediaState.loading) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              "Couldn't load media.",
              style: MeetifyyFonts.interStyle(
                size: 14,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
            const SizedBox(width: 8),
            Pressable(
              onTap: onRetry,
              child: Text(
                'Try again',
                style: MeetifyyFonts.interStyle(
                  size: 14,
                  weight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
          ],
        ),
      );
    } else if (mediaState.loading && shown.isEmpty) {
      body = Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: AspectRatio(
                aspectRatio: 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.bgSoft.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.borderLight),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    } else if (shown.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            MeetifyyIcon(
              MeetifyyIcons.imageIcon,
              size: 18,
              color: colors.textLight,
            ),
            const SizedBox(width: 8),
            Text(
              'No media',
              style: MeetifyyFonts.interStyle(
                size: 14,
                weight: FontWeight.w500,
                color: colors.textMuted,
              ),
            ),
          ],
        ),
      );
    } else {
      body = Row(
        children: [
          for (var i = 0; i < 3; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: i < shown.length
                  ? _PreviewMediaTile(
                      item: shown[i],
                      onTap: onOpenGallery,
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      );
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.isDark ? const Color(0x08FFFFFF) : colors.bgWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Pressable(
            onTap: onOpenGallery,
            semanticLabel: 'Open gallery',
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Gallery',
                  style: MeetifyyFonts.interStyle(
                    size: 13.6,
                    weight: FontWeight.w600,
                    color: colors.textLight,
                  ),
                ),
                MeetifyyIcon(
                  MeetifyyIcons.chevronRight,
                  size: 20,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          body,
        ],
      ),
    );
  }
}

class _PreviewMediaTile extends ConsumerWidget {
  const _PreviewMediaTile({required this.item, required this.onTap});

  final ConversationMediaItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final loader = ref.watch(mediaLoaderProvider);
    final key = item.isVideo ? (item.thumbnailUrl ?? '') : item.mediaUrl;
    final sources = key.isNotEmpty
        ? loader.postThumbSources(key)
        : const <MediaSource>[];
    return Pressable(
      onTap: onTap,
      child: AspectRatio(
        aspectRatio: 1,
        child: Container(
          decoration: BoxDecoration(
            color: colors.bgSoft,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.borderLight),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (sources.isNotEmpty)
                Image(
                  image: ResizeImage(
                    MediaImage(
                      ref: key,
                      variant: 'details-thumb',
                      sources: sources,
                      loader: loader,
                    ),
                    width: 240,
                    height: 240,
                    policy: ResizeImagePolicy.fit,
                  ),
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                )
              else
                Center(
                  child: MeetifyyIcon(
                    item.isVideo
                        ? MeetifyyIcons.video
                        : MeetifyyIcons.imageIcon,
                    size: 20,
                    color: colors.textMuted,
                  ),
                ),
              if (item.isVideo)
                Center(
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: const BoxDecoration(
                      color: Color(0xA6000000),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: Padding(
                        padding: EdgeInsets.only(left: 1.5),
                        child: MeetifyyIcon(
                          MeetifyyIcons.play,
                          size: 13,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupMemberRow extends ConsumerWidget {
  const _GroupMemberRow({
    required this.groupId,
    required this.member,
    required this.details,
    required this.viewerId,
    required this.isClosed,
    required this.isMember,
  });

  final String groupId;
  final GroupMemberDetail member;
  final GroupDetails details;
  final String? viewerId;
  final bool isClosed;
  final bool isMember;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final isSelf = viewerId != null && member.userId == viewerId;
    final roleUpper = member.role.toUpperCase();
    final isTargetOwner =
        roleUpper == 'OWNER' || member.userId == details.ownerId;
    final isTargetAdmin =
        roleUpper == 'ADMIN' || details.admins.contains(member.userId);
    final canPromote =
        details.isOwner && !isSelf && !isTargetOwner && !isTargetAdmin;
    final canDemote =
        details.isOwner && !isSelf && !isTargetOwner && isTargetAdmin;
    final canRemove = !isSelf &&
        !isClosed &&
        isMember &&
        !isTargetOwner &&
        (details.isOwner || (details.isAdmin && !isTargetAdmin));
    final canViewProfile =
        member.profileAvailable && !member.isDeleted && member.username.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Pressable(
              onTap: canViewProfile
                  ? () => unawaited(
                        context.openPage<void>(
                          Routes.userProfile(member.username),
                          effect: PageEffect.slide,
                        ),
                      )
                  : null,
              child: Row(
                children: [
                  UserAvatar(
                    avatar: member.avatar,
                    size: 38,
                    name: member.shownName,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          isSelf
                              ? '${member.shownName} (You)'
                              : member.shownName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 14.4,
                            weight: FontWeight.w600,
                            color: colors.textMain,
                          ),
                        ),
                        if (canViewProfile)
                          Text(
                            '@${member.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 12,
                              color: colors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isTargetOwner)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(100),
              ),
              child: Text(
                'Owner',
                style: MeetifyyFonts.interStyle(
                  size: 11.2,
                  weight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            )
          else if (isTargetAdmin)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0x1A6366F1),
                borderRadius: BorderRadius.circular(100),
              ),
              child: Text(
                'Admin',
                style: MeetifyyFonts.interStyle(
                  size: 11.2,
                  weight: FontWeight.w600,
                  color: const Color(0xFF6366F1),
                ),
              ),
            ),
          if (!isSelf)
            PopoverMenuAnchor(
              size: PopoverMenuSize.md,
              semanticLabel: 'Member actions',
              menuChildren: [
                if (canViewProfile)
                  PopoverMenuItem(
                    label: 'View profile',
                    icon: MeetifyyIcons.user,
                    onSelected: () => unawaited(
                      context.openPage<void>(
                        Routes.userProfile(member.username),
                        effect: PageEffect.slide,
                      ),
                    ),
                  ),
                if (canPromote)
                  PopoverMenuItem(
                    label: 'Promote to admin',
                    icon: MeetifyyIcons.shield,
                    onSelected: () => unawaited(
                      ref
                          .read(groupDetailsControllerProvider(groupId).notifier)
                          .promoteAdmin(member.userId),
                    ),
                  ),
                if (canDemote)
                  PopoverMenuItem(
                    label: 'Demote to member',
                    icon: MeetifyyIcons.userCheck,
                    onSelected: () => unawaited(
                      ref
                          .read(groupDetailsControllerProvider(groupId).notifier)
                          .demoteAdmin(member.userId),
                    ),
                  ),
                if (canRemove)
                  PopoverMenuItem(
                    label: 'Remove from group',
                    icon: MeetifyyIcons.userX,
                    danger: true,
                    onSelected: () => unawaited(() async {
                      final notifier = ref.read(
                        groupDetailsControllerProvider(groupId).notifier,
                      );
                      final ok = await showConfirmSheet(
                        context: context,
                        title: 'Remove member',
                        description:
                            '${member.shownName} will be removed from this group.',
                        confirmText: 'Remove',
                        destructive: true,
                        icon: MeetifyyIcons.userX,
                      );
                      if (ok) {
                        await notifier.removeMember(member.userId);
                      }
                    }()),
                  ),
                PopoverMenuItem(
                  label: 'Report user',
                  icon: MeetifyyIcons.flag,
                  danger: true,
                  onSelected: () => unawaited(
                    showReportSheet(
                      context: context,
                      targetType: ReportTargetType.user,
                      targetId: member.userId,
                      targetSubtitle: member.shownName,
                    ),
                  ),
                ),
              ],
              builder: (_, ctrl) => Pressable(
                onTap: ctrl.toggle,
                semanticLabel: 'Member options',
                child: Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: SizedBox.square(
                    dimension: 36,
                    child: Center(
                      child: MeetifyyIcon(
                        menuLinesIcon,
                        size: 18,
                        color: colors.textMuted,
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
