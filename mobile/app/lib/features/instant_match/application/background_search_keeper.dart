import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/background_search.dart';
import '../../../core/realtime/realtime_service.dart';
import 'instant_match_controller.dart';

/// Keeps an Instant Match search alive while the app is in the background and
/// after it is closed (owner decisions 2026-11-28).
///
/// While someone is searching, or a match is waiting for their answer, the
/// socket is held through backgrounding ([RealtimeService.holdInBackground])
/// and Android's foreground service keeps the process running. Both are let
/// go the moment the search ends. Closing the app keeps the service, and the
/// engine running this code, alive (BackgroundSearchService.kt), so the
/// search, its notification and "Stop searching" carry on with no UI.
///
/// Mounted once by `InstantMatchHost`.
final backgroundSearchKeeperProvider = Provider<void>((ref) {
  final platform = ref.watch(backgroundSearchPlatformProvider);
  var running = false;
  // The connection this keeper is holding, so dispose can let it go (a Ref
  // cannot be read there).
  RealtimeService? held;

  void apply(InstantMatchStatus status) {
    final keep = status == InstantMatchStatus.searching ||
        status == InstantMatchStatus.matchFound ||
        status == InstantMatchStatus.waiting;
    final rt = ref.read(realtimeProvider);
    if (!identical(rt, held)) held?.holdInBackground(false);
    held = rt;
    rt?.holdInBackground(keep);
    if (keep) {
      final text = status == InstantMatchStatus.searching
          ? "Searching for a match... We'll let you know."
          : 'You have a match waiting for your answer.';
      // Started (or retitled) every change while on, so the text follows.
      running = true;
      unawaited(platform.start(text));
    } else if (running) {
      running = false;
      unawaited(platform.stop());
    }
  }

  ref.listen<InstantMatchStatus>(
    instantMatchProvider.select((s) => s.status),
    (_, next) => apply(next),
    fireImmediately: true,
  );

  final stops = platform.stopRequests.listen((_) {
    final im = ref.read(instantMatchProvider);
    final ctrl = ref.read(instantMatchProvider.notifier);
    if (im.isSearching) {
      unawaited(ctrl.cancelSearch());
    } else if (im.isResponding) {
      unawaited(ctrl.declineOrWithdrawMatch());
    }
  });

  ref.onDispose(() {
    unawaited(stops.cancel());
    held?.holdInBackground(false);
    if (running) unawaited(platform.stop());
  });
});
