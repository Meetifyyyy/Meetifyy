import 'package:meetifyy_api/meetifyy_api.dart';

/// Client-side unsend visibility window (`unsendWindow.js`: 15 minutes).
const Duration unsendWindow = Duration(minutes: 15);

bool canOfferUnsend(ChatMessage message, {DateTime? now}) {
  final sentAt = message.timestamp > 0
      ? DateTime.fromMillisecondsSinceEpoch(message.timestamp)
      : DateTime.tryParse(message.createdAt);
  if (sentAt == null) return true;
  final current = now ?? DateTime.now();
  return current.difference(sentAt) <= unsendWindow;
}

/// User-facing copy when `DELETE /api/messages/msg/:id` refuses an unsend.
String unsendErrorMessage(Object? error) {
  if (error is HttpFailure) {
    final code = (error.code ?? '').toUpperCase();
    if (code == 'UNSEND_WINDOW_EXPIRED') {
      return 'Messages can only be unsent within 15 minutes';
    }
    if (code == 'NOT_A_MEMBER') {
      return "You're no longer in this group";
    }
    return "Couldn't unsend";
  }
  if (error is NetworkFailure || error is TimeoutFailure) {
    return "Couldn't unsend. Check your connection.";
  }
  return "Couldn't unsend";
}
