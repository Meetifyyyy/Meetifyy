#!/usr/bin/env bash
# Runs a command inside a memory cap, so a runaway is killed on its own
# instead of taking the terminal (and every agent in it) down with it.
#
#   tool/capped.sh [MB] -- <command> [args...]
#   tool/capped.sh -- ~/.local/flutter/bin/flutter test test/features/feed
#   tool/capped.sh 2500 -- ~/.local/flutter/bin/dart analyze --fatal-infos app/lib
#
# Default cap: 1800 MB, swap off inside the cap (a process swapping its way
# past it would still starve the machine). On 2026-11-25 one flutter_tester
# grew to 4.6 GB; the kernel's OOM killer then killed the whole terminal
# scope, twice. Use this for every `flutter test`, the analyzer and builds
# on this 7 GB machine; agents too.
#
# Jobs Claude runs must leave 500 MB of memory free (owner's rule, 2026-12-03):
# their cap is lowered to what is left above that, and with too little left they
# do not start.

set -uo pipefail

mb=1800
if [[ "${1:-}" =~ ^[0-9]+$ ]]; then mb="$1"; shift; fi
[[ "${1:-}" == "--" ]] && shift
if [[ $# -eq 0 ]]; then
  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
fi

if [[ -n "${CLAUDECODE:-}" ]]; then
  room=$(awk '/^MemAvailable/ {print int($2 / 1024) - 500}' /proc/meminfo)
  if (( room < 400 )); then
    echo "capped.sh: not started, this would leave under 500 MB of memory free. Close something first." >&2
    exit 75
  fi
  (( mb > room )) && { echo "capped.sh: cap lowered from ${mb} to ${room} MB, to keep 500 MB of memory free" >&2; mb=$room; }
fi

unit="capped-$$-$(date +%s)"
systemd-run --user --scope --quiet --unit="$unit" -p MemoryMax="${mb}M" -p MemorySwapMax=0 -- "$@"
status=$?
# Tools like npx and flutter can exit 0 after a child was killed at the cap, which
# read as a pass. The scope itself remembers the kill.
for _ in 1 2 3 4 5; do
  [[ "$(systemctl --user show "$unit.scope" -p ActiveState --value 2>/dev/null)" == active ]] || break
  sleep 0.2
done
if [[ "$(systemctl --user show "$unit.scope" -p Result --value 2>/dev/null)" == oom-kill ]]; then
  status=137
  systemctl --user reset-failed "$unit.scope" 2>/dev/null
fi
if [[ $status -eq 137 ]]; then
  echo "capped.sh: killed at the ${mb} MB memory cap (a runaway, or raise the cap for a big build)" >&2
fi
exit $status
