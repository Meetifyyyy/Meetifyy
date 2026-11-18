import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/session/session_controller.dart';

/// The unread notification count behind the bell's dot
/// (useUnreadNotificationCount): read once per signed-in user after the first
/// screen, never considered stale; the socket and reading notifications keep
/// it current from then on ([set], wired with realtime, spike S2, and P7).
/// A failed read leaves it at 0, as the web's undefined data reads as 0.
final unreadNotificationsProvider = NotifierProvider<UnreadNotifications, int>(UnreadNotifications.new);

class UnreadNotifications extends Notifier<int> {
  @override
  int build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    if (userId == null) return 0;
    unawaited(_load());
    return 0;
  }

  Future<void> _load() async {
    await ref.read(appIdleProvider.future);
    if (!ref.mounted) return;
    try {
      final count = await ref.read(apiProvider).notifications.unreadCount();
      if (ref.mounted) state = count;
    } on ApiFailure {
      // Stays 0 until the next update.
    }
  }

  /// A new count from realtime or from reading notifications.
  void set(int count) => state = count < 0 ? 0 : count;
}
