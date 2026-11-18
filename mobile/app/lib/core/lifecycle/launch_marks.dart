import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Start-up marks (launchReadiness.js `meetifyy:*` marks, launchPerfLog.js):
/// each is a Timeline event (visible in DevTools and a profile trace) and is
/// kept with its time since [start]. With `--dart-define=MEETIFYY_PERF=true`
/// the list is printed once the first screen is fully drawn, for the start-up
/// measurement script.
///
/// [fullyDrawn] also tells Android the launch is complete
/// (`Activity.reportFullyDrawn`, the time-to-full-display in Android vitals),
/// once.
abstract final class LaunchMarks {
  static const _print = bool.fromEnvironment('MEETIFYY_PERF');
  static const _channel = MethodChannel('app.meetifyy/system_ui');

  static final Stopwatch _clock = Stopwatch();
  static final List<(String, Duration)> _entries = [];
  static bool _fullyDrawn = false;

  /// The process's start as far as Dart can tell (bootstrap's first line).
  static void start() {
    if (!_clock.isRunning) _clock.start();
  }

  static List<(String, Duration)> get entries => List.unmodifiable(_entries);

  static void mark(String name) {
    _entries.add((name, _clock.elapsed));
    developer.Timeline.instantSync('meetifyy:$name');
  }

  /// The first screen shows its real content; reported once.
  static void fullyDrawn(String what) {
    if (_fullyDrawn) return;
    _fullyDrawn = true;
    mark('fully-drawn:$what');
    // Fire-and-forget: a missing channel (tests, another host) changes nothing.
    unawaited(_channel.invokeMethod<void>('fullyDrawn', what).catchError((Object _) {}));
    if (_print) {
      for (final (name, at) in _entries) {
        debugPrint('meetifyy launch ${at.inMilliseconds.toString().padLeft(5)} ms  $name');
      }
    }
  }

  @visibleForTesting
  static void reset() {
    _entries.clear();
    _fullyDrawn = false;
  }
}
