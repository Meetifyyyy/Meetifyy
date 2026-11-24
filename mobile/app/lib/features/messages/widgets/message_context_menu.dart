import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../domain/unsend_window.dart';
import '../sheets/forward_sheet.dart';

/// Long-press message actions menu (`MessageContextMenu.jsx`):
/// `Reply`, `Copy` (when text present), `Forward` (except unsent / group_invite),
/// `Unsend` (own confirmed message within 15m), `Delete for me`. No reactions.
Future<void> showMessageContextMenu({
  required BuildContext context,
  required Offset globalPoint,
  required ChatMessage message,
  required bool isMe,
  required VoidCallback onReply,
  required VoidCallback onUnsend,
  required VoidCallback onDeleteForMe,
  required ToastController toasts,
}) {
  final canCopy = !message.isUnsent && message.text.trim().isNotEmpty;
  final inviteType = message.inviteData?['type']?.toString();
  final canForward = !message.isUnsent &&
      !message.isSending &&
      !message.isFailed &&
      inviteType != 'group_invite';
  final canUnsend = isMe &&
      !message.isUnsent &&
      !message.isSending &&
      !message.isFailed &&
      canOfferUnsend(message);
  final canReply = !message.isSending && !message.isFailed;

  return showPopoverMenu(
    context: context,
    point: globalPoint,
    size: PopoverMenuSize.md,
    semanticLabel: 'Message options',
    children: [
      if (canReply)
        PopoverMenuItem(
          label: 'Reply',
          icon: MeetifyyIcons.reply,
          onSelected: onReply,
        ),
      if (canCopy)
        PopoverMenuItem(
          label: 'Copy',
          icon: MeetifyyIcons.copy,
          onSelected: () {
            unawaited(Clipboard.setData(ClipboardData(text: message.text)));
            toasts.notice('Copied to clipboard');
          },
        ),
      if (canForward)
        PopoverMenuItem(
          label: 'Forward',
          icon: MeetifyyIcons.forward,
          onSelected: () => unawaited(showForwardSheet(context, message: message)),
        ),
      if (canUnsend || (!message.isSending && !message.isFailed))
        const PopoverMenuSeparator(),
      if (canUnsend)
        PopoverMenuItem(
          label: 'Unsend',
          icon: MeetifyyIcons.undo2,
          danger: true,
          onSelected: () {
            unawaited(() async {
              final confirmed = await showConfirmSheet(
                context: context,
                title: 'Unsend message?',
                description:
                    'This message will be removed for everyone in this chat.',
                confirmText: 'Unsend',
                destructive: true,
                icon: MeetifyyIcons.undo2,
              );
              if (confirmed) {
                onUnsend();
              }
            }());
          },
        ),
      PopoverMenuItem(
        label: 'Delete for me',
        icon: MeetifyyIcons.trash2,
        danger: true,
        onSelected: onDeleteForMe,
      ),
    ],
  );
}
