import 'package:flutter/widgets.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// Confirmation sheet for muting or unmuting conversation alerts (`MuteAlertsModal.jsx`).
Future<bool> showMuteAlertsSheet(
  BuildContext context, {
  required bool currentlyMuted,
  required String chatName,
}) {
  return showConfirmSheet(
    context: context,
    title: currentlyMuted ? 'Unmute Alerts?' : 'Mute Alerts?',
    description: currentlyMuted
        ? 'You will start receiving message notifications from $chatName again.'
        : 'You won\'t get message notifications or unread badge increments from $chatName.',
    confirmText: currentlyMuted ? 'Unmute' : 'Mute',
    destructive: false,
    icon: currentlyMuted
        ? MeetifyyIcons.notificationOn
        : MeetifyyIcons.notificationOff,
  );
}
