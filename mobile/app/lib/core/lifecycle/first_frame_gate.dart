import 'dart:async';

import 'package:flutter/widgets.dart';

import 'launch_marks.dart';

/// Holds the app's first frame until the first screen has what it shows, so
/// the native splash (held until Flutter draws, D-038) lifts straight onto
/// finished content (mobile/launchReadiness.js, without its WebView polling).
///
/// The frame is built and laid out as usual but not sent to the engine. While
/// that happens the first screen may [waitFor] its essentials (the opening
/// screen's front photos, decoded at the size they are drawn); when they are
/// ready, or right after that first build when nothing asked, or at [cap] at
/// the latest (the web's 900 ms), the frame is released.
class FirstFrameGate {
  FirstFrameGate._(this._binding, Duration cap) {
    _binding.deferFirstFrame();
    _since.start();
    _capEnd = cap;
    _timer = Timer(cap, () => _release('timer'));
  }

  static FirstFrameGate? _current;

  /// Starts holding; call before `runApp`.
  static FirstFrameGate hold(WidgetsBinding binding, {Duration cap = const Duration(milliseconds: 900)}) =>
      _current = FirstFrameGate._(binding, cap);

  /// True while the first frame is still held.
  static bool get holding => _current?._released == false;

  /// Runs [callback] once the first frame has really been shown: after the
  /// release, at the end of the frame that follows it. With no gate, after the
  /// next frame.
  static void afterFirstFrameShown(VoidCallback callback) {
    final gate = _current;
    void schedule() {
      final binding = gate?._binding ?? WidgetsBinding.instance;
      binding
        ..addPostFrameCallback((_) => callback())
        ..scheduleFrame();
    }

    if (gate == null || gate._released) {
      schedule();
    } else {
      unawaited(gate._done.future.then((_) => schedule()));
    }
  }

  /// The first frame also waits for [ready] (ignored once released).
  static void waitFor(Future<void> ready) {
    final gate = _current;
    if (gate == null || gate._released) return;
    gate._pending++;
    unawaited(
      ready.catchError((Object _) {}).whenComplete(() {
        gate._pending--;
        if (gate._pending == 0 && gate._built) gate._release('ready');
      }),
    );
  }

  /// Holds the first frame for up to [total] since [hold] instead of the
  /// usual cap, for a first screen whose essentials can take longer (the
  /// introduction waiting for the server). Never shortens; ignored once
  /// released.
  static void extendCap(Duration total) {
    final gate = _current;
    if (gate == null || gate._released || total <= gate._capEnd) return;
    gate._capEnd = total;
    final left = total - gate._since.elapsed;
    if (left <= Duration.zero) return;
    gate._timer.cancel();
    gate._timer = Timer(left, () => gate._release('timer'));
  }

  final WidgetsBinding _binding;
  final Completer<void> _done = Completer<void>();
  final Stopwatch _since = Stopwatch();
  late Duration _capEnd;
  late Timer _timer;
  int _pending = 0;
  bool _built = false;
  bool _released = false;

  /// The first frame has been built: release now unless something waits.
  void firstBuildDone() {
    _built = true;
    if (_pending == 0) _release('frames');
  }

  void _release(String via) {
    if (_released) return;
    _released = true;
    _timer.cancel();
    LaunchMarks.mark('splash-release:$via');
    _binding.allowFirstFrame();
    _done.complete();
  }
}
