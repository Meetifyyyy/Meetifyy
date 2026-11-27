#!/usr/bin/env bash
# Live development on the phone: run the Flutter DEV app with hot reload, so a
# code change shows on the phone in about a second, with no build or install.
# See mobile/docs/live-reload.md.
#
#   tool/live.sh start [dev|mock]   build a debug app once, install it, keep it live
#   tool/live.sh reload             hot reload: apply code changes, keep the app's state
#   tool/live.sh restart            hot restart: rerun main() (state is reset)
#   tool/live.sh status             is a live session running?
#   tool/live.sh logs               follow the session's output
#   tool/live.sh stop               end the session (the app stays installed)
#
# Works without a terminal (agents): the session runs in the background and
# reload/restart are signals to the flutter tool (SIGUSR1/SIGUSR2).
#
# Environment: DEVICE (adb serial; default: the one connected device),
# FLUTTER (default ~/.local/flutter/bin/flutter), ADB (default
# ~/.local/android/sdk/platform-tools/adb).

set -euo pipefail

MOBILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$MOBILE/app"
FLUTTER="${FLUTTER:-$HOME/.local/flutter/bin/flutter}"
ADB="${ADB:-$HOME/.local/android/sdk/platform-tools/adb}"
STATE="${XDG_RUNTIME_DIR:-/tmp}/meetifyy-live"
PIDFILE="$STATE/flutter.pid"
LOG="$STATE/flutter.log"
mkdir -p "$STATE"

die() { echo "live: $*" >&2; exit 1; }

running() { [[ -f "$PIDFILE" ]] && kill -0 "$(cat "$PIDFILE")" 2>/dev/null; }

device() {
  if [[ -n "${DEVICE:-}" ]]; then echo "$DEVICE"; return; fi
  local found
  found="$("$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1 }')"
  [[ -n "$found" ]] || die "no phone connected (adb devices is empty); plug it in and allow USB debugging"
  [[ "$(wc -l <<<"$found")" -eq 1 ]] || die "more than one device; set DEVICE to one of: $(tr '\n' ' ' <<<"$found")"
  echo "$found"
}

VM_PORT="${VM_PORT:-8181}"
APP_ID="app.meetifyy.flutter.dev"

# Starts the installed debug app with its VM service on $VM_PORT (no auth
# code, so the URL is known in advance) and forwards that port here.
launch_attached() {
  local serial="$1"
  "$ADB" -s "$serial" shell am force-stop "$APP_ID"
  "$ADB" -s "$serial" shell am start -n "$APP_ID/app.meetifyy.MainActivity" \
    -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
    --ez enable-dart-profiling true --ez disable-service-auth-codes true \
    --ei vm-service-port "$VM_PORT" >/dev/null
  "$ADB" -s "$serial" forward "tcp:$VM_PORT" "tcp:$VM_PORT" >/dev/null
  for _ in $(seq 1 30); do
    curl -s -m 2 -o /dev/null "http://127.0.0.1:$VM_PORT/getVM" && return 0
    sleep 1
  done
  die "the app's VM service did not come up on port $VM_PORT"
}

start() {
  local env="${1:-dev}"
  [[ "$env" == dev || "$env" == mock ]] || die "environment is dev or mock, not '$env'"
  running && die "a live session is already running (tool/live.sh stop first)"
  local config="$APP/config/$env.json"
  [[ -f "$config" ]] || die "missing $config (copy config/$env.example.json and fill it in; it is git-ignored)"
  local serial; serial="$(device)"

  local defines=(--dart-define-from-file="$config")
  if [[ "$env" == mock ]]; then
    # The phone reaches the mock API on this machine's port 4000.
    "$ADB" -s "$serial" reverse tcp:4000 tcp:4000 >/dev/null
    defines+=(--dart-define=MEETIFYY_MOCK_API=true)
    if ! (exec 3<>/dev/tcp/127.0.0.1/4000) 2>/dev/null; then
      echo "live: the mock API is not running; start it in another terminal:"
      echo "      node $MOBILE/tool/parity/web_reference/mock_server.mjs"
    fi
  fi

  rm -f "$PIDFILE" "$LOG"
  # Built and installed here, then attached over a fixed VM-service port:
  # `flutter run` finds the app by reading its "VM service is listening" line
  # from logcat, and the I2208 (Vivo) rate-limits app logs and drops that
  # line, so `run` waited forever after installing (2026-11-27).
  echo "live: building the debug app..."
  (cd "$APP" && "$FLUTTER" build apk --debug --flavor dev "${defines[@]}") >"$LOG" 2>&1 \
    || { tail -30 "$LOG"; die "the build failed (see above)"; }
  "$ADB" -s "$serial" install -r "$APP/build/app/outputs/flutter-apk/app-dev-debug.apk" >>"$LOG" 2>&1 \
    || { tail -10 "$LOG"; die "install failed"; }
  launch_attached "$serial"
  # Its own session (setsid): the live session outlives the shell, terminal or
  # agent that started it, which would otherwise take it down on exit.
  # `tail -f /dev/null` keeps the tool's stdin open for as long as it runs:
  # flutter attach treats a closed stdin as the end of the session.
  setsid nohup bash -c 'cd "$1" && tail -f /dev/null | exec "$2" attach -d "$3" --debug-url "http://127.0.0.1:$5/" --pid-file "$4" "${@:6}"' \
    live "$APP" "$FLUTTER" "$serial" "$PIDFILE" "$VM_PORT" "${defines[@]}" >>"$LOG" 2>&1 </dev/null &

  echo "live: attaching to the app on $serial..."
  for _ in $(seq 1 600); do
    if grep -qE "Flutter run key commands|To hot reload" "$LOG" 2>/dev/null; then
      echo "live: ready. Edit code, then: tool/live.sh reload  (log: $LOG)"
      return 0
    fi
    if grep -qE "^Error|Exception:" "$LOG" 2>/dev/null && ! running; then
      tail -30 "$LOG"; die "the session did not start (see above)"
    fi
    sleep 1
  done
  die "not ready after 10 minutes; see $LOG"
}

signal() {
  local sig="$1" what="$2" done_pattern="$3"
  running || die "no live session (tool/live.sh start)"
  local before; before="$(grep -c "$done_pattern" "$LOG" 2>/dev/null || true)"
  kill -s "$sig" "$(cat "$PIDFILE")"
  for _ in $(seq 1 60); do
    local now; now="$(grep -c "$done_pattern" "$LOG" 2>/dev/null || true)"
    if [[ "$now" -gt "$before" ]]; then grep "$done_pattern" "$LOG" | tail -1; return 0; fi
    if tail -5 "$LOG" | grep -qiE "error|failed"; then tail -20 "$LOG"; die "$what failed (see above)"; fi
    sleep 0.5
  done
  echo "live: $what sent; no confirmation yet, see tool/live.sh logs"
}

stop() {
  if running; then
    # The whole session's process group: the flutter tool and its stdin feeder.
    local pgid; pgid="$(ps -o pgid= -p "$(cat "$PIDFILE")" | tr -d ' ')"
    if [[ -n "$pgid" ]]; then kill -- "-$pgid" 2>/dev/null || true; fi
  fi
  rm -f "$PIDFILE"
  echo "live: stopped (the debug app stays installed)"
}

case "${1:-}" in
  start) start "${2:-dev}" ;;
  reload) signal USR1 "hot reload" "Reloaded" ;;
  restart) signal USR2 "hot restart" "Restarted application" ;;
  status) if running; then echo "live: running (pid $(cat "$PIDFILE"), log $LOG)"; else echo "live: not running"; exit 1; fi ;;
  logs) exec tail -f "$LOG" ;;
  stop) stop ;;
  *) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
