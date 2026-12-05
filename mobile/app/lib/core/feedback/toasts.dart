import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../network/connectivity.dart';

/// The app's toasts (the web's `showToast`, shared/utils/toast.js), shown
/// above every page and sheet by the `ToastHost` in `MeetifyyApp`:
///
///     ref.read(toastsProvider).success('Post saved');
///
/// Widgets below the host can use `ToastHost.of(context)`, the same
/// controller. See mobile/docs/reference/toast.md.
final toastsProvider = Provider<ToastController>((ref) {
  final toasts = AppToasts();
  ref.onDispose(toasts.dispose);
  return toasts;
});

/// The app's toasts. One rule on top of the design system's: a failure toast
/// that follows a change request which got no answer at all (the connection
/// failed) says the centred "You're offline" instead of each screen's own
/// "Couldn't ...", so nobody sees an error for what is only a missing network.
/// A failure with no such request just before it (a form check, a server
/// refusal) is shown as it is.
class AppToasts extends ToastController {
  AppToasts({super.clock}) : _now = clock ?? DateTime.now;

  final DateTime Function() _now;
  DateTime? _connectionFailedAt;
  bool _deviceOffline = false;

  /// How long after a lost request a failure toast is that request's.
  static const lostRequestWindow = Duration(seconds: 3);

  /// A change request just got no answer. [deviceOffline]: the device had no
  /// network at the time. Only then does the next failure toast become
  /// "You're offline"; with a network it becomes [unreachableMessage], since
  /// the server (slow, down) is what failed, not the person's connection.
  void connectionFailed({required bool deviceOffline}) {
    _connectionFailedAt = _now();
    _deviceOffline = deviceOffline;
  }

  @override
  bool error(String message, {ToastPosition position = ToastPosition.bottom, Duration? duration}) {
    final failedAt = _connectionFailedAt;
    if (failedAt != null && _now().difference(failedAt) < lostRequestWindow) {
      return notice(_deviceOffline ? offlineMessage : unreachableMessage);
    }
    // Backstop: technical text (an exception, a stack, an HTML page) never
    // reaches a toast, whatever a caller passed.
    final shown = isPersonReadable(message) ? message : genericFailureMessage;
    return super.error(shown, position: position, duration: duration);
  }
}
