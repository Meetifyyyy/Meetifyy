import 'package:flutter/widgets.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

/// What a list or page shows when its load failed and nothing saved is there to
/// show instead: the offline state when the connection is what failed (nothing
/// to retry by hand: it loads when the network is back), otherwise "Something
/// went wrong" with Try Again. A server or decoding failure is never called
/// offline.
Widget loadFailedState(Object? error, {required String offlineMessage, required VoidCallback onRetry}) =>
    isConnectionFailure(error) ? OfflineState(message: offlineMessage) : ErrorState(onRetry: onRetry);
