import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../feedback/toasts.dart';
import 'connectivity.dart';

/// What is refused offline, each with the sentence it shows (shared/lib/
/// offlineGuard.js). Messages are not here: they queue in the outbox.
enum OfflineKind {
  post("You're offline. Your post is saved as a draft; post it when you're back online."),
  comment("You're offline. Your comment is saved as a draft; send it when you're back online."),
  activity("You're offline. What you've entered is kept; create your activity when you're back online."),
  community("You're offline. What you've entered is kept; create your community when you're back online."),
  event("You're offline. What you've entered is kept; create your event when you're back online."),
  support("You're offline. Your request is kept on this screen; send it when you're back online."),
  action("You're offline. Reconnect to do that.");

  const OfflineKind(this.message);

  final String message;
}

/// An action refused for lack of a network.
class OfflineFailure implements Exception {
  const OfflineFailure([this.kind = OfflineKind.action]);

  final OfflineKind kind;

  String get message => kind.message;

  @override
  String toString() => 'OfflineFailure: $message';
}

/// What an action does with no network (offlineGuard.js):
///
/// - creates (post, comment, activity, community, event, support request) and
///   toggles (like, follow, join, save) are **refused**, with a sentence, and
///   nothing optimistic is applied: an optimistic flip rolled back seconds
///   later is a lie in two steps;
/// - a tap that would *start* something needing the server (open the photo
///   picker, a create form, look for a match) gets the short centred
///   "You're offline" and nothing starts.
///
/// Call it first, before anything optimistic or destructive.
class OfflineGuard {
  OfflineGuard({required this.onlineNow, required this.toasts});

  /// Reads the device's network status (`onlineProvider`).
  final bool Function() onlineNow;
  final ToastController toasts;

  bool get isOnline => onlineNow();

  /// True, after the error toast saying why (4 s), when offline.
  bool blockIfOffline([OfflineKind kind = OfflineKind.action]) {
    if (onlineNow()) return false;
    toasts.error(kind.message, duration: const Duration(seconds: 4));
    return true;
  }

  /// True, after the centred notice, when offline (`refuseOffline`).
  bool refuseOffline() {
    if (onlineNow()) return false;
    toasts.notice(offlineMessage);
    return true;
  }

  /// Throws [OfflineFailure] without a toast, for code that reports its own
  /// failures.
  void assertOnline([OfflineKind kind = OfflineKind.action]) {
    if (!onlineNow()) throw OfflineFailure(kind);
  }

  /// Runs [action] online; offline, shows why and throws [OfflineFailure]
  /// without calling it (useGuardedMutation).
  Future<T> guard<T>(OfflineKind kind, Future<T> Function() action) {
    if (blockIfOffline(kind)) return Future.error(OfflineFailure(kind));
    return action();
  }

  /// The sentence for a failed submit: an offline refusal says why; a
  /// request that never got an answer promises the draft is kept; anything
  /// else keeps the server's own words.
  String submitErrorMessage(Object error, {String fallback = 'Something went wrong. Try again.'}) {
    switch (error) {
      case OfflineFailure(:final message):
        return message;
      case NetworkFailure() || TimeoutFailure():
        return onlineNow() ? "Couldn't reach Meetifyy. What you wrote is kept; try again." : OfflineKind.action.message;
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
