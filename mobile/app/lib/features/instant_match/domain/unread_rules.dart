import 'package:meetifyy_api/meetifyy_api.dart';

enum InstantMatchSheetPanel { form, matched, ended }

/// Pure helper matching `sheetPanel.js` (`resolveSheetPanel`).
InstantMatchSheetPanel resolveInstantMatchSheetPanel({
  required bool isIdleOrMatched,
  required bool searching,
  required InstantMatchChatState? chat,
  required RecentMatchPayload? recentMatch,
}) {
  if (isIdleOrMatched && !searching) {
    if (chat?.isActive == true) return InstantMatchSheetPanel.matched;
    if (chat != null) return InstantMatchSheetPanel.ended;
    // Only a recent match the user can still open counts as matched. The
    // server keeps reporting an accepted match after its chat is over, with no
    // chat link; showing that as "matched" offered an Open chat that did nothing.
    final recentChatId = recentMatch?.chatId;
    if (recentChatId != null && recentChatId.isNotEmpty) {
      return InstantMatchSheetPanel.matched;
    }
  }
  return InstantMatchSheetPanel.form;
}

/// Prefers explicit `requestSent` boolean, falling back to `awaitingOther`.
bool isMatchRequestSent(MatchFoundPayload? match) {
  if (match == null) return false;
  if (match.requestSent != null) return match.requestSent!;
  return match.awaitingOther;
}

bool isMatchPartnerIn(MatchFoundPayload? match) =>
    match != null && match.partnerAccepted && !match.requested;

String matchTagLabel(MatchFoundPayload? match) {
  if (isMatchRequestSent(match)) return 'Request sent';
  if (match?.requested == true) return 'Match request';
  if (isMatchPartnerIn(match)) return "They're in";
  return 'Match found';
}

/// Formats remaining 24h chat duration (`useCountdown.js` `formatRemaining`).
String formatMatchRemaining(Duration remaining) {
  if (remaining.isNegative || remaining.inSeconds <= 0) return '0m';
  final hours = remaining.inHours;
  final mins = remaining.inMinutes.remainder(60);
  final secs = remaining.inSeconds.remainder(60);
  if (hours > 0) return '${hours}h ${mins}m';
  if (remaining.inMinutes >= 5) return '${remaining.inMinutes}m';
  return '${remaining.inMinutes}m ${secs.toString().padLeft(2, '0')}s';
}

/// Pure unread rule evaluator (`unreadRules.js`).
({bool count, bool markRead, String? messageId}) evaluateInstantMatchUnread({
  required Map<String, Object?>? message,
  required String? envelopeConversationId,
  required InstantMatchChatState? session,
  required String? currentUserId,
  required Set<String> countedMessageIds,
  required bool isViewing,
}) {
  if (message == null || session == null || !session.isActive) {
    return (count: false, markRead: false, messageId: null);
  }
  final sessionConvId = session.conversationId;
  if (sessionConvId == null || sessionConvId.isEmpty) {
    return (count: false, markRead: false, messageId: null);
  }

  final candidates = <String?>[
    message['conversationId']?.toString(),
    message['publicId']?.toString(),
    message['internalId']?.toString(),
    envelopeConversationId,
  ];
  final matchesSession = candidates.any((c) => c != null && c == sessionConvId);
  if (!matchesSession) {
    return (count: false, markRead: false, messageId: null);
  }

  if (message['from']?.toString() == 'me') {
    return (count: false, markRead: false, messageId: null);
  }
  final senderMap = message['sender'] is Map
      ? (message['sender'] as Map).cast<String, Object?>()
      : null;
  final senderId =
      (message['senderId'] ?? senderMap?['id'])?.toString() ?? '';
  if (currentUserId != null &&
      currentUserId.isNotEmpty &&
      senderId == currentUserId) {
    return (count: false, markRead: false, messageId: null);
  }

  final messageId = (message['id'] ?? message['tempId'] ?? message['clientId'])
      ?.toString();
  if (messageId != null &&
      messageId.isNotEmpty &&
      countedMessageIds.contains(messageId)) {
    return (count: false, markRead: false, messageId: null);
  }

  if (isViewing) {
    return (count: false, markRead: true, messageId: messageId);
  }
  return (count: true, markRead: false, messageId: messageId);
}
