#!/usr/bin/env bash
# Live development on connected Android device(s): run the DEV APP with hot
# reload, so a code change shows on every device in about a second, with no
# build or install. See mobile/docs/live-reload.md.
#
#   tool/live.sh start [dev|mock]   build a debug app once, install & attach all devices
#   tool/live.sh attach [dev|mock]  re-launch & attach already-installed debug app (no build)
#   tool/live.sh reload             hot reload: apply code changes, keep state
#   tool/live.sh restart            hot restart: rerun main() (state is reset)
#   tool/live.sh status             show running live sessions
#   tool/live.sh logs [serial]      follow one or all devices' output
#   tool/live.sh stop               end all live sessions (apps stay installed)
#
# Works without a terminal (agents): sessions run in the background and
# reload/restart are signals to the flutter tool (SIGUSR1/SIGUSR2).
#
# Environment: DEVICE (optional adb serial or comma/space-separated list;
# default: all connected devices), VM_PORT (base host/device port, default
# 8181), LIVE_BUILD_MEM_MB (memory cap for APK build, default 4500),
# FLUTTER (default ~/.local/flutter/bin/flutter), ADB (default
# ~/.local/android/sdk/platform-tools/adb).

set -euo pipefail

MOBILE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$MOBILE/app"
FLUTTER="${FLUTTER:-$HOME/.local/flutter/bin/flutter}"
ADB="${ADB:-$HOME/.local/android/sdk/platform-tools/adb}"
STATE="${XDG_RUNTIME_DIR:-/tmp}/meetifyy-live"
SESSIONS="$STATE/sessions"
BUILD_LOG="$STATE/build.log"
VM_PORT="${VM_PORT:-8181}"
# The live app is its own install (app.meetifyy.live, "LIVE APP"), so it never
# replaces the signed-in dev app that carries Shorebird patches. Push
# notifications do not work in it (Firebase knows only app.meetifyy.dev).
APP_ID="${LIVE_APP_ID:-app.meetifyy.live}"
APP_LABEL="${LIVE_APP_LABEL:-LIVE APP}"
mkdir -p "$STATE"

die() { echo "live: $*" >&2; exit 1; }

safe_key() { printf '%s' "${1//[^A-Za-z0-9._-]/_}"; }
pid_file() { printf '%s/%s.pid' "$STATE" "$(safe_key "$1")"; }
log_file() { printf '%s/%s.log' "$STATE" "$(safe_key "$1")"; }

pid_alive() {
  local pf="$1"
  [[ -f "$pf" ]] && kill -0 "$(cat "$pf")" 2>/dev/null
}

device_model() {
  local serial="$1" model
  model="$("$ADB" -s "$serial" shell getprop ro.product.model 2>/dev/null | tr -d '\r' | xargs || true)"
  echo "${model:-$serial}"
}

any_running() {
  if pid_alive "$STATE/flutter.pid"; then return 0; fi
  [[ -f "$SESSIONS" ]] || return 1
  local serial port model
  while IFS=$'\t' read -r serial port model; do
    [[ -n "$serial" ]] || continue
    if pid_alive "$(pid_file "$serial")"; then return 0; fi
  done <"$SESSIONS"
  return 1
}

target_devices() {
  local online
  online="$("$ADB" devices | awk 'NR > 1 && $2 == "device" { print $1 }')"
  [[ -n "$online" ]] || die "no device connected (adb devices is empty); plug it in and allow USB debugging"
  if [[ -z "${DEVICE:-}" ]]; then
    printf '%s\n' "$online"
    return
  fi
  local raw item
  raw="$(tr ', ' '\n\n' <<<"$DEVICE" | awk 'NF')"
  [[ -n "$raw" ]] || die "DEVICE is empty"
  while IFS= read -r item; do
    grep -Fxq "$item" <<<"$online" || die "device '$item' is not connected (online: $(tr '\n' ' ' <<<"$online"))"
    echo "$item"
  done <<<"$raw"
}

matches_filter() {
  local serial="$1"
  [[ -z "${DEVICE:-}" ]] && return 0
  tr ', ' '\n\n' <<<"$DEVICE" | grep -Fxq "$serial"
}

# Starts the installed debug app with its VM service on $port (no auth
# code, so the URL is known in advance) and forwards tcp:$port -> tcp:$port.
# Using the same port on device and host matters because `flutter attach
# --debug-url http://127.0.0.1:$port/` treats $port as the device-side port.
launch_attached() {
  local serial="$1" port="$2"
  "$ADB" -s "$serial" shell am force-stop "$APP_ID"
  "$ADB" -s "$serial" shell am start -n "$APP_ID/app.meetifyy.MainActivity" \
    -a android.intent.action.MAIN -c android.intent.category.LAUNCHER \
    --ez enable-dart-profiling true --ez disable-service-auth-codes true \
    --ei vm-service-port "$port" >/dev/null
  "$ADB" -s "$serial" forward "tcp:$port" "tcp:$port" >/dev/null
  for _ in $(seq 1 30); do
    curl -s -m 2 -o /dev/null "http://127.0.0.1:$port/getVM" && return 0
    sleep 1
  done
  die "the app's VM service did not come up on $serial (port $port)"
}

start() {
  local env="${1:-dev}" do_build="${2:-1}"
  [[ "$env" == dev || "$env" == mock ]] || die "environment is dev or mock, not '$env'"
  any_running && die "a live session is already running (tool/live.sh stop first)"
  local config="$APP/config/$env.json"
  [[ -f "$config" ]] || die "missing $config (copy config/$env.example.json and fill it in; it is git-ignored)"

  local -a serials=()
  mapfile -t serials < <(target_devices)
  [[ ${#serials[@]} -gt 0 ]] || die "no target devices"

  local defines=(--dart-define-from-file="$config")
  if [[ "$env" == mock ]]; then
    defines+=(--dart-define=MEETIFYY_MOCK_API=true)
    if ! (exec 3<>/dev/tcp/127.0.0.1/4000) 2>/dev/null; then
      echo "live: the mock API is not running; start it in another terminal:"
      echo "      node $MOBILE/tool/parity/web_reference/mock_server.mjs"
    fi
  fi

  rm -f "$STATE"/*.pid "$STATE"/*.log "$SESSIONS"

  local apk="$APP/build/app/outputs/flutter-apk/app-dev-debug.apk"
  if [[ "$do_build" -eq 1 ]]; then
    # If every target device is arm64-v8a, build arm64 only (faster build, ~3x smaller APK).
    local all_arm64=1 abi
    for s in "${serials[@]}"; do
      abi="$("$ADB" -s "$s" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r' || true)"
      [[ "$abi" == "arm64-v8a" ]] || all_arm64=0
    done
    local build_args=()
    [[ $all_arm64 -eq 1 ]] && build_args+=(--target-platform android-arm64)

    # Built once and installed on each device, then attached over fixed VM-service
    # ports: `flutter run` finds the app by reading its "VM service is listening"
    # line from logcat, and the I2208 (Vivo) rate-limits app logs and drops that
    # line, so `run` waited forever after installing (2026-11-27).
    echo "live: building the debug app ($env)..."
    # Firebase's dev config lists only app.meetifyy.dev, and the build refuses
    # any other id. For this build only, the git-ignored file gets a copy of
    # that client under the live id; the original is put back afterwards, even
    # on failure, so dev/playtest/prod builds and patches never see it.
    local gs="$APP/android/app/src/dev/google-services.json" gs_saved=""
    if [[ -f "$gs" && "$APP_ID" != app.meetifyy.dev ]]; then
      gs_saved="$STATE/google-services.dev.json"
      cp "$gs" "$gs_saved"
      python3 - "$gs" "$APP_ID" <<'PY'
import copy, json, sys
path, app_id = sys.argv[1], sys.argv[2]
data = json.load(open(path))
clients = data["client"]
if not any(c["client_info"]["android_client_info"]["package_name"] == app_id for c in clients):
    extra = copy.deepcopy(clients[0])
    extra["client_info"]["android_client_info"]["package_name"] = app_id
    extra.pop("oauth_client", None)
    clients.append(extra)
json.dump(data, open(path, "w"), indent=2)
PY
    fi
    local build_ok=1
    (cd "$APP" && "$MOBILE/tool/capped.sh" "${LIVE_BUILD_MEM_MB:-4500}" -- \
      env "ORG_GRADLE_PROJECT_meetifyy.devApplicationId=$APP_ID" "ORG_GRADLE_PROJECT_meetifyy.devAppLabel=$APP_LABEL" "$FLUTTER" build apk --debug --flavor dev "${build_args[@]}" "${defines[@]}") >"$BUILD_LOG" 2>&1 \
      || build_ok=0
    [[ -z "$gs_saved" ]] || mv "$gs_saved" "$gs"
    [[ $build_ok -eq 1 ]] || { tail -30 "$BUILD_LOG"; die "the build failed (see above; full log: $BUILD_LOG)"; }
    # Release the Gradle daemon's memory before running flutter attach session(s).
    (cd "$APP/android" && ./gradlew --stop >/dev/null 2>&1 || true)
  fi

  local -a ports=() models=()
  local idx=0 s port model pf lf
  for s in "${serials[@]}"; do
    port=$((VM_PORT + idx))
    model="$(device_model "$s")"
    ports+=("$port")
    models+=("$model")
    if [[ "$env" == mock ]]; then
      "$ADB" -s "$s" reverse tcp:4000 tcp:4000 >/dev/null
    fi
    if [[ "$do_build" -eq 1 ]]; then
      echo "live: installing on $model ($s)..."
      "$ADB" -s "$s" install -r "$apk" >>"$BUILD_LOG" 2>&1 \
        || { tail -10 "$BUILD_LOG"; die "install failed on $model ($s)"; }
    fi
    echo "live: launching $model ($s) on VM port $port..."
    launch_attached "$s" "$port"
    printf '%s\t%s\t%s\n' "$s" "$port" "$model" >>"$SESSIONS"
    pf="$(pid_file "$s")"
    lf="$(log_file "$s")"
    : >"$lf"
    # Its own session (setsid): the live session outlives the shell, terminal or
    # agent that started it, which would otherwise take it down on exit.
    # `tail -f /dev/null` keeps the tool's stdin open for as long as it runs:
    # flutter attach treats a closed stdin as the end of the session.
    setsid nohup bash -c 'cd "$1" && tail -f /dev/null | exec "$2" attach -d "$3" --debug-url "http://127.0.0.1:$5/" --pid-file "$4" "${@:6}"' \
      live "$APP" "$FLUTTER" "$s" "$pf" "$port" "${defines[@]}" >>"$lf" 2>&1 </dev/null &
    idx=$((idx + 1))
  done

  echo "live: attaching to ${#serials[@]} device(s)..."
  local -a ready=()
  for ((i = 0; i < ${#serials[@]}; i++)); do ready+=(0); done

  for _ in $(seq 1 600); do
    local done_count=0
    for ((i = 0; i < ${#serials[@]}; i++)); do
      if [[ "${ready[$i]}" -eq 1 ]]; then
        done_count=$((done_count + 1))
        continue
      fi
      s="${serials[$i]}"
      model="${models[$i]}"
      pf="$(pid_file "$s")"
      lf="$(log_file "$s")"
      if grep -qE "Flutter run key commands|To hot reload" "$lf" 2>/dev/null; then
        ready[$i]=1
        done_count=$((done_count + 1))
        echo "live: attached $model ($s) on port ${ports[$i]}  (log: $lf)"
      elif grep -qE "^Error|Exception:" "$lf" 2>/dev/null && ! pid_alive "$pf"; then
        tail -30 "$lf"
        stop >/dev/null 2>&1 || true
        die "session did not start on $model ($s) (see above)"
      fi
    done
    if [[ "$done_count" -eq "${#serials[@]}" ]]; then
      echo "live: ready on ${#serials[@]} device(s). Edit code, then: tool/live.sh reload"
      return 0
    fi
    sleep 1
  done
  die "not ready after 10 minutes; see logs in $STATE"
}

signal() {
  local sig="$1" what="$2" done_pattern="$3"
  [[ -f "$SESSIONS" ]] || die "no live session (tool/live.sh start)"

  local -a serials=() models=() pfs=() lfs=() before_counts=() before_lines=() done_flags=()
  local serial port model pf lf
  while IFS=$'\t' read -r serial port model; do
    [[ -n "$serial" ]] || continue
    matches_filter "$serial" || continue
    pf="$(pid_file "$serial")"
    lf="$(log_file "$serial")"
    if ! pid_alive "$pf"; then
      echo "live: [$model / $serial] session is not running (skipped)" >&2
      continue
    fi
    serials+=("$serial")
    models+=("$model")
    pfs+=("$pf")
    lfs+=("$lf")
    before_counts+=("$(grep -c "$done_pattern" "$lf" 2>/dev/null || true)")
    before_lines+=("$(wc -l <"$lf" 2>/dev/null || echo 0)")
    done_flags+=(0)
  done <"$SESSIONS"

  [[ ${#serials[@]} -gt 0 ]] || die "no running live session (tool/live.sh start)"

  for ((i = 0; i < ${#serials[@]}; i++)); do
    kill -s "$sig" "$(cat "${pfs[$i]}")"
  done

  local failed=0
  for _ in $(seq 1 60); do
    local finished=0
    for ((i = 0; i < ${#serials[@]}; i++)); do
      if [[ "${done_flags[$i]}" -ne 0 ]]; then
        finished=$((finished + 1))
        continue
      fi
      lf="${lfs[$i]}"
      local now
      now="$(grep -c "$done_pattern" "$lf" 2>/dev/null || true)"
      if [[ "$now" -gt "${before_counts[$i]}" ]]; then
        local msg
        msg="$(grep "$done_pattern" "$lf" | tail -1)"
        echo "live: [${models[$i]} / ${serials[$i]}] $msg"
        done_flags[$i]=1
        finished=$((finished + 1))
      else
        local delta
        delta="$(tail -n +"$((before_lines[i] + 1))" "$lf" 2>/dev/null || true)"
        if grep -qE "Hot reload (was )?rejected|Reload failed|Try again after fixing|Unable to perform|^Error:" <<<"$delta" || ! pid_alive "${pfs[$i]}"; then
          echo "live: [${models[$i]} / ${serials[$i]}] $what failed:" >&2
          echo "$delta" | tail -20 >&2
          done_flags[$i]=2
          failed=1
          finished=$((finished + 1))
        fi
      fi
    done
    if [[ "$finished" -eq "${#serials[@]}" ]]; then
      return "$failed"
    fi
    sleep 0.5
  done

  for ((i = 0; i < ${#serials[@]}; i++)); do
    if [[ "${done_flags[$i]}" -eq 0 ]]; then
      echo "live: [${models[$i]} / ${serials[$i]}] $what sent; no confirmation yet, see ${lfs[$i]}" >&2
      failed=1
    fi
  done
  return "$failed"
}

status() {
  if [[ ! -f "$SESSIONS" ]]; then
    echo "live: not running"
    exit 1
  fi
  local running_count=0 total=0 serial port model pf lf
  while IFS=$'\t' read -r serial port model; do
    [[ -n "$serial" ]] || continue
    total=$((total + 1))
    pf="$(pid_file "$serial")"
    lf="$(log_file "$serial")"
    if pid_alive "$pf"; then
      running_count=$((running_count + 1))
      echo "live: running  $model ($serial)  pid=$(cat "$pf")  port=$port  log=$lf"
    else
      echo "live: stopped  $model ($serial)  port=$port  log=$lf"
    fi
  done <"$SESSIONS"
  [[ $total -gt 0 && $running_count -eq $total ]]
}

logs() {
  local filter="${1:-${DEVICE:-}}"
  local -a files=()
  if [[ -f "$SESSIONS" ]]; then
    local serial port model
    while IFS=$'\t' read -r serial port model; do
      [[ -n "$serial" ]] || continue
      if [[ -z "$filter" ]] || tr ', ' '\n\n' <<<"$filter" | grep -Fxq "$serial"; then
        files+=("$(log_file "$serial")")
      fi
    done <"$SESSIONS"
  fi
  [[ ${#files[@]} -gt 0 ]] || die "no live log files found (tool/live.sh start)"
  exec tail -f "${files[@]}"
}

stop() {
  local stopped=0
  if pid_alive "$STATE/flutter.pid"; then
    local pgid; pgid="$(ps -o pgid= -p "$(cat "$STATE/flutter.pid")" 2>/dev/null | tr -d ' ' || true)"
    [[ -n "$pgid" ]] && kill -- "-$pgid" 2>/dev/null || true
    stopped=$((stopped + 1))
  fi
  if [[ -f "$SESSIONS" ]]; then
    local serial port model pf pgid
    while IFS=$'\t' read -r serial port model; do
      [[ -n "$serial" ]] || continue
      pf="$(pid_file "$serial")"
      if pid_alive "$pf"; then
        pgid="$(ps -o pgid= -p "$(cat "$pf")" 2>/dev/null | tr -d ' ' || true)"
        [[ -n "$pgid" ]] && kill -- "-$pgid" 2>/dev/null || true
        stopped=$((stopped + 1))
      fi
      "$ADB" -s "$serial" forward --remove "tcp:$port" >/dev/null 2>&1 || true
    done <"$SESSIONS"
  fi
  rm -f "$STATE"/*.pid "$SESSIONS"
  echo "live: stopped $stopped session(s) (the debug app stays installed)"
}

case "${1:-}" in
  start) start "${2:-dev}" 1 ;;
  attach) start "${2:-dev}" 0 ;;
  reload) signal USR1 "hot reload" "Reloaded" ;;
  restart) signal USR2 "hot restart" "Restarted application" ;;
  status) status ;;
  logs) logs "${2:-}" ;;
  stop) stop ;;
  *) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
