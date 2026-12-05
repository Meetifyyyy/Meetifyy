# Shared settings for the Shorebird release and patch scripts. Sourced, not run.
#
# Pinning: every release and every patch is built with exactly this Flutter.
# A patch built with another Flutter cannot apply, and Shorebird refuses it.
# Raise it only together with a new store release, and only to a version
# `shorebird flutter versions list` offers.
SHOREBIRD_FLUTTER_VERSION="3.50.1"

shorebird="${SHOREBIRD:-$HOME/.shorebird/bin/shorebird}"

# Self-managed patch signing (owner decision D2, mobile/docs/reference/shorebird-plan.md).
# The public key is built into each release; the app then installs only patches
# signed with the matching private key, so a stolen Shorebird login alone cannot
# ship code to phones. Production has its OWN keypair (dev and production never
# share a credential): a leaked dev key cannot sign a production patch.
#   local/keystore/shorebird/dev/   dev + playtest (both on the dev backend)
#   local/keystore/shorebird/prod/  prod only
# local/ is git-ignored; back both up with the upload keystore. Losing a private
# key means no more patches for that flavour until its next store release.
repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
use_patch_keys() {
  local dir="dev"; [[ "$1" == "prod" ]] && dir="prod"
  patch_public_key="$repo_root/local/keystore/shorebird/$dir/public.pem"
  patch_private_key="$repo_root/local/keystore/shorebird/$dir/private.pem"
}

# One committed record per store release: which commit and which config built
# it. patch_release.sh refuses to patch anything that does not match it.
release_records="$repo_root/mobile/releases"

require_shorebird() {
  [[ -n "${patch_public_key:-}" ]] || { echo "call use_patch_keys <flavour> first" >&2; exit 1; }
  [[ -x "$shorebird" ]] || { echo "Shorebird CLI not found at $shorebird (install: mobile/docs/reference/shorebird.md)" >&2; exit 1; }
  [[ -f "$patch_public_key" ]] || { echo "missing $patch_public_key (patch signing key, see mobile/docs/reference/shorebird.md)" >&2; exit 1; }
  [[ -f "$repo_root/mobile/app/shorebird.yaml" ]] || { echo "missing mobile/app/shorebird.yaml (run shorebird init)" >&2; exit 1; }
}

sha256_of() { sha256sum "$1" | awk '{print $1}'; }
