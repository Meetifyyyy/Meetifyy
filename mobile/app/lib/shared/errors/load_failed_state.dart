import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meetifyy_api/meetifyy_api.dart';
import 'package:meetifyy_ui/meetifyy_ui.dart';

import '../../core/network/connectivity.dart';

/// What a list or page shows when its load failed and nothing saved is there to
/// show instead. One widget for every such place, so they all behave the same:
///
/// - the connection failed: the offline state ([offlineMessage]); with a Try
///   Again only when the device thinks it is online (a network that carries
///   nothing); truly offline, the page loads by itself when the network returns;
/// - anything else (a server or decoding failure): "Something went wrong" with
///   Try Again, never called offline;
/// - **Try Again does not flicker.** Tapping it turns the button into a spinner
///   in place and keeps this view up until the load answers, and for at least
///   [minimumSpin] so a failure that comes straight back does not blink. The
///   screen has to keep this view while it retries: the controller behind
///   [onRetry] must not switch to a skeleton or clear the error first.
class LoadFailed extends ConsumerStatefulWidget {
  const LoadFailed({
    super.key,
    required this.error,
    required this.offlineMessage,
    required this.onRetry,
    this.title,
    this.message,
  });

  final Object? error;
  final String offlineMessage;

  /// The load again; completes when it has answered, either way.
  final Future<void> Function() onRetry;

  /// Replace the default words of the error state ("Something went wrong").
  final String? title;
  final String? message;

  /// The shortest a retry shows its spinner.
  static const minimumSpin = Duration(milliseconds: 600);

  @override
  ConsumerState<LoadFailed> createState() => _LoadFailedState();
}

class _LoadFailedState extends ConsumerState<LoadFailed> {
  bool _retrying = false;

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await Future.wait<void>([
        widget.onRetry(),
        Future<void>.delayed(LoadFailed.minimumSpin),
      ]);
    } on Object {
      // The load shows its own failure through the state it owns.
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // "You're offline" only when the device has no network. A request that got
    // no answer while the device is online means the server is slow or down:
    // that is said as it is, with Try Again, never blamed on the connection.
    final online = ref.watch(onlineProvider);
    if (!online) return OfflineState(message: widget.offlineMessage);
    if (isConnectionFailure(widget.error)) {
      return ErrorState(
        title: "Couldn't reach Meetifyy",
        message: 'The server did not answer. Try again in a moment.',
        onRetry: () => unawaited(_retry()),
        retrying: _retrying,
      );
    }
    return ErrorState(
      title: widget.title ?? 'Something went wrong',
      // Backstop: a caller's text is shown only if it reads as a sentence for a
      // person; technical text never reaches the screen.
      message: (widget.message != null && isPersonReadable(widget.message!))
          ? widget.message!
          : 'There was an error loading the data.',
      onRetry: () => unawaited(_retry()),
      retrying: _retrying,
    );
  }
}
