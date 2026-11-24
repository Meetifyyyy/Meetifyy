import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_realtime/meetifyy_realtime.dart';

import '../../../core/lifecycle/app_idle.dart';
import '../../../core/network/api_provider.dart';
import '../../../core/realtime/realtime_service.dart';
import '../../../core/session/session_controller.dart';

/// The unread notification count behind the bell's dot
/// (useUnreadNotificationCount): read once per signed-in user after the first
/// screen, never considered stale. From then on the server pushes it
/// (`notification:count`, `notifications:unread_count`; applyPushedUnreadCount)
/// and every reconnect after the first reads it again, since a push sent while
/// the socket was down is gone (useGlobalSocketSync). Reading notifications
/// updates it too ([set], P7). A failed read leaves it at 0, as the web's
/// undefined data reads as 0.
final unreadNotificationsProvider = NotifierProvider<UnreadNotifications, int>(UnreadNotifications.new);

class UnreadNotifications extends Notifier<int> {
  @override
  int build() {
    final userId = ref.watch(sessionControllerProvider.select((s) => s.user?.id));
    if (userId == null) return 0;
    final realtime = ref.watch(realtimeProvider);
    if (realtime != null) {
      var connectedBefore = realtime.connected;
      final events = realtime.events
          .where((e) => e.name == 'notification:count' || e.name == 'notifications:unread_count')
          .listen((e) => _applyPushed(e.data));
      final lifecycle = realtime.lifecycle.where((e) => e is SocketConnected).listen((_) {
        if (connectedBefore) unawaited(_read());
        connectedBefore = true;
      });
      ref.onDispose(() {
        unawaited(events.cancel());
        unawaited(lifecycle.cancel());
      });
    }
    unawaited(_load());
    return 0;
  }

  /// `{count}` from the server; anything else is ignored.
  void _applyPushed(Object? payload) {
    final count = payload is Map ? payload['count'] : null;
    if (count is num && count.isFinite && count >= 0) state = count.toInt();
  }

  Future<void> _load() async {
    await ref.read(appIdleProvider.future);
    await _read();
  }

  Future<void> _read() async {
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

  /// Re-fetches the unread count from the server.
  Future<void> refresh() => _read();
}
