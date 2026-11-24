import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Confirmation dialog for clearing local/server chat history (`ClearChatModal.jsx`).
Future<bool> showClearChatSheet(BuildContext context, {String? title}) {
  return showConfirmSheet(
    context: context,
    title: 'Clear Chat History?',
    description: title != null && title.isNotEmpty
        ? 'All messages in "$title" will be cleared for you. Others will still see the conversation.'
        : 'All messages in this chat will be cleared for you. Others will still see the conversation.',
    confirmText: 'Clear Chat',
    destructive: true,
    icon: MeetifyyIcons.trash2,
  );
}
