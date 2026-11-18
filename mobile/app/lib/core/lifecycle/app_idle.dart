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
  ref.onDispose(timeout.cancel);
  final scheduler = SchedulerBinding.instance;
  unawaited(
    scheduler.endOfFrame.then((_) => scheduler.scheduleTask<void>(finish, Priority.idle)).catchError((Object _) {
      finish();
    }),
  );
  return done.future;
});
