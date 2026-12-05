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
# Shorebird (code push, mobile/docs/reference/shorebird.md): by default the
# build goes through `shorebird release`, so phones running it can receive
# patches; the release is recorded in mobile/releases/ and tagged
# android-<flavour>-v<version>, which is what tool/release/patch_release.sh
# patches against. NO_SHOREBIRD=1 builds with plain Flutter instead (an
# emergency fallback: such a build can never be patched).
#
# Sentry upload: tool/release/upload_symbols.sh runs at the end (credentials
# and the org per flavour are explained there). Prod is checked before the
# build and FAILS without credentials; dev and playtest warn and go on. The R8 mapping is tied to
# the build by a fresh ProGuard UUID in its manifest (io.sentry.ProguardUuids).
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
# The app refuses to start on any other MEETIFYY_ENV (AppConfig.parse), and a
# store build that cannot start is only found once it is on phones: 2.0.0 (3).
env_value="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("MEETIFYY_ENV", ""))' "$config")"
case "$flavor:$env_value" in
  dev:development | playtest:development | prod:production) ;;
  *) echo "$config: MEETIFYY_ENV is \"$env_value\"; $flavor needs $([[ $flavor == prod ]] && echo production || echo development)" >&2; exit 1 ;;
esac

# Production symbols must be uploadable, so check before the long build.
[[ "$flavor" != prod ]] || "$here/upload_symbols.sh" --check prod || { echo "refusing to build: production symbols cannot be uploaded (see above)" >&2; exit 1; }

commit="$(git -C "$mobile" rev-parse --short=12 HEAD)"
if ! git -C "$mobile" diff --quiet -- app packages; then
  echo "note: the working tree has changes; the release is named after $commit but includes them" >&2
fi
version_line="$(grep -E '^version:' "$app/pubspec.yaml" | awk '{print $2}')"
version_name="${version_line%%+*}"
release="meetifyy-android@${version_name}+${commit}"
symbols="$app/build/symbols/$flavor-$commit"
mkdir -p "$symbols"
proguard_uuid="$(python3 -c 'import uuid; print(uuid.uuid4())')"
echo "$proguard_uuid" > "$symbols/proguard-uuid"

extra=()
[[ "$kind" == "apk" ]] && extra+=(--target-platform android-arm64)

cd "$app"
# R8 needs most of this machine's memory: Kotlin compiles inside the Gradle
# process (no second 1 GB daemon), and stale daemons are stopped first.
(cd android && ./gradlew --stop >/dev/null 2>&1 || true)
# And after: a finished (or failed) build must not leave a 1-2 GB Gradle daemon
# holding this low-memory machine's RAM.
trap '(cd "$app/android" && ./gradlew --stop >/dev/null 2>&1 || true)' EXIT
gradle_env=('ORG_GRADLE_PROJECT_kotlin.compiler.execution.strategy=in-process'
  "ORG_GRADLE_PROJECT_meetifyy.proguardUuid=$proguard_uuid")
dart_args=(--dart-define-from-file="$config"
  --dart-define=MEETIFYY_COMMIT="$commit"
  --obfuscate --split-debug-info="$symbols")
gen_snapshot=(--extra-gen-snapshot-options=--save-obfuscation-map="$symbols/obfuscation.map.json")

if [[ "${NO_SHOREBIRD:-}" == "1" ]]; then
  echo "NO_SHOREBIRD=1: plain Flutter build; this release can never be patched" >&2
  env "${gradle_env[@]}" \
    "$mobile/tool/capped.sh" "${RELEASE_MEM_MB:-5200}" -- "$flutter" build "$kind" --release --flavor "$flavor" \
    "${dart_args[@]}" "${gen_snapshot[@]}" "${extra[@]}"
else
  # shellcheck source=shorebird_env.sh
  source "$here/shorebird_env.sh"
  use_patch_keys "$flavor"
  require_shorebird
  record="$release_records/$flavor/$version_line.json"
  [[ -f "$record" ]] && { echo "$record exists: $flavor $version_line was already released; raise the version in pubspec.yaml" >&2; exit 1; }
  artifact="aab"; [[ "$kind" == "apk" ]] && artifact="apk"
  env "${gradle_env[@]}" \
    "$mobile/tool/capped.sh" "${RELEASE_MEM_MB:-5200}" -- "$shorebird" release android \
    --flavor "$flavor" --artifact "$artifact" \
    --flutter-version="$SHOREBIRD_FLUTTER_VERSION" \
    --public-key-path="$patch_public_key" \
    "${dart_args[@]}" "${extra[@]}" \
    -- "${gen_snapshot[@]}"
  mkdir -p "$release_records/$flavor"
  python3 - "$record" <<PY
import json, sys
json.dump({
  "flavor": "$flavor",
  "version": "$version_line",
  "commit": "$(git -C "$mobile" rev-parse HEAD)",
  "configSha256": "$(sha256_of "$config")",
  "flutterVersion": "$SHOREBIRD_FLUTTER_VERSION",
  "artifact": "$artifact",
  "publicKeySha256": "$(sha256_of "$patch_public_key")",
}, open(sys.argv[1], "w"), indent=2)
open(sys.argv[1], "a").write("\n")
PY
  tag="android-$flavor-v$version_line"
  git -C "$mobile" tag -a "$tag" -m "Shorebird release $flavor $version_line" 2>/dev/null \
    || echo "note: tag $tag already exists; not moved" >&2
  echo "recorded: $record (commit it)  tag: $tag (push it with the branch)"
fi

mapping="$app/build/app/outputs/mapping/${flavor}Release/mapping.txt"
if [[ -f "$mapping" ]]; then cp "$mapping" "$symbols/mapping.txt"; else echo "warning: no R8 mapping at $mapping" >&2; fi

echo "release:  $release"
echo "symbols:  $symbols"

"$here/upload_symbols.sh" "$flavor" "$symbols" "$release"
