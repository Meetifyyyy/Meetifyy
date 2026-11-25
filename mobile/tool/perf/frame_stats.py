#!/usr/bin/env python3
"""Frame pacing of an app on the phone while a gesture runs, from SurfaceFlinger.

    python3 -I mobile/tool/perf/frame_stats.py <package> <label> -- "<adb shell command>" ...

    # four flings of Home in the mock app
    python3 -I mobile/tool/perf/frame_stats.py app.meetifyy.flutter.mock "home flings" -- \
        "input swipe 540 1900 540 500 150" "sleep 1.2" "input swipe 540 600 540 2000 150" "sleep 1.2"

Reads the present times of every frame of the app's surface (the Flutter
SurfaceView's BLAST layer; for the Capacitor WebView, the activity's own
layer) between `--latency-clear` and the end of the commands, and prints the
frame interval percentiles and the frames that took over 1.5 vsyncs. Gaps over
200 ms are idle time between gestures and are left out.

Profile or release builds only (a debug build runs uncompiled code). Set
ADB and DEVICE when they are not ~/.local/android/sdk/platform-tools/adb and
the only connected phone.
"""

import os
import statistics
import subprocess
import sys

ADB = [os.environ.get('ADB', os.path.expanduser('~/.local/android/sdk/platform-tools/adb'))]
if os.environ.get('DEVICE'):
    ADB += ['-s', os.environ['DEVICE']]


def sh(command: str) -> str:
    return subprocess.run(ADB + ['shell', command], capture_output=True, text=True).stdout


def layer_for(package: str) -> str:
    layers = [l.strip() for l in sh('dumpsys SurfaceFlinger --list').splitlines() if package + '/' in l]
    for prefer in ('SurfaceView[', ''):
        for layer in layers:
            if layer.startswith(prefer) and '(BLAST)' in layer:
                return layer
    raise SystemExit(f'no surface for {package}; is it on screen? layers: {layers}')


def main() -> int:
    if '--' not in sys.argv or sys.argv.index('--') < 3:
        print(__doc__)
        return 2
    package, label = sys.argv[1], sys.argv[2]
    commands = sys.argv[sys.argv.index('--') + 1:]
    layer = layer_for(package)
    sh(f'dumpsys SurfaceFlinger --latency-clear "{layer}"')
    for command in commands:
        sh(command)
    out = sh(f'dumpsys SurfaceFlinger --latency "{layer}"').split('\n')
    period = int(out[0]) / 1e6
    present = sorted(
        int(row.split()[1])
        for row in out[1:]
        if len(row.split()) == 3 and 0 < int(row.split()[1]) < 2**62
    )
    intervals = [(b - a) / 1e6 for a, b in zip(present, present[1:])]
    intervals = [x for x in intervals if x < 200]
    if len(intervals) < 2:
        print(f'{label}: no frames (nothing moved?)')
        return 1
    q = statistics.quantiles(intervals, n=100)
    slow = sum(1 for x in intervals if x > period * 1.5)
    print(
        f'{label}: {len(intervals) + 1} frames, vsync {period:.2f} ms, '
        f'p50 {q[49]:.1f} p90 {q[89]:.1f} p99 {q[98]:.1f} max {max(intervals):.1f} ms, '
        f'over 1.5 vsync: {slow} ({100 * slow / len(intervals):.1f}%)'
    )
    return 0


if __name__ == '__main__':
    sys.exit(main())
