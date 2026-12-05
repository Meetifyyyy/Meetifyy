#!/usr/bin/env bash
# Builds and publishes a Shorebird patch: new Dart code for a store release
# that is already on phones (mobile/docs/reference/shorebird.md).
#
#   tool/release/patch_release.sh <dev|playtest|prod> [--track staging|stable] [--rollout N] [--skip-tests]
#
# The patch targets the release named by the version in app/pubspec.yaml
# (e.g. 2.0.2+6). The default track is staging: check it on a phone with
#   ~/.shorebird/bin/shorebird preview --flavor <f> --release-version <v> --track staging
# then promote it to everyone:
#   ~/.shorebird/bin/shorebird patches promote --flavor <f> --release-version <v> --patch-number <n>
# Roll back:
#   ~/.shorebird/bin/shorebird patches rollback --flavor <f> --release-version <v> --patch-number <n>
#
# It refuses, before building anything, when:
#   - the release was not made with build_release.sh (no record in mobile/releases/),
#   - HEAD does not descend from the release commit, or from the last patch
#     (mobile/releases/<flavour>/<version>.patches): every patch is the whole
#     Dart program, so skipping an earlier patch's fix would undo it,
#   - the working tree is not clean,
#   - config/<flavour>.json differs from the one the release was built with
#     (a patch must never point the release at another backend),
#   - anything under app/android/, any asset folder, or the pinned Flutter
#     version changed since the release (those need a store release),
#   - the tests or the analyzer fail (unless --skip-tests),
#   - prod only: HEAD is not on hotfix/android-prod-v<version> cut from the
#     release tag, or that branch carries a merge or any commit of development
#     or main since the last patch (unreleased work); then the owner confirms
#     the exact list of commits by typing the version,
#   - playtest only: HEAD is not on development, or the owner does not confirm;
#   - --skip-tests with playtest or prod.
# Shorebird then checks native code, assets and build flags again on its own;
# never pass --allow-native-diffs or --allow-asset-diffs to get past it.
set -euo pipefail

flavor="${1:-}"
case "$flavor" in dev | playtest | prod) ;; *) echo "usage: $0 <dev|playtest|prod> [--track staging|stable] [--rollout N] [--skip-tests]" >&2; exit 2 ;; esac
shift
track="staging"
rollout=""
skip_tests=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --track) track="${2:?}"; shift 2 ;;
    --rollout) rollout="${2:?}"; shift 2 ;;
    --skip-tests) skip_tests=1; shift ;;
    *) echo "unknown option $1" >&2; exit 2 ;;
  esac
done
case "$track" in staging | stable) ;; *) echo "--track must be staging or stable" >&2; exit 2 ;; esac

here="$(cd "$(dirname "$0")" && pwd)"
mobile="$(cd "$here/../.." && pwd)"
app="$mobile/app"
flutter="${FLUTTER:-$HOME/.local/flutter/bin/flutter}"
dart="${DART:-$HOME/.local/flutter/bin/dart}"
# shellcheck source=shorebird_env.sh
source "$here/shorebird_env.sh"
use_patch_keys "$flavor"
require_shorebird
[[ -f "$patch_private_key" ]] || { echo "missing $patch_private_key: patches must be signed (D2)" >&2; exit 1; }

fail() { echo "refusing to patch: $*" >&2; exit 1; }

# A production patch is public the moment it is published and its symbols can
# only be uploaded afterwards, so credentials are checked now, before anything
# is built or published. (dev and playtest only warn at the end.)
[[ "$flavor" != prod ]] || "$here/upload_symbols.sh" --check prod || fail "production symbols cannot be uploaded (see above); nothing was built or published"

config="$app/config/$flavor.json"
[[ -f "$config" ]] || fail "missing $config"
version_line="$(grep -E '^version:' "$app/pubspec.yaml" | awk '{print $2}')"
record="$release_records/$flavor/$version_line.json"
[[ -f "$record" ]] || fail "no release record $record: $flavor $version_line was not released with build_release.sh, so it cannot be patched"

field() { python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$record" "$1"; }
release_commit="$(field commit)"
[[ "$(field configSha256)" == "$(sha256_of "$config")" ]] || fail "config/$flavor.json is not the one $version_line was built with"
[[ "$(field flutterVersion)" == "$SHOREBIRD_FLUTTER_VERSION" ]] || fail "the release used Flutter $(field flutterVersion); shorebird_env.sh pins $SHOREBIRD_FLUTTER_VERSION"
[[ "$(field publicKeySha256)" == "$(sha256_of "$patch_public_key")" ]] || fail "the patch signing key is not the one built into $version_line"

# Every patch carries the whole Dart program, so a patch built without an
# earlier patch's fix would silently undo it. Each published patch is logged;
# the next must descend from the last.
patch_log="$release_records/$flavor/$version_line.patches"
# A rolled-back patch no longer reaches anyone, so it does not bind the next
# one: after `shorebird patches rollback`, add " rolled-back" to its line.
last_patch_commit="$( [[ -s "$patch_log" ]] && grep -v 'rolled-back' "$patch_log" | tail -n 1 | awk '{print $1}' || true)"
if [[ -n "$last_patch_commit" ]]; then
  git -C "$mobile" merge-base --is-ancestor "$last_patch_commit" HEAD \
    || fail "HEAD does not contain the last patch (${last_patch_commit:0:12}, see $patch_log); build on top of it or its fixes are lost"
fi
git -C "$mobile" merge-base --is-ancestor "$release_commit" HEAD || fail "HEAD does not descend from the release commit ${release_commit:0:12} (branch the fix from tag android-$flavor-v$version_line)"
[[ -z "$(git -C "$mobile" status --porcelain -- app packages)" ]] || fail "uncommitted changes under mobile/app or mobile/packages; a patch is built only from committed code"

# Playtest patches reach external testers on the dev API: built only from
# development, and the owner confirms the exact version (owner, 2026-12-05).
if [[ "$flavor" == playtest ]]; then
  branch="$(git -C "$mobile" symbolic-ref --quiet --short HEAD || true)"
  [[ "$branch" == development ]] || fail "playtest patches are built only from development (now on '${branch:-a detached HEAD}')"
  [[ "$skip_tests" == 0 ]] || fail "playtest patches never skip the tests"
  [[ -t 0 ]] || fail "a playtest patch needs the owner at the keyboard to confirm"
  read -r -p "Type $version_line to patch the playtest app (external testers): " answer
  [[ "$answer" == "$version_line" ]] || fail "not confirmed"
fi
[[ "$flavor" != prod || "$skip_tests" == 0 ]] || fail "production patches never skip the tests"

# Production patches carry only fixes made for that release (owner, 2026-12-05).
# A patch replaces ALL the app's Dart code, and development and main both
# descend from the release, so a patch built from either would ship every
# unreleased feature to every user, against a production server that may not
# support it. So a prod patch is built only on hotfix/android-prod-v<version>,
# cut from the release tag; fixes reach it by cherry-pick, and merge back into
# main and development only after the patch is published.
if [[ "$flavor" == prod ]]; then
  tag="android-prod-v$version_line"
  hotfix="hotfix/$tag"
  branch="$(git -C "$mobile" symbolic-ref --quiet --short HEAD || true)"
  [[ "$branch" == "$hotfix" ]] || fail "production patches are built only on $hotfix (now on '${branch:-a detached HEAD}'). Start it with: git switch -c $hotfix $tag, then cherry-pick only the fix"
  [[ "$(git -C "$mobile" rev-parse -q --verify "$tag^{commit}" || true)" == "$release_commit" ]] \
    || fail "tag $tag is missing or does not point at the release commit ${release_commit:0:12}"
  base="${last_patch_commit:-$release_commit}"
  new_commits="$(git -C "$mobile" rev-list "$base..HEAD")"
  [[ -n "$new_commits" ]] || fail "nothing new since ${base:0:12}: there is no fix to patch"
  [[ -z "$(git -C "$mobile" rev-list --merges "$base..HEAD")" ]] \
    || fail "$hotfix has a merge commit since ${base:0:12}; bring fixes in with git cherry-pick only, so no unreleased work comes along"
  for other in development main; do
    git -C "$mobile" rev-parse -q --verify "refs/heads/$other" >/dev/null || continue
    leaked="$(comm -12 <(sort <<<"$new_commits") <(git -C "$mobile" rev-list "$other" "^$base" | sort))"
    [[ -z "$leaked" ]] || fail "$(wc -l <<<"$leaked" | tr -d ' ') commit(s) on $hotfix are $other's own commits (e.g. ${leaked:0:12}); that is unreleased work. Cherry-pick the fix instead (it makes a new commit), and merge $hotfix back into $other only after publishing"
  done
  echo "This production patch adds, on top of ${base:0:12}:"
  git -C "$mobile" log --oneline "$base..HEAD" | sed 's/^/  /'
  [[ -t 0 ]] || fail "a production patch needs the owner at the keyboard to confirm (D1)"
  read -r -p "Type $version_line to patch production with exactly these commits: " answer
  [[ "$answer" == "$version_line" ]] || fail "not confirmed"
fi

# Native code and assets cannot be patched. Asset folders come from pubspec.yaml.
assets="$(python3 - "$app/pubspec.yaml" <<'PY'
import re, sys
paths, inside = set(), False
for line in open(sys.argv[1]):
    if re.match(r'^\s+assets:\s*$', line): inside = True; continue
    if inside:
        m = re.match(r'^\s+-\s+(\S+)', line)
        if m: paths.add('app/' + m.group(1).split('/')[0]); continue
        if line.strip(): inside = False
print(' '.join(sorted(paths)))
PY
)"
# shellcheck disable=SC2086
changed="$(git -C "$mobile" diff --name-only "$release_commit" HEAD -- app/android $assets)"
[[ -z "$changed" ]] || fail "these changed since the release and need a store release:
$changed"

commit="$(git -C "$mobile" rev-parse --short=12 HEAD)"
symbols="$app/build/symbols/$flavor-$version_line-patch-$commit"
mkdir -p "$symbols"
# The patch is obfuscated with the release's map (Shorebird reuses it), so the
# release's copy is what Sentry needs to name exception types in this patch.
release_symbols="$app/build/symbols/$flavor-$(field commit | cut -c1-12)"
if [[ -f "$release_symbols/obfuscation.map.json" ]]; then
  cp "$release_symbols/obfuscation.map.json" "$symbols/"
else
  echo "note: no release obfuscation map at $release_symbols; exception type names in this patch stay obfuscated in Sentry" >&2
fi

if [[ "$skip_tests" != 1 ]]; then
  echo "== analyze + tests (through the memory cap)"
  (cd "$app" && "$mobile/tool/capped.sh" 2500 -- "$dart" analyze --fatal-infos lib test)
  (cd "$app" && "$mobile/tool/capped.sh" -- "$flutter" test)
fi

cd "$app"
(cd android && ./gradlew --stop >/dev/null 2>&1 || true)
# And after: a finished (or failed) build must not leave a 1-2 GB Gradle daemon
# holding this low-memory machine's RAM.
trap '(cd "$app/android" && ./gradlew --stop >/dev/null 2>&1 || true)' EXIT
args=(patch android --flavor "$flavor" --release-version "$version_line" --track "$track"
  --public-key-path="$patch_public_key" --private-key-path="$patch_private_key"
  --dart-define-from-file="$config"
  # The release's commit, not this one: the dart-defines must equal the
  # release's (Shorebird refuses a patch whose build flags differ). Sentry
  # tells patches apart by the `patch` tag the app sets.
  --dart-define=MEETIFYY_COMMIT="$(field commit | cut -c1-12)"
  --split-debug-info="$symbols")
[[ -n "$rollout" ]] && args+=(--rollout="$rollout")
"$mobile/tool/capped.sh" "${RELEASE_MEM_MB:-5200}" -- "$shorebird" "${args[@]}"

printf '%s %s %s\n' "$(git -C "$mobile" rev-parse HEAD)" "$track" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >> "$patch_log"
echo "logged:   $patch_log (commit it)"
release="meetifyy-android@${version_line%%+*}+$(field commit | cut -c1-12)"
echo "patched:  $flavor $version_line on track $track (symbols: $symbols)"
if ! "$here/upload_symbols.sh" "$flavor" "$symbols" "$release"; then
  echo "warning: symbol upload failed; crashes in this patch will not read as code until it is redone" >&2
  if [[ "$flavor" == prod ]]; then
    echo "ERROR: the production patch IS published but its symbols are NOT in Sentry. Redo now: $here/upload_symbols.sh prod $symbols $release" >&2
    exit 1
  fi
fi
if [[ "$track" == "staging" ]]; then
  echo "next: check it with"
  echo "  $shorebird preview --flavor $flavor --release-version $version_line --track staging"
  echo "then promote with"
  echo "  $shorebird patches promote --flavor $flavor --release-version $version_line --patch-number <n>"
fi
