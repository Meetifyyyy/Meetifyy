import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../feedback/toasts.dart';
import 'connectivity.dart';

/// An action refused for lack of a network.
class OfflineFailure implements Exception {
  const OfflineFailure();

  String get message => offlineMessage;

  @override
  String toString() => 'OfflineFailure: $message';
}

/// What an action does with no network (owner, 2026-12-05): every action that
/// would send a request (post, comment, like, follow, join, report, delete,
/// upload, save, vote, edit...) is **refused** with the one centred
/// "You're offline" notice, and nothing else happens: no request, no
/// optimistic change, no error screen, and what the person typed or picked
/// stays where it is. Reads show the saved copy silently.
///
/// [refuseOffline] is the only way to say it. `check_code` refuses
/// `notice(offlineMessage)` anywhere else, so no surface invents its own words.
/// Messages are not refused: they queue in the outbox.
///
/// Call it first, before anything optimistic or destructive.
class OfflineGuard {
  OfflineGuard({required this.onlineNow, required this.toasts});

  /// Reads the device's network status (`onlineProvider`).
  final bool Function() onlineNow;
  final ToastController toasts;

  bool get isOnline => onlineNow();

  /// True, after the centred "You're offline" notice, when offline.
  bool refuseOffline() {
    if (onlineNow()) return false;
    toasts.notice(offlineMessage);
    return true;
  }

  /// True, after a centred notice, when [error] is a request that got no
  /// answer at all. For a form whose submit failed: the caller keeps the form
  /// and what was entered, and shows no error text. The notice says
  /// "You're offline" only when the device has no network; with a network the
  /// server is what failed, and it says so.
  bool refuseIfLost(Object error) {
    if (!isConnectionFailure(error)) return false;
    toasts.notice(onlineNow() ? unreachableMessage : offlineMessage);
    return true;
  }

  /// Runs [action] online; offline, shows the notice and throws
  /// [OfflineFailure] without calling it (useGuardedMutation).
  Future<T> guard<T>(Future<T> Function() action) {
    if (refuseOffline()) return Future.error(const OfflineFailure());
    return action();
  }

  /// The sentence for a failed submit: offline says so; a request that never
  /// got an answer promises the draft is kept; anything else keeps the
  /// server's own words.
  String submitErrorMessage(Object error, {String fallback = 'Something went wrong. Try again.'}) {
    switch (error) {
      case OfflineFailure(:final message):
        return message;
      case NetworkFailure() || TimeoutFailure():
        return onlineNow() ? "Couldn't reach Meetifyy. What you wrote is kept; try again." : offlineMessage;
      case ApiFailure(:final message) when message.trim().isNotEmpty:
        return message;
      case _:
        return fallback;
    }
  }
}

final offlineGuardProvider = Provider<OfflineGuard>(
  (ref) => OfflineGuard(onlineNow: () => ref.read(onlineProvider), toasts: ref.read(toastsProvider)),
);
