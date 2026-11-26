#!/usr/bin/env bash
# Builds a release of the Flutter app the way it must ship (P12):
# R8 on the Java/Kotlin side (build.gradle.kts), the Dart side obfuscated,
# its debug symbols and both name maps kept OUT of the package, and, when
# this machine can talk to Sentry, all of them uploaded so crash reports
# read as source.
#
#   tool/release/build_release.sh <playtest|prod|dev> [appbundle|apk]
#
# playtest  Play closed testing: app.meetifyy on the development API, signed
#           with the release key (local/keystore, never committed).
# prod      the store app (needs config/prod.json and its Firebase file).
# dev       a release-mode build of the dev app (debug key), for smoke tests.
#
# Output: build/app/outputs/... as Flutter writes it, plus
# build/symbols/<flavour>-<commit>/ (Dart debug symbols, the Dart
# obfuscation map, the R8 mapping). Keep that folder for every build that
# leaves this machine: without it a crash in that build cannot be read.
#
# Sentry upload (optional): SENTRY_AUTH_TOKEN, SENTRY_ORG and
# SENTRY_PROJECT (meetifyy-android) in the environment. Development builds
# go to the meetifyy-dev org, production to meetifyy (docs/OBSERVABILITY.md);
# never point one at the other's org. Without them nothing is uploaded and
# the script says so.
set -euo pipefail

flavor="${1:-}"
kind="${2:-appbundle}"
case "$flavor" in playtest | prod | dev) ;; *) echo "usage: $0 <playtest|prod|dev> [appbundle|apk]" >&2; exit 2 ;; esac
case "$kind" in appbundle | apk) ;; *) echo "kind must be appbundle or apk" >&2; exit 2 ;; esac

here="$(cd "$(dirname "$0")" && pwd)"
mobile="$(cd "$here/../.." && pwd)"
app="$mobile/app"
flutter="${FLUTTER:-$HOME/.local/flutter/bin/flutter}"
config="$app/config/$flavor.json"
[[ -f "$config" ]] || { echo "missing $config (make it with tool/config/make_config.py)" >&2; exit 1; }

commit="$(git -C "$mobile" rev-parse --short=12 HEAD)"
if ! git -C "$mobile" diff --quiet -- app packages; then
  echo "note: the working tree has changes; the release is named after $commit but includes them" >&2
fi
version_line="$(grep -E '^version:' "$app/pubspec.yaml" | awk '{print $2}')"
version_name="${version_line%%+*}"
release="meetifyy-android@${version_name}+${commit}"
symbols="$app/build/symbols/$flavor-$commit"
mkdir -p "$symbols"

extra=()
[[ "$kind" == "apk" ]] && extra+=(--target-platform android-arm64)

cd "$app"
# R8 needs most of this machine's memory: Kotlin compiles inside the Gradle
# process (no second 1 GB daemon), and stale daemons are stopped first.
(cd android && ./gradlew --stop >/dev/null 2>&1 || true)
env 'ORG_GRADLE_PROJECT_kotlin.compiler.execution.strategy=in-process' \
  "$mobile/tool/capped.sh" "${RELEASE_MEM_MB:-5200}" -- "$flutter" build "$kind" --release --flavor "$flavor" \
  --dart-define-from-file="$config" \
  --dart-define=MEETIFYY_COMMIT="$commit" \
  --obfuscate --split-debug-info="$symbols" \
  --extra-gen-snapshot-options=--save-obfuscation-map="$symbols/obfuscation.map.json" \
  "${extra[@]}"

mapping="$app/build/app/outputs/mapping/${flavor}Release/mapping.txt"
if [[ -f "$mapping" ]]; then cp "$mapping" "$symbols/mapping.txt"; else echo "warning: no R8 mapping at $mapping" >&2; fi

echo "release:  $release"
echo "symbols:  $symbols"

if [[ -z "${SENTRY_AUTH_TOKEN:-}" || -z "${SENTRY_ORG:-}" || -z "${SENTRY_PROJECT:-}" ]]; then
  echo "Sentry: not uploaded (set SENTRY_AUTH_TOKEN, SENTRY_ORG, SENTRY_PROJECT). Keep $symbols." >&2
  exit 0
fi

# Dart debug symbols and the obfuscation map, under this release.
"$flutter" pub run sentry_dart_plugin \
  --sentry-define=release="$release" \
  --sentry-define=symbols_path="$symbols" \
  --sentry-define=dart_symbol_map_path="$symbols/obfuscation.map.json" \
  --sentry-define=upload_debug_symbols=true \
  --sentry-define=upload_source_maps=false

# The R8 mapping for the Java/Kotlin frames.
cli="$(command -v sentry-cli || true)"
[[ -z "$cli" && -x "$mobile/../frontend/node_modules/.bin/sentry-cli" ]] && cli="$mobile/../frontend/node_modules/.bin/sentry-cli"
if [[ -n "$cli" && -f "$symbols/mapping.txt" ]]; then
  "$cli" upload-proguard --org "$SENTRY_ORG" --project "$SENTRY_PROJECT" "$symbols/mapping.txt"
else
  echo "warning: R8 mapping not uploaded (no sentry-cli or no mapping)" >&2
fi
