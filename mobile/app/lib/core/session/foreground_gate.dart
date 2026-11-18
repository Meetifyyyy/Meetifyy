import 'dart:async';

import 'package:flutter/widgets.dart';

/// Completes when the app is in the foreground (`whenForeground` on the web).
///
/// Token rotation waits on it: a refresh started while backgrounded can be
/// killed between the server rotating the pair and the app storing it, and
/// the next use of the old refresh token then revokes the whole session
/// family (R-05). Before the first lifecycle report (cold start) the app is
/// treated as in the foreground: the activity is starting visibly.
class ForegroundGate with WidgetsBindingObserver {
  ForegroundGate();

  Completer<void>? _waiting;

  Future<void> wait() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (state == null || state == AppLifecycleState.resumed) return Future<void>.value();
    final waiting = _waiting;
    if (waiting != null) return waiting.future;
    final completer = Completer<void>();
    _waiting = completer;
    WidgetsBinding.instance.addObserver(this);
    return completer.future;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    WidgetsBinding.instance.removeObserver(this);
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }
}
