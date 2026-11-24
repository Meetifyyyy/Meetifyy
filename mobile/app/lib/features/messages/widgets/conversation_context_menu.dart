import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../application/conversations_controller.dart';
import '../sheets/clear_chat_sheet.dart';
import '../sheets/mute_alerts_sheet.dart';

/// Long-press context menu for a conversation row (`DMContextMenu.jsx`).
Future<void> showConversationContextMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Offset globalPoint,
  required ConversationSummary conversation,
}) {
  final notifier = ref.read(conversationsProvider.notifier);
  final viewerId = ref.read(sessionControllerProvider).user?.id;
  final isOwner = conversation.isGroup &&
      viewerId != null &&
      viewerId.isNotEmpty &&
      conversation.ownerId == viewerId;
  final convId = conversation.canonicalId;

  return showPopoverMenu(
    context: context,
    point: globalPoint,
    size: PopoverMenuSize.lg,
    semanticLabel: 'Conversation actions for ${conversation.displayTitle}',
    children: [
      PopoverMenuItem(
        label: conversation.pinned ? 'Unpin' : 'Pin',
        icon: MeetifyyIcons.pin,
        onSelected: () => unawaited(notifier.togglePin(convId)),
      ),
      PopoverMenuItem(
        label: conversation.muted ? 'Unmute alerts' : 'Mute alerts',
        icon: conversation.muted
            ? MeetifyyIcons.notificationOn
            : MeetifyyIcons.notificationOff,
        onSelected: () {
          unawaited(
            () async {
              final confirmed = await showMuteAlertsSheet(
                context,
                currentlyMuted: conversation.muted,
                chatName: conversation.displayTitle,
              );
              if (confirmed) {
                await notifier.toggleMute(
                  convId,
                  muted: !conversation.muted,
                );
              }
            }(),
          );
        },
      ),
      if (conversation.unreadCount > 0)
        PopoverMenuItem(
          label: 'Mark as read',
          icon: MeetifyyIcons.checkCheck,
          onSelected: () => unawaited(notifier.markConversationRead(convId)),
        ),
      PopoverMenuItem(
        label: 'Clear chat',
        icon: MeetifyyIcons.trash2,
        onSelected: () {
          unawaited(
            () async {
              final confirmed = await showClearChatSheet(
                context,
                title: conversation.displayTitle,
              );
              if (confirmed && convId.isNotEmpty) {
                await notifier.clearChat(convId);
              }
            }(),
          );
        },
      ),
      const PopoverMenuSeparator(),
      if (conversation.isGroup &&
          conversation.isMember &&
          !conversation.isClosed) ...[
        PopoverMenuItem(
          label: 'Leave group',
          icon: MeetifyyIcons.logOut,
          danger: true,
          onSelected: () {
            unawaited(
              () async {
                final confirmed = await showConfirmSheet(
                  context: context,
                  title: 'Leave Group?',
                  description: isOwner
                      ? 'Because you are the group owner, leaving will transfer ownership to another member.'
                      : 'You will stop receiving messages from "${conversation.displayTitle}".',
                  confirmText: 'Leave',
                  destructive: true,
                  icon: MeetifyyIcons.logOut,
                );
                if (confirmed) {
                  await notifier.leaveGroup(convId);
                }
              }(),
            );
          },
        ),
        if (isOwner)
          PopoverMenuItem(
            label: 'End group',
            icon: MeetifyyIcons.ban,
            danger: true,
            onSelected: () {
              unawaited(
                () async {
                  final confirmed = await showConfirmSheet(
                    context: context,
                    title: 'End Group?',
                    description:
                        'Closing "${conversation.displayTitle}" stops new messages for everyone.',
                    confirmText: 'End group',
                    destructive: true,
                    icon: MeetifyyIcons.ban,
                  );
                  if (confirmed) {
                    await notifier.endGroup(convId);
                  }
                }(),
              );
            },
          ),
      ] else
        PopoverMenuItem(
          label: 'Delete chat',
          icon: MeetifyyIcons.trash2,
          danger: true,
          onSelected: () {
            unawaited(
              () async {
                final confirmed = await showConfirmSheet(
                  context: context,
                  title: 'Delete Conversation?',
                  description:
                      'Remove "${conversation.displayTitle}" from your conversation list?',
                  confirmText: 'Delete',
                  destructive: true,
                  icon: MeetifyyIcons.trash2,
                );
                if (confirmed) {
                  await notifier.deleteConversation(convId);
                }
              }(),
            );
          },
        ),
    ],
  );
}
