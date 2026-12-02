import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/storage/drafts_store.dart';
import '../../../core/utils/time_format.dart';
import '../../../shared/widgets/user_avatar.dart';
import '../application/typing_controller.dart';
import '../domain/message_preview.dart';
import 'conversation_context_menu.dart';

/// Conversation inbox row (`DMItem.jsx` & `GroupItem.jsx`).
class ConversationTile extends ConsumerWidget {
  const ConversationTile({
    super.key,
    required this.conversation,
    required this.onTap,
  });

  final ConversationSummary conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colors;
    final viewerId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    final typing = ref.watch(
      conversationTypingProvider(
        typingAliasKey(
          conversation.id,
          conversation.publicId,
          conversation.internalId,
        ),
      ),
    );
    final drafts = ref.read(draftsStoreProvider);
    final draft = drafts.readSync(viewerId, 'chat:${conversation.canonicalId}');
    final draftText = draft?.text.trim() ?? '';

    final hasUnread = conversation.unreadCount > 0;
    final isTyping = typing.isNotEmpty;
    final title = conversation.displayTitle;
    final rawTime = conversation.lastMessage?.createdAt ?? conversation.updatedAt;
    final timeLabel =
        (rawTime != null && rawTime.isNotEmpty) ? timeAgo(rawTime) : '';

    final String subtitleText;
    if (isTyping) {
      subtitleText = conversation.isGroup
          ? '${typing.firstName ?? 'Someone'} is typing…'
          : 'typing…';
    } else if (draftText.isNotEmpty) {
      subtitleText = draftText;
    } else if (conversation.lastMessage != null) {
      final last = conversation.lastMessage!;
      subtitleText = conversationPreviewText(
        text: last.text,
        mediaType: last.mediaType,
        mediaUrl: last.mediaUrl,
        inviteData: last.inviteData,
        isUnsent: last.isUnsent,
        isSystem: last.type == 'system',
        isGroup: conversation.isGroup,
        senderId: last.senderId,
        senderName: last.senderName,
        viewerId: viewerId,
      );
    } else if (conversation.lastMsg.isNotEmpty) {
      subtitleText = conversation.lastMsg;
    } else {
      subtitleText = conversation.isGroup ? 'Group chat' : 'No messages yet';
    }

    final badgeColor = conversation.muted
        ? colors.textLight
        : colors.primary;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (details) {
        unawaited(HapticFeedback.mediumImpact());
        unawaited(
          showConversationContextMenu(
            context: context,
            ref: ref,
            globalPoint: details.globalPosition,
            conversation: conversation,
          ),
        );
      },
      child: Pressable(
        onTap: onTap,
        semanticLabel: title,
        pressedOpacity: 0.85,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              if (conversation.isGroup)
                UserAvatar(
                  avatar: conversation.avatar,
                  size: 52,
                  name: title,
                  group: true,
                )
              else
                UserAvatar(
                  avatar: conversation.targetUser?.avatar ?? conversation.avatar,
                  size: 52,
                  name: title,
                  online: !conversation.blocked &&
                      (conversation.targetUser?.isOnline ?? false),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: MeetifyyFonts.interStyle(
                                    size: 15,
                                    weight: hasUnread
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: colors.textMain,
                                  ),
                                ),
                              ),
                              if (conversation.muted) ...[
                                const SizedBox(width: 5),
                                MeetifyyIcon(
                                  MeetifyyIcons.notificationOff,
                                  size: 13,
                                  color: colors.textMuted,
                                ),
                              ],
                              if (conversation.pinned) ...[
                                const SizedBox(width: 4),
                                MeetifyyIcon(
                                  MeetifyyIcons.pin,
                                  size: 13,
                                  color: colors.textMuted,
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (timeLabel.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            timeLabel,
                            style: MeetifyyFonts.interStyle(
                              size: 12,
                              weight:
                                  hasUnread ? FontWeight.w600 : FontWeight.w400,
                              color: hasUnread && !conversation.muted
                                  ? colors.primaryInk
                                  : colors.textMuted,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (!isTyping && draftText.isNotEmpty) ...[
                          Text(
                            'Draft: ',
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: FontWeight.w600,
                              color: colors.danger,
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            subtitleText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeetifyyFonts.interStyle(
                              size: 13.5,
                              weight: hasUnread && !isTyping
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              color: isTyping
                                  ? colors.primaryInk
                                  : (hasUnread
                                      ? colors.textMain
                                      : colors.textMuted),
                            ),
                          ),
                        ),
                        if (hasUnread) ...[
                          const SizedBox(width: 8),
                          Container(
                            constraints: const BoxConstraints(
                              minWidth: 20,
                              minHeight: 20,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              conversation.unreadCount > 99
                                  ? '99+'
                                  : '${conversation.unreadCount}',
                              style: MeetifyyFonts.interStyle(
                                size: 11.5,
                                weight: FontWeight.w700,
                                color: const Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
