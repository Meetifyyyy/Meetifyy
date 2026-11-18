import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// The app's toasts (the web's `showToast`, shared/utils/toast.js), shown
/// above every page and sheet by the `ToastHost` in `MeetifyyApp`:
///
///     ref.read(toastsProvider).success('Post saved');
///
/// Widgets below the host can use `ToastHost.of(context)`, the same
/// controller. See mobile/docs/reference/toast.md.
final toastsProvider = Provider<ToastController>((ref) {
  final toasts = ToastController();
  ref.onDispose(toasts.dispose);
  return toasts;
});
