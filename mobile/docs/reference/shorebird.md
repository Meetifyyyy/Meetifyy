# Shorebird code push: how to release and patch

The decisions behind this are in [shorebird-plan.md](shorebird-plan.md). This
page is the how-to.

## What it is

A store build made with `shorebird release` can later receive **patches**:
new Dart code downloaded in the background and run on the **next cold
start**. A patch never changes a running app, never prompts, and never
restarts anything (D3).

Only Dart can be patched. Anything under `app/android/`, assets (images,
fonts, icons, the opening-garden pictures), packages with native code, the
`config/<flavour>.json` environment and the Flutter version all need a store
release. If old installs must stop, use the version gate
(`MOBILE_MIN_VERSION_ANDROID`).

## One-time setup on a machine

1. Install the CLI: `git clone --depth 1 -b stable https://github.com/shorebirdtech/shorebird.git ~/.shorebird`
   then `~/.shorebird/bin/shorebird --version`. The scripts use the full
   path; nothing needs to be on PATH.
2. Sign in as the owner: `~/.shorebird/bin/shorebird login`.
3. Put the patch-signing keypairs in `local/keystore/shorebird/` (git-ignored):
   `dev/` for the dev and playtest flavours, and `prod/` for production only.
   Each holds `private.pem` and `public.pem`. Production has its own pair, so
   a leaked dev key cannot sign a production patch. **Back both up with the
   upload keystore.** A release embeds its flavour's `public.pem`, and the app
   installs only patches signed with the matching `private.pem`. Losing a
   private key means no patches for that flavour until its next store
   release; leaking one means anyone holding a Shorebird login could sign
   code. Never commit them, never print them.

`mobile/app/shorebird.yaml` holds one Shorebird app id per flavour (dev,
playtest, prod). They are not secrets. `playtest` and `prod` share the
package `app.meetifyy` but are separate Shorebird apps, so a playtest patch
can never reach a production install.

## A store release

```
mobile/tool/release/build_release.sh <playtest|prod|dev> [appbundle|apk]
```

This now runs `shorebird release` with Flutter pinned in
`tool/release/shorebird_env.sh` and the public key built in. Every existing
guard still applies (MEETIFYY_ENV check, R8, obfuscation, Sentry symbols).
It also:

- writes `mobile/releases/<flavour>/<version>.json` (commit, config hash,
  Flutter version, key hash). **Commit this file.**
- tags the commit `android-<flavour>-v<version>`. Push the tag with the
  branch.

Raise `version:` in `app/pubspec.yaml` first. The script refuses to release
the same version twice.

`NO_SHOREBIRD=1` builds with plain Flutter. That is an emergency fallback
only, because such a build can never be patched.

## A patch (hotfix)

```
bug in prod 2.0.2+6
  → is the fix Dart only? (no android/, no assets, no native package, no config change)
      no  → store release (+ version gate if urgent)
      yes → fix it on development first, test, commit (as usual)
          → git switch -c hotfix/android-prod-v2.0.2+6 android-prod-v2.0.2+6
          → git cherry-pick -x <the fix commit(s)>      (cherry-pick only: no merge)
          → test on this branch
          → mobile/tool/release/patch_release.sh prod   (owner at the keyboard: confirms
                                                         the exact commits by typing the version)
          → check on a phone, promote, watch Sentry for an hour
          → only now merge hotfix/android-prod-v2.0.2+6 back into main and development
```

**Why a hotfix branch, never development or main** (owner, 2026-12-05). A
patch replaces *all* of the app's Dart code, not just the fix. development and
main both descend from the release, so a patch built from either would ship
every unreleased feature to every user, against a production server that may
not support it yet. The script therefore refuses a prod patch unless:

- HEAD is on `hotfix/android-prod-v<version>`, and tag `android-prod-v<version>`
  points at the release commit;
- the commits since the last patch (or the release) contain no merge, and none
  of development's or main's own commits (a cherry-pick makes a new commit, so
  it passes; a merge or fast-forward of either branch does not);
- the owner types the version after reading the list of commits it will ship.

Merge the hotfix back only after publishing: the check looks at the commits
added since the last published patch, so a fix merged back afterwards does not
block the next patch.

`patch_release.sh` publishes to the **staging** track. Before building
anything it refuses when:

- the release has no record;
- HEAD does not descend from the release commit, or from the last patch;
- the tree is dirty;
- the config or the signing key differs;
- `app/android/` or an asset folder changed;
- the Flutter version differs;
- the analyzer or the tests fail;
- prod: any of the hotfix-branch rules above.

Shorebird then checks native code, assets and build flags again. Never pass
`--allow-native-diffs`, `--allow-asset-diffs` or `--allow-build-flag-diffs`
to get past it.

Before saying a patch is on a phone, run `tool/release/phone_patch.sh`: it
prints the patch actually running and the channel the phone asks for.

Check the staging patch on a phone. Note that `shorebird preview` uninstalls
and reinstalls the app, so the phone loses its data and its sign-in:

```
~/.shorebird/bin/shorebird preview --flavor prod --release-version 2.0.2+6 --track staging
```

Release it to everyone, optionally in steps:

```
~/.shorebird/bin/shorebird patches promote --flavor prod --release-version 2.0.2+6 --patch-number 1
~/.shorebird/bin/shorebird patches promote --flavor prod --release-version 2.0.2+6 --patch-number 1 --rollout 20
~/.shorebird/bin/shorebird patches rollout --flavor prod --release-version 2.0.2+6 --patch-number 1 --percentage 100
```

Roll back. Phones return to the previous patch, or the release code, on
their next start:

```
~/.shorebird/bin/shorebird patches rollback --flavor prod --release-version 2.0.2+6 --patch-number 1
```

Then add ` rolled-back` to that patch's line in
`mobile/releases/<flavour>/<version>.patches` and commit it. A rolled-back
patch reaches no one, so the next patch does not have to contain it.

## Sentry symbols (build and patch)

`tool/release/upload_symbols.sh` uploads the Dart symbols, the obfuscation map
and the R8 mapping. Both `build_release.sh` and `patch_release.sh` call it.

- **sentry-cli** is the one pinned in `frontend/package-lock.json` (2.58.6).
  It is found through `$SENTRY_CLI`, `PATH`, this checkout's
  `frontend/node_modules/.bin`, then the main checkout's, so a worktree or a
  staging copy without `node_modules` still works. Missing everywhere:
  `cd frontend && ../mobile/tool/capped.sh 1500 -- npm ci` (npm 11).
- **Credentials.** Prod needs `SENTRY_AUTH_TOKEN` for org `meetifyy`: in the
  environment, or `export SENTRY_ORG=meetifyy` and `export SENTRY_AUTH_TOKEN=...`
  in `local/sentry-release.env` (git-ignored, owner-set). Dev and playtest use
  org `meetifyy-dev` (environment, or `~/.sentryclirc`). A token for one org is
  never used for the other.
- **Prod is strict.** Before building or publishing, both scripts run
  `upload_symbols.sh --check prod`; without sentry-cli or a token accepted by
  Sentry they stop, with nothing built or published. If the upload itself
  fails after the patch was published (it cannot come earlier: the symbols
  are produced by the patch build), the script exits non-zero and prints the
  redo line. Dev and playtest only warn.
- **Redo** (safe to repeat; also the way to upload symbols kept from an
  earlier run):
  `mobile/tool/release/upload_symbols.sh <flavour> app/build/symbols/<dir> meetifyy-android@<version>+<release commit, 12 chars>`

## Patches never lose earlier fixes

Each patch is the **whole Dart program** at the commit it was built from,
compared against the store release. It is not a change on top of the previous
patch. When a new patch arrives, the phone drops the old one and loses
nothing, because the new patch already contains those fixes.

The one way to lose a fix is to build the next patch from code that lacks it.
`patch_release.sh` logs every published patch in
`mobile/releases/<flavour>/<version>.patches` and refuses a patch whose
commit does not descend from the last one. **Commit that log after every
patch.**

## Patch rules for each app (owner, 2026-12-05)

There are three apps, and each has its own rules. `patch_release.sh` enforces
the parts marked **(script)**; the rest are for whoever runs it.

| | dev | playtest | prod |
|---|---|---|---|
| App id | `app.meetifyy.dev` | `app.meetifyy` (Play closed testing) | `app.meetifyy` (Play production) |
| Backend | dev API | dev API | production API |
| Who gets it | the owner's own phones | external testers | every user |
| Built from | `development`, or a merge of `development` onto the last live dev patch | `development` only **(script)** | `hotfix/android-prod-v<version>` cut from the release tag, fixes by cherry-pick only **(script)** |
| Owner confirms | no | yes, types the version **(script)** | yes, types the version **(script)**, plus Sentry symbols checked first **(script)** |
| Track | staging; stable only when the owner says | staging, then stable after a phone check | staging, then stable after a phone check, optionally in steps |
| Backend first | dev API must already serve what the patch calls | same | production must already serve it |

**Every app, every time:**

1. Tests and analyzer green (the script runs them; never `--skip-tests` for
   playtest or prod).
2. Only Dart changes: no `android/`, assets, native packages, config or Flutter
   version change **(script)**. Never pass `--allow-*-diffs`.
3. Each patch contains every earlier live patch **(script)**. A log line in
   `mobile/releases/<flavour>/<version>.patches` says `rolled-back` only after
   a real `shorebird patches rollback`, or for a staging patch that was never
   promoted. Once promoted, a patch binds every later one: build the next on
   top of it.
4. Before saying a patch is on a phone, run `tool/release/phone_patch.sh`. It
   shows the running patch and the channel the phone asks for. A phone set up
   with `shorebird preview` asks for **staging**; the app's own check asks for
   stable. Publish to the channel the phone actually asks for.
5. `shorebird preview` uninstalls the app: the phone loses its sign-in and
   data. Warn the owner before using it.
6. Testing the release scripts themselves: always with `SHOREBIRD` pointed at a
   stub script, never the real binary. A throwaway clone runs the committed
   script, not your edits.
7. Log every patch, commit the log, and say in the commit what it shipped.

**dev only:** verification patches are built in `/var/tmp/meetifyy-verify`,
with the version set to the installed dev release. If the last dev patch was
promoted, merge `development` onto that patch's commit; otherwise a throwaway
commit on `development` is fine, logged `rolled-back` when it is superseded
while still on staging.

**playtest:** testers are real people on the dev API, so a playtest patch
carries everything on `development`. Patch only from a green `development`
whose backend is already deployed to dev, and write the release note
in 2–3 general lines.

**prod:** see "A patch (hotfix)" above. Never from `development` or `main`.

## Rules

- **A production patch is a deployment.** It is run locally by the owner
  (D1), with an explicit go-ahead each time. It never runs automatically.
- **One patch per real bug.** Features go through Play review.
- **A patch may only call API that production already serves.** The backend
  ships first.
- A new store release starts a new patch line. Patches belong to one release.
- Patches use the **release's** `MEETIFYY_COMMIT`, because Shorebird refuses
  differing dart-defines. Sentry tells patches apart by the `patch` tag the
  app sets (`core/updates/patch_updater.dart`).
- Upgrading Flutter means: wait until `shorebird flutter versions list`
  offers the version, raise `SHOREBIRD_FLUTTER_VERSION`, then ship a store
  release.

## In the app

- The **launch check is the engine's** (`auto_update: true` in
  `shorebird.yaml`). It runs natively, so the fix for a bad patch still
  arrives even if that patch broke Dart code.
- `core/updates/patch_updater.dart` reads the installed patch number, sets
  the Sentry tag `patch`, and checks again when the app returns to the
  foreground at least 5 minutes after the last check. It downloads quietly
  and swallows every failure, including Shorebird being down or the plan's
  install limit (`patches_check_limit_exceeded`).
- Settings → About, the Help footer and support requests show
  `· patch N` when a patch is installed.
- Debug and profile builds, and builds made with `NO_SHOREBIRD=1`, have no
  updater. The code treats that as the normal case.

## Costs

The free Hobby plan covers 5,000 patch installs a month. One install is one
device downloading one patch, and dev and playtest count too. Past the limit,
patches stop arriving until next month and the app keeps running what it has.
Check with `~/.shorebird/bin/shorebird usage`.
