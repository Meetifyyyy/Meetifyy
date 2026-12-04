import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';

/// Frame timings for measurement builds (`--dart-define=MEETIFYY_PERF=true`):
/// frames are grouped into bursts (an animation, a scroll) separated by 300 ms
/// without a frame, and each burst is printed when it ends, e.g.
///
///     meetifyy frames  48  build p50 2.1 max 4.3  raster p50 3.0 max 9.8  over budget 1 (build/raster ms: #0 3/21)
///
/// The budget is the display's frame interval (16.7 ms at 60 Hz).
abstract final class FrameReport {
  static const enabled = bool.fromEnvironment('MEETIFYY_PERF');
  static const _quiet = Duration(milliseconds: 300);

  static final List<FrameTiming> _burst = [];
  static Timer? _end;
  static bool _started = false;
  static double _fallbackRefreshRate = 60;

  /// Starts collecting; does nothing unless [enabled].
  static void start({double refreshRate = 60}) {
    if (!enabled || _started) return;
    _started = true;
    _fallbackRefreshRate = refreshRate > 0 ? refreshRate : 60;
    SchedulerBinding.instance.addTimingsCallback((timings) {
      _burst.addAll(timings);
      _end?.cancel();
      _end = Timer(_quiet, _flush);
    });
  }

  /// The last burst of at least [_shown] frames (an animation or a scroll),
  /// for an on-screen readout (the Component Lab): on some phones (vivo) the
  /// log daemon drops app output. Shorter bursts are left out, among them the
  /// one frame that redraws the readout itself.
  static final last = ValueNotifier<String?>(null);
  static const _shown = 10;

  static void _flush() {
    if (_burst.isEmpty) return;
    final displays = ui.PlatformDispatcher.instance.displays;
    final liveHz = displays.isNotEmpty ? displays.first.refreshRate : 0.0;
    final hz = liveHz > 0 ? liveHz : _fallbackRefreshRate;
    final budget = Duration(microseconds: (1e6 / hz).round());
    final line = summarize(List.of(_burst), budget);
    debugPrint(line);
    unawaited(_append(line));
    if (_burst.length >= _shown) last.value = line;
    _burst.clear();
  }

  /// Also kept in `Android/data/<package>/files/frames.log`, which `adb
  /// shell cat` can read: the vivo log daemon drops these lines, so a
  /// measurement read from logcat alone saw nothing.
  static Future<void> _append(String line) async {
    try {
      final dir = await getExternalStorageDirectory();
      if (dir == null) return;
      await File('${dir.path}/frames.log').writeAsString('${DateTime.now().toIso8601String()} $line\n', mode: FileMode.append, flush: true);
    } on Object {
      // Measurement only; never in the way.
    }
  }

  /// One burst as a line (exposed for tests).
  @visibleForTesting
  static String summarize(List<FrameTiming> frames, Duration budget) {
    double ms(Duration d) => d.inMicroseconds / 1000;
    String stats(List<double> v) {
      v.sort();
      return 'p50 ${v[v.length ~/ 2].toStringAsFixed(1)} max ${v.last.toStringAsFixed(1)}';
    }

    final build = [for (final f in frames) ms(f.buildDuration)];
    final raster = [for (final f in frames) ms(f.rasterDuration)];
    final slow = [
      for (var i = 0; i < frames.length; i++)
        if (frames[i].buildDuration > budget || frames[i].rasterDuration > budget)
          '#$i ${ms(frames[i].buildDuration).toStringAsFixed(0)}/${ms(frames[i].rasterDuration).toStringAsFixed(0)}',
    ];
    return 'meetifyy frames ${frames.length.toString().padLeft(3)}  build ${stats(build)}  raster ${stats(raster)}  '
        'over budget ${slow.length}${slow.isEmpty ? '' : ' (build/raster ms: ${slow.join(', ')})'}';
  }
}
