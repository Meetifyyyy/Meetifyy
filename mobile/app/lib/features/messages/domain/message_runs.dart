import 'package:meetifyy_api/meetifyy_api.dart';

/// Display metadata computed once per message run (`messageRuns.js` +
/// `ChatMessageList.jsx`).
class MessageDisplayMeta {
  const MessageDisplayMeta({
    required this.dateLabel,
    required this.timeLabel,
    required this.isRunContinuation,
    required this.showStatusLine,
  });

  /// Non-null when a centered date separator chip precedes this message.
  final String? dateLabel;

  /// Preformatted local timestamp (`h:mm AM/PM`) computed once per list snapshot.
  final String timeLabel;

  /// True when top vertical spacing closes to `--msg-gap-run` (`2.4 px`)
  /// instead of `--msg-gap` (`8 px`).
  final bool isRunContinuation;

  /// True when `"Sending…"` / `"Sent"` / `"Seen"` / failed status appears under
  /// an own bubble.
  final bool showStatusLine;
}

/// Formats date separator labels (`"Today"`, `"Yesterday"`, weekday `< 7d`,
/// or `"MMM D, YYYY"`).
String formatMessageDateLabel(DateTime localTime, {DateTime? now}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final target = localTime.toLocal();
  final today = DateTime(ref.year, ref.month, ref.day);
  final day = DateTime(target.year, target.month, target.day);
  final diffDays = today.difference(day).inDays;
  if (diffDays == 0) return 'Today';
  if (diffDays == 1) return 'Yesterday';
  if (diffDays > 1 && diffDays < 7) {
    const weekdays = [
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return weekdays[target.weekday - 1];
  }
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${months[target.month - 1]} ${target.day}, ${target.year}';
}

/// Formats bubble timestamp (`h:mm AM/PM`).
String formatMessageTime(DateTime localTime) {
  final t = localTime.toLocal();
  final hour12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final minute = t.minute.toString().padLeft(2, '0');
  final suffix = t.hour >= 12 ? 'PM' : 'AM';
  return '$hour12:$minute $suffix';
}

String _authorKey(
  ChatMessage msg,
  String? viewerId, {
  required bool isGroup,
}) {
  if (msg.isMe(viewerId)) return 'me';
  if (!isGroup) return 'them';
  final id = msg.senderId.trim();
  return id.isEmpty ? 'them' : 'user:$id';
}

/// Computes date separators, same-author run tightening, and status line
/// visibility across chronological [messages] (`oldest -> newest`).
List<MessageDisplayMeta> computeMessageDisplayMeta(
  List<ChatMessage> messages, {
  required String? viewerId,
  required bool isGroup,
  DateTime? now,
}) {
  if (messages.isEmpty) return const <MessageDisplayMeta>[];

  // Find latest confirmed own message (or latest message overall by viewer).
  var latestOwnIndex = -1;
  for (var i = messages.length - 1; i >= 0; i--) {
    if (!messages[i].isSystem && messages[i].isMe(viewerId)) {
      latestOwnIndex = i;
      break;
    }
  }

  final out = <MessageDisplayMeta>[];
  String? prevDayKey;
  var prevHasStatusLine = false;

  for (var i = 0; i < messages.length; i++) {
    final msg = messages[i];
    final dt = DateTime.fromMillisecondsSinceEpoch(
      msg.timestamp > 0
          ? msg.timestamp
          : (DateTime.tryParse(msg.createdAt)?.millisecondsSinceEpoch ?? 0),
    ).toLocal();
    final dayKey = '${dt.year}-${dt.month}-${dt.day}';
    final dateLabel =
        dayKey != prevDayKey ? formatMessageDateLabel(dt, now: now) : null;
    final timeLabel = formatMessageTime(dt);
    prevDayKey = dayKey;

    final me = msg.isMe(viewerId);
    final showStatusLine = !msg.isSystem &&
        me &&
        (msg.isFailed || msg.queued || i == latestOwnIndex);

    final isPostReply = !msg.isUnsent &&
        msg.replyTo != null &&
        msg.replyTo!.isPostReply;
    final opensWithLabel = (isGroup && !me && !msg.isSystem) || isPostReply;

    var continuation = false;
    if (i > 0 &&
        dateLabel == null &&
        !msg.isSystem &&
        !prevHasStatusLine &&
        !opensWithLabel) {
      final prev = messages[i - 1];
      if (!prev.isSystem) {
        continuation = _authorKey(prev, viewerId, isGroup: isGroup) ==
            _authorKey(msg, viewerId, isGroup: isGroup);
      }
    }

    out.add(
      MessageDisplayMeta(
        dateLabel: dateLabel,
        timeLabel: timeLabel,
        isRunContinuation: continuation,
        showStatusLine: showStatusLine,
      ),
    );
    prevHasStatusLine = showStatusLine;
  }
  return out;
}
