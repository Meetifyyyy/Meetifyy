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

set -uo pipefail

mb=1800
if [[ "${1:-}" =~ ^[0-9]+$ ]]; then mb="$1"; shift; fi
[[ "${1:-}" == "--" ]] && shift
if [[ $# -eq 0 ]]; then
  sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
fi

systemd-run --user --scope --quiet -p MemoryMax="${mb}M" -p MemorySwapMax=0 -- "$@"
status=$?
if [[ $status -eq 137 ]]; then
  echo "capped.sh: killed at the ${mb} MB memory cap (a runaway, or raise the cap for a big build)" >&2
fi
exit $status
