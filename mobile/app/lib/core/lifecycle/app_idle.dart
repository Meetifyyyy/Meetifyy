import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Completes once the first screen has been drawn and the app is idle, or 3 s
/// after it was first asked for, whichever comes first (useAppIdle.js:
/// `requestIdleCallback(…, {timeout: 3000})`). Work that must not compete with
/// the first screen waits for it: the bell's count, the drawer's communities.
final appIdleProvider = FutureProvider<void>((ref) {
  final done = Completer<void>();
  void finish() {
    if (!done.isCompleted) done.complete();
  }

  final timeout = Timer(const Duration(seconds: 3), finish);
  var disposed = false;
  ref.onDispose(() {
    disposed = true;
    timeout.cancel();
  });

  // Idle is the end of a frame with nothing animating. Not
  // `scheduleTask(Priority.idle)`: the scheduler refuses an idle task while
  // any animation ticks and re-posts it on every event-loop turn, spinning the
  // CPU for the whole animation; under a test's fake clock time never moves,
  // so it spun forever and the memory ran away (R-22, Home launched at a
  // remembered offset, whose scroll settles with an animation). Frames are
  // drawn anyway while something animates, so waiting for them costs nothing.
  Future<void> waitForIdleFrame() async {
    final scheduler = SchedulerBinding.instance;
    while (!disposed && !done.isCompleted) {
      await scheduler.endOfFrame;
      if (scheduler.transientCallbackCount == 0) finish();
    }
  }

  unawaited(waitForIdleFrame().catchError((Object _) => finish()));
  return done.future;
});
