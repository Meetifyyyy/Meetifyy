#!/usr/bin/env bash
# Start-up and resume measurements on a connected phone, for one installed app.
# Read-only: it never installs, clears data or signs in/out.
#
#   tool/perf/startup_matrix.sh <package> [runs] [scenarios...]
#   tool/perf/startup_matrix.sh app.meetifyy.dev 5 cold warm trim offline
#
# Scenarios (default: all four):
#   cold     force-stop, launch: `am start -W` TotalTime + a screen recording
#            read by settle.py (first change, visually settled, late pop-ins)
#   warm     HOME, wait 3 s, launch again (resume of a live process)
#   trim     HOME, `am send-trim-memory <pkg> RUNNING_CRITICAL`, launch again
#            (what a low-memory phone does to a backgrounded app)
#   offline  airplane mode on, cold start + recording, airplane mode OFF again
#            (always, even when interrupted)
#
# Long-background resume (>10 min) is not automated: run `warm` by hand after
# leaving the app in the background. Output: one Markdown table on stdout,
# recordings in $OUT (default: the session scratchpad or /var/tmp).
set -euo pipefail

pkg="${1:?usage: $0 <package> [runs] [scenarios...]}"
runs="${2:-5}"
shift $(( $# >= 2 ? 2 : $# ))
scenarios=("$@"); [[ ${#scenarios[@]} -eq 0 ]] && scenarios=(cold warm trim offline)

adb="${ADB:-$HOME/.local/android/sdk/platform-tools/adb}"
here="$(cd "$(dirname "$0")" && pwd)"
out="${OUT:-/var/tmp/meetifyy-perf}/$(date +%Y%m%d-%H%M%S)-$pkg"
mkdir -p "$out"

activity="$("$adb" shell cmd package resolve-activity --brief "$pkg" | tail -n 1 | tr -d '\r')"
[[ "$activity" == */* ]] || { echo "cannot resolve the launcher activity of $pkg" >&2; exit 1; }

airplane_off() { "$adb" shell cmd connectivity airplane-mode disable >/dev/null 2>&1 || true; }
trap airplane_off EXIT

total_time() { "$adb" shell am start -W -n "$activity" 2>/dev/null | tr -d '\r' | awk -F': ' '/TotalTime/ {print $2}'; }

# One recorded launch: prints "<TotalTime> <first_change_ms> <settled_ms> <changes>"
recorded_launch() {
  local name="$1"
  "$adb" shell rm -f /sdcard/perf_rec.mp4
  "$adb" shell screenrecord --size 720x1280 --time-limit 7 /sdcard/perf_rec.mp4 &
  local rec=$!
  sleep 0.8
  local t; t="$(total_time)"
  wait "$rec" 2>/dev/null || true
  "$adb" pull /sdcard/perf_rec.mp4 "$out/$name.mp4" >/dev/null 2>&1
  local s; s="$(python3 "$here/settle.py" "$out/$name.mp4")"
  local first settled changes
  first="$(sed -n 's/.*first_change_ms=\([0-9]*\).*/\1/p' <<<"$s")"
  settled="$(sed -n 's/.*settled_ms=\([0-9]*\).*/\1/p' <<<"$s")"
  changes="$(sed -n 's/^changes=//p' <<<"$s" | cut -c1-80)"
  # The recording starts 0.8 s before the launch; report times from the launch.
  echo "$t $(( first > 800 ? first - 800 : 0 )) $(( settled > 800 ? settled - 800 : 0 )) $changes"
}

echo "| scenario | run | TotalTime ms | first change ms | visually settled ms | changes (ms:size, from recording start) |"
echo "|---|---|---|---|---|---|"
for sc in "${scenarios[@]}"; do
  for i in $(seq 1 "$runs"); do
    case "$sc" in
      cold)
        "$adb" shell am force-stop "$pkg"; sleep 2
        read -r t f s c <<<"$(recorded_launch "cold-$i")"
        echo "| cold | $i | $t | $f | $s | $c |" ;;
      warm)
        "$adb" shell am start -W -n "$activity" >/dev/null; sleep 4
        "$adb" shell input keyevent KEYCODE_HOME; sleep 3
        echo "| warm | $i | $(total_time) | | | |" ;;
      trim)
        "$adb" shell am start -W -n "$activity" >/dev/null; sleep 4
        "$adb" shell input keyevent KEYCODE_HOME; sleep 2
        "$adb" shell am send-trim-memory "$pkg" RUNNING_CRITICAL >/dev/null 2>&1 || true
        sleep 1
        echo "| trim (RUNNING_CRITICAL) | $i | $(total_time) | | | |" ;;
      offline)
        "$adb" shell am force-stop "$pkg"
        "$adb" shell cmd connectivity airplane-mode enable >/dev/null; sleep 3
        read -r t f s c <<<"$(recorded_launch "offline-$i")"
        airplane_off; sleep 3
        echo "| offline cold | $i | $t | $f | $s | $c |" ;;
      *) echo "unknown scenario $sc" >&2; exit 2 ;;
    esac
    sleep 2
  done
done
echo
echo "recordings: $out"
