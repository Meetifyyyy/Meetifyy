import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/report/report_sheet.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/conversations_controller.dart';
import '../application/typing_controller.dart';
import '../sheets/clear_chat_sheet.dart';
import '../sheets/mute_alerts_sheet.dart';
import '../../../shared/icons/menu_lines_icon.dart';

/// Top bar inside an open DM or Group thread (`DMChatHeader.jsx` / `GroupChatHeader.jsx`).
class ChatHeader extends ConsumerWidget {
  const ChatHeader({
    super.key,
    required this.conversationKey,
    required this.conversation,
    required this.onBack,
    required this.onOpenDetails,
    required this.onClearChat,
    this.pendingRequestCount = 0,
    this.onOpenRequests,
    this.onFindInChat,
  });

  final String conversationKey;
  final ConversationSummary? conversation;
  final VoidCallback onBack;
  final VoidCallback onOpenDetails;
  final Future<void> Function() onClearChat;
  final int pendingRequestCount;
  final VoidCallback? onOpenRequests;
  final VoidCallback? onFindInChat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final padding = MediaQuery.paddingOf(context);
    final conv = conversation;
    final isGroup = conv?.isGroup ?? false;
    final findInChat = onFindInChat;
    final title = conv?.displayTitle ?? (isGroup ? 'Group' : 'Chat');
    final convId = conv?.canonicalId ?? conversationKey;
    final viewerId =
        ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final isOwner = isGroup &&
        conv != null &&
        viewerId != null &&
        viewerId.isNotEmpty &&
        conv.ownerId == viewerId;
    final aliases = typingAliasKey(
      conversationKey,
      conv?.id ?? '',
      conv?.publicId ?? '',
      conv?.internalId ?? '',
    );

    return Container(
      color: colors.surfaceScreenCompact,
      padding: EdgeInsets.fromLTRB(
        10 + padding.left,
        padding.top + 8,
        10 + padding.right,
        8,
      ),
      child: Row(
        children: [
          Pressable(
            onTap: onBack,
            semanticLabel: 'Back',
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
            child: Pressable(
              onTap: onOpenDetails,
              semanticLabel: 'Open chat details for $title',
              child: Row(
                children: [
                  if (isGroup)
                    UserAvatar(
                      avatar: conv?.avatar,
                      size: 38,
                      name: title,
                      group: true,
                    )
                  else
                    UserAvatar(
                      avatar: conv?.targetUser?.avatar ?? conv?.avatar,
                      size: 38,
                      name: title,
                      online: conv != null &&
                          !conv.blocked &&
                          (conv.targetUser?.isOnline ?? false),
                    ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeetifyyFonts.interStyle(
                            size: 15.5,
                            weight: FontWeight.w700,
                            color: colors.textMain,
                          ),
                        ),
                        _ChatHeaderSubtitle(
                          aliases: aliases,
                          conversation: conv,
                          isGroup: isGroup,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (isGroup &&
              pendingRequestCount > 0 &&
              onOpenRequests != null) ...[
            const SizedBox(width: 6),
            Pressable(
              onTap: onOpenRequests,
              semanticLabel:
                  '$pendingRequestCount pending ${pendingRequestCount == 1 ? 'request' : 'requests'}',
              pressedScale: 0.94,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.28),
                  ),
                ),
                child: Text(
                  '$pendingRequestCount ${pendingRequestCount == 1 ? 'request' : 'requests'}',
                  style: MeetifyyFonts.interStyle(
                    size: 11.5,
                    weight: FontWeight.w600,
                    color: colors.primary,
                  ),
                ),
              ),
            ),
          ],
          if (conv != null && !conv.isDraft) ...[
            const SizedBox(width: 6),
            PopoverMenuAnchor(
              size: PopoverMenuSize.lg,
              semanticLabel: 'Conversation menu',
              menuChildren: [
                PopoverMenuItem(
                  label: isGroup ? 'Group info' : 'Chat details',
                  icon: MeetifyyIcons.info,
                  onSelected: onOpenDetails,
                ),
                if (findInChat != null)
                  PopoverMenuItem(
                    label: 'Find in chat',
                    icon: MeetifyyIcons.search,
                    onSelected: findInChat,
                  ),
                PopoverMenuItem(
                  label: conv.muted ? 'Unmute alerts' : 'Mute alerts',
                  icon: conv.muted
                      ? MeetifyyIcons.notificationOn
                      : MeetifyyIcons.notificationOff,
                  onSelected: () {
                    final convNotifier = ref.read(conversationsProvider.notifier);
                    unawaited(() async {
                      final ok = await showMuteAlertsSheet(
                        context,
                        currentlyMuted: conv.muted,
                        chatName: title,
                      );
                      if (ok) {
                        await convNotifier.toggleMute(
                          convId,
                          muted: !conv.muted,
                        );
                      }
                    }());
                  },
                ),
                PopoverMenuItem(
                  label: 'Clear chat',
                  icon: MeetifyyIcons.trash2,
                  onSelected: () {
                    unawaited(() async {
                      final ok = await showClearChatSheet(context, title: title);
                      if (ok) await onClearChat();
                    }());
                  },
                ),
                const PopoverMenuSeparator(),
                if (!isGroup && conv.targetUser != null)
                  PopoverMenuItem(
                    label: conv.isBlockedByMe ? 'Unblock user' : 'Block user',
                    icon: conv.isBlockedByMe
                        ? MeetifyyIcons.shieldOff
                        : MeetifyyIcons.ban,
                    danger: !conv.isBlockedByMe,
                    onSelected: () {
                      unawaited(_toggleBlock(context, ref, conv));
                    },
                  ),
                if (isGroup && conv.isMember && !conv.isClosed)
                  PopoverMenuItem(
                    label: 'Leave group',
                    icon: MeetifyyIcons.logOut,
                    danger: true,
                    onSelected: () {
                      final convNotifier =
                          ref.read(conversationsProvider.notifier);
                      unawaited(() async {
                        final ok = await showConfirmSheet(
                          context: context,
                          title: 'Leave Group?',
                          description: isOwner
                              ? 'Because you are the group owner, leaving will transfer ownership to another member.'
                              : 'You will stop receiving messages from "$title".',
                          confirmText: 'Leave',
                          destructive: true,
                          icon: MeetifyyIcons.logOut,
                        );
                        if (ok) {
                          final left = await convNotifier.leaveGroup(convId);
                          if (left && context.mounted) onBack();
                        }
                      }());
                    },
                  ),
                if (isOwner && !conv.isClosed)
                  PopoverMenuItem(
                    label: 'End group',
                    icon: MeetifyyIcons.ban,
                    danger: true,
                    onSelected: () {
                      final convNotifier =
                          ref.read(conversationsProvider.notifier);
                      unawaited(() async {
                        final ok = await showConfirmSheet(
                          context: context,
                          title: 'End Group?',
                          description:
                              'Closing "$title" stops new messages for everyone.',
                          confirmText: 'End group',
                          destructive: true,
                          icon: MeetifyyIcons.ban,
                        );
                        if (ok) {
                          await convNotifier.endGroup(convId);
                        }
                      }());
                    },
                  ),
                PopoverMenuItem(
                  label: 'Report',
                  icon: MeetifyyIcons.flag,
                  danger: true,
                  onSelected: () {
                    unawaited(
                      showReportSheet(
                        context: context,
                        targetType: isGroup
                            ? ReportTargetType.message
                            : ReportTargetType.user,
                        targetId: isGroup
                            ? convId
                            : (conv.targetUser?.id ?? convId),
                        targetSubtitle: title,
                      ),
                    );
                  },
                ),
              ],
              builder: (context, controller) => Pressable(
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
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _toggleBlock(
    BuildContext context,
    WidgetRef ref,
    ConversationSummary conv,
  ) async {
    final targetId = conv.targetUser?.id;
    if (targetId == null || targetId.isEmpty) return;
    final usersApi = ref.read(apiProvider).users;
    final convNotifier = ref.read(conversationsProvider.notifier);
    final currentlyBlocked = conv.isBlockedByMe;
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
    if (!ok) return;
    try {
      if (currentlyBlocked) {
        await usersApi.unblockUser(targetId);
      } else {
        await usersApi.blockUser(targetId);
      }
      unawaited(convNotifier.refresh());
    } on ApiFailure {
      // Errors handled gracefully on refresh.
    }
  }
}

class _ChatHeaderSubtitle extends ConsumerWidget {
  const _ChatHeaderSubtitle({
    required this.aliases,
    required this.conversation,
    required this.isGroup,
  });

  final TypingAliasKey aliases;
  final ConversationSummary? conversation;
  final bool isGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final typing = ref.watch(conversationTypingProvider(aliases));
    final conv = conversation;

    String? subtitle;
    Color subtitleColor = colors.textMuted;
    if (typing.isNotEmpty) {
      subtitle =
          isGroup ? '${typing.firstName ?? 'Someone'} is typing…' : 'typing…';
      subtitleColor = colors.primary;
    } else if (isGroup) {
      final count = conv?.memberCount ?? 0;
      subtitle = count == 1 ? '1 member' : '$count members';
    } else if (conv != null && !conv.blocked) {
      final partner = conv.targetUser;
      if (partner?.isOnline == true) {
        subtitle = 'Online';
        subtitleColor = const Color(0xFF22C55E);
      } else if (partner?.lastActive != null && partner!.lastActive!.isNotEmpty) {
        subtitle = 'Active ${timeAgo(partner.lastActive)} ago';
      } else if (partner != null && partner.username.isNotEmpty) {
        subtitle = '@${partner.username}';
      }
    }

    if (subtitle == null) return const SizedBox.shrink();
    return Text(
      subtitle,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: MeetifyyFonts.interStyle(
        size: 12,
        weight: typing.isNotEmpty ? FontWeight.w600 : FontWeight.w400,
        color: subtitleColor,
      ),
    );
  }
}
