#!/usr/bin/env bash
# Which Shorebird patch is the connected phone really running, and which
# channel does it ask for? Never say a patch "is on the phone" without this.
#
#   tool/release/phone_patch.sh [package]     (default app.meetifyy.dev)
#
# Cold-starts the app once and reads the updater's own log lines. A phone
# installed with `shorebird preview --track staging` asks for staging even
# though the app's Dart updater asks for stable; publish to the channel shown.
set -euo pipefail
pkg="${1:-app.meetifyy.dev}"
adb="${ADB:-$HOME/.local/android/sdk/platform-tools/adb}"
"$adb" get-state >/dev/null || { echo "no phone connected" >&2; exit 1; }
"$adb" logcat -c
"$adb" shell am force-stop "$pkg"
"$adb" shell monkey -p "$pkg" -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1
timeout 30 "$adb" logcat -m 1 -e 'Update thread finished' >/dev/null || true
log="$("$adb" logcat -d)"
running="$(grep -oE 'shorebird_updater/patches/[0-9]+/' <<<"$log" | tail -1 | grep -oE '[0-9]+' || true)"
channel="$(grep -oE 'channel: [a-z]+' <<<"$log" | tail -1 | cut -d' ' -f2 || true)"
offered="$(grep -oE 'Patch \{ number: [0-9]+' <<<"$log" | tail -1 | grep -oE '[0-9]+$' || true)"
status="$(grep -oE 'Update thread finished with status: .*' <<<"$log" | tail -1 | cut -d: -f2- || true)"
echo "running patch: ${running:-none (release code)}"
echo "channel asked: ${channel:-unknown}"
echo "newest offered on that channel: ${offered:-none}"
echo "updater:${status:- no result (offline?)}"
grep -q 'Unable to resolve host "api.shorebird.dev"' <<<"$log" && echo "WARNING: the phone could not reach Shorebird (no network)"
[[ -n "$offered" && "$offered" != "${running:-}" ]] && echo "patch $offered was downloaded; it runs from the NEXT cold start"
exit 0
