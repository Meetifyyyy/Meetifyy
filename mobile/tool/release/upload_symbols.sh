#!/usr/bin/env bash
# Uploads one release build's symbols to Sentry, so its crashes read as code:
#
#   tool/release/upload_symbols.sh <playtest|prod|dev> <symbols dir> <release>
#
# The symbols dir is what build_release.sh keeps (build/symbols/<flavour>-
# <commit>): the Dart debug symbols per ABI, the Dart obfuscation map, the R8
# mapping and the ProGuard UUID that build's manifest carries.
#
# Org by flavour: dev and playtest report to meetifyy-dev, prod to meetifyy
# (docs/OBSERVABILITY.md); project meetifyy-android. Credentials: SENTRY_AUTH_TOKEN
# in the environment, or ~/.sentryclirc when its [defaults] org is the one
# this flavour reports to, never another environment's (a dev token is not
# used for a production build). Without them nothing is uploaded and the
# script says so.
set -euo pipefail

flavor="${1:-}" symbols="${2:-}" release="${3:-}"
[[ -n "$flavor" && -d "$symbols" && -n "$release" ]] || { echo "usage: $0 <playtest|prod|dev> <symbols dir> <release>" >&2; exit 2; }
case "$flavor" in dev | playtest) org=meetifyy-dev ;; prod) org=meetifyy ;; *) echo "unknown flavour $flavor" >&2; exit 2 ;; esac
project=meetifyy-android

# The production token lives where the Capacitor release build reads it:
# local/sentry-release.env (git-ignored, `export SENTRY_AUTH_TOKEN=…`). It is
# used only for prod, and only when that file names the production org, so a
# dev token can never upload there and a prod token never reaches a dev build.
release_env="$(cd "$(dirname "$0")/../../.." && pwd)/local/sentry-release.env"
if [[ -z "${SENTRY_AUTH_TOKEN:-}" && "$flavor" == prod && -f "$release_env" ]]; then
  env_org="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\{0,1\}SENTRY_ORG=//p' "$release_env" | head -1 | tr -d "\"' ")"
  if [[ "$env_org" == "$org" ]]; then
    SENTRY_AUTH_TOKEN="$(sed -n 's/^[[:space:]]*\(export[[:space:]]\+\)\{0,1\}SENTRY_AUTH_TOKEN=//p' "$release_env" | head -1 | tr -d "\"' ")"
    export SENTRY_AUTH_TOKEN
  fi
fi

if [[ -z "${SENTRY_AUTH_TOKEN:-}" ]]; then
  # No ~/.sentryclirc (another machine) is "no credentials", not a failure.
  rc_org="$(sed -n 's/^[[:space:]]*org[[:space:]]*=[[:space:]]*//p' "$HOME/.sentryclirc" 2>/dev/null | head -1 || true)"
  if [[ "$rc_org" != "$org" ]]; then
    echo "Sentry: not uploaded ($flavor reports to $org; set SENTRY_AUTH_TOKEN for it). Keep $symbols." >&2
    exit 0
  fi
fi

here="$(cd "$(dirname "$0")" && pwd)"
cli="$(command -v sentry-cli || true)"
[[ -z "$cli" && -x "$here/../../../frontend/node_modules/.bin/sentry-cli" ]] && cli="$here/../../../frontend/node_modules/.bin/sentry-cli"
[[ -n "$cli" ]] || { echo "Sentry: sentry-cli not found (npm install in frontend/). Keep $symbols." >&2; exit 1; }
sc=("$cli" --log-level=warn)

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

echo "Sentry: symbols for $release uploaded to $org/$project"
