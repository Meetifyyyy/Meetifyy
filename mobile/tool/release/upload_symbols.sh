#!/usr/bin/env bash
# Uploads one release build's symbols to Sentry, so its crashes read as code:
#
#   tool/release/upload_symbols.sh <playtest|prod|dev> <symbols dir> <release>
#   tool/release/upload_symbols.sh --check <playtest|prod|dev>   (preflight, uploads nothing)
#
# This one script is also the redo command: if an upload failed, or a patch was
# published before credentials existed, run it again with the same arguments
# (the failure message prints the exact line). Uploading twice is harmless.
#
# The symbols dir is what build_release.sh keeps (build/symbols/<flavour>-
# <commit>): the Dart debug symbols per ABI, the Dart obfuscation map, the R8
# mapping and the ProGuard UUID that build's manifest carries.
#
# Org by flavour: dev and playtest report to meetifyy-dev, prod to meetifyy
# (docs/OBSERVABILITY.md); project meetifyy-android. Credentials: SENTRY_AUTH_TOKEN
# in the environment, or ~/.sentryclirc when its [defaults] org is the one
# this flavour reports to, never another environment's (a dev token is not
# used for a production build).
#
# Without credentials: dev and playtest warn and exit 0. PROD FAILS (exit 1):
# a production build or patch whose crashes cannot be read is not finished.
# build_release.sh and patch_release.sh run --check for prod BEFORE building and
# publishing, so the failure comes while it is still cheap.
#
# sentry-cli is found, in order: $SENTRY_CLI, PATH, this checkout's
# frontend/node_modules/.bin (pinned by frontend/package-lock.json through
# @sentry/vite-plugin), then the main checkout's, for worktrees and staging
# copies that have no node_modules of their own.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo_root="$(cd "$here/../../.." && pwd)"

check_only=0
if [[ "${1:-}" == "--check" ]]; then check_only=1; shift; fi
flavor="${1:-}"
if [[ "$check_only" == 1 ]]; then
  symbols="" release=""
else
  symbols="${2:-}" release="${3:-}"
  [[ -n "$flavor" && -d "$symbols" && -n "$release" ]] || { echo "usage: $0 <playtest|prod|dev> <symbols dir> <release>  |  $0 --check <flavour>" >&2; exit 2; }
fi
case "$flavor" in dev | playtest) org=meetifyy-dev ;; prod) org=meetifyy ;; *) echo "unknown flavour '$flavor'" >&2; exit 2 ;; esac
project=meetifyy-android

# Prod is strict (exit 1); dev and playtest only warn (exit 0).
skip() {
  echo "Sentry: $1" >&2
  [[ "$flavor" == prod ]] && exit 1
  exit 0
}
redo_line="$here/upload_symbols.sh $flavor ${symbols:-<symbols dir>} ${release:-<release>}"

# The production token lives where the Capacitor release build reads it:
# local/sentry-release.env (git-ignored, `export SENTRY_AUTH_TOKEN=…`). It is
# used only for prod, and only when that file names the production org, so a
# dev token can never upload there and a prod token never reaches a dev build.
# local/ is found in this checkout, then in the main checkout.
main_root="$(cd "$(git -C "$repo_root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/.." 2>/dev/null && pwd || true)"
if [[ -z "${SENTRY_AUTH_TOKEN:-}" && "$flavor" == prod ]]; then
  for root in "$repo_root" "$main_root"; do
    release_env="$root/local/sentry-release.env"
    [[ -n "$root" && -f "$release_env" ]] || continue
    env_org="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\{0,1\}SENTRY_ORG=//p' "$release_env" | head -1 | tr -d "\"' ")"
    if [[ "$env_org" == "$org" ]]; then
      SENTRY_AUTH_TOKEN="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\{0,1\}SENTRY_AUTH_TOKEN=//p' "$release_env" | head -1 | tr -d "\"' ")"
      export SENTRY_AUTH_TOKEN
      break
    fi
  done
fi

if [[ -z "${SENTRY_AUTH_TOKEN:-}" ]]; then
  # A ~/.sentryclirc for the right org is a credential too.
  rc_org="$(sed -n 's/^[[:space:]]*org[[:space:]]*=[[:space:]]*//p' "$HOME/.sentryclirc" 2>/dev/null | head -1 || true)"
  if [[ "$rc_org" != "$org" ]]; then
    skip "needs SENTRY_AUTH_TOKEN for org $org ($flavor reports there). Set it in the environment; for prod the owner puts 'export SENTRY_ORG=meetifyy' and 'export SENTRY_AUTH_TOKEN=...' in local/sentry-release.env (git-ignored, never committed).${symbols:+ Symbols are kept in $symbols; redo with: $redo_line}"
  fi
fi

cli=""
for c in "${SENTRY_CLI:-}" "$(command -v sentry-cli || true)" "$repo_root/frontend/node_modules/.bin/sentry-cli" "${main_root:+$main_root/frontend/node_modules/.bin/sentry-cli}"; do
  [[ -n "$c" && -x "$c" ]] && "$c" --version >/dev/null 2>&1 && { cli="$c"; break; }
done
[[ -n "$cli" ]] || skip "sentry-cli not found. Install the pinned one with: cd $repo_root/frontend && $repo_root/mobile/tool/capped.sh 1500 -- npm ci   (npm 11; or set SENTRY_CLI=/path/to/sentry-cli).${symbols:+ Symbols are kept in $symbols; redo with: $redo_line}"
sc=("$cli" --log-level=warn)

if [[ "$check_only" == 1 ]]; then
  # A token that Sentry rejects is found now, not after the patch is public.
  if [[ "$flavor" == prod ]] && ! "${sc[@]}" info >/dev/null 2>&1; then
    echo "Sentry: the credentials for $org were rejected (sentry-cli info failed). Fix SENTRY_AUTH_TOKEN, then retry." >&2
    exit 1
  fi
  echo "Sentry: ready to upload $flavor symbols to $org ($("$cli" --version))"
  exit 0
fi

upload() {
  # Dart debug symbols (one ELF per ABI), matched to crashes by debug id.
  "${sc[@]}" debug-files upload --org "$org" --project "$project" --wait "$symbols"/*.symbols

  # The Dart obfuscation map, for each ABI's debug id: exception type names.
  if [[ -f "$symbols/obfuscation.map.json" ]]; then
    for f in "$symbols"/*.symbols; do
      "${sc[@]}" dart-symbol-map upload --org "$org" --project "$project" "$symbols/obfuscation.map.json" "$f"
    done
  fi

  # The R8 mapping, under the UUID the build's manifest declares.
  if [[ -f "$symbols/mapping.txt" && -s "$symbols/proguard-uuid" ]]; then
    "${sc[@]}" upload-proguard --org "$org" --project "$project" --uuid "$(cat "$symbols/proguard-uuid")" "$symbols/mapping.txt"
  else
    echo "warning: R8 mapping not uploaded (no mapping or no proguard-uuid in $symbols)" >&2
  fi
}

if ! upload; then
  skip "upload to $org/$project FAILED. Symbols are kept in $symbols; redo with: $redo_line"
fi
echo "Sentry: symbols for $release uploaded to $org/$project"
