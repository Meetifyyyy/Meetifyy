import 'package:meetifyy_api/meetifyy_api.dart';

/// Resolves the exact composer lock banner copy (`messagingEligibility.js` +
/// `DMChatArea.jsx` + `GroupChatArea.jsx` + `ChatInputArea.jsx`), following
/// strict precedence so blocks, removals, and verification errors stay exact.
String? resolveComposerDisabledReason({
  required ConversationSummary conversation,
  required bool selfVerified,
  DmEligibility? dmEligibility,
  bool? historyCanSend,
  bool? historyIsMember,
  bool? historyTargetUnavailable,
}) {
  if (!conversation.isGroup) {
    if (conversation.isBlockedByMe) {
      return 'You blocked this user. Unblock them to continue messaging.';
    }
    if (conversation.isBlockedByThem ||
        conversation.blocked ||
        conversation.targetUserUnavailable ||
        (conversation.targetUser?.isDeleted ?? false) ||
        (historyTargetUnavailable ?? false)) {
      return 'You can no longer send messages to this user.';
    }
    if (!selfVerified) {
      return 'Verify your account to send messages.';
    }
    final canSend = dmEligibility?.canMessage ??
        historyCanSend ??
        conversation.canSendMessages;
    final target = conversation.targetUser;
    final targetVerified = dmEligibility?.targetEligible ?? (target == null || target.isVerified);
    if (!canSend || !targetVerified) {
      return 'This user is not available for messaging.';
    }
    if (conversation.isClosed) {
      return 'This activity/conversation has ended.';
    }
    return null;
  }

  // Group chat rules.
  final isMember = historyIsMember ?? conversation.isMember;
  if (!isMember) {
    return switch (conversation.myMembershipStatus) {
      'BANNED' => 'You have been banned from this group',
      'KICKED' => 'You have been removed from this group',
      'LEFT' => 'You left this group',
      'PENDING' => 'Your join request is pending',
      _ => "You're no longer in this group",
    };
  }
  if (!selfVerified) {
    return 'Verify your account to send messages.';
  }
  if (conversation.isClosed) {
    return 'This activity/conversation has ended.';
  }
  return null;
}
