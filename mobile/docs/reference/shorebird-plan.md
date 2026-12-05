# Shorebird code push: plan for the Flutter app

Status (2026-12-05): **Phases 0–3 done; Phase 1 trial passed on the I2208.**
Phase 4 (the first playtest and prod Shorebird store builds) is next, when
the owner wants a store release. The owner decided D1 (local), D2 (own keys;
prod has a separate pair), D3 (silent) and D4 (vague policy line).

### Phase 1 results (dev flavour, vivo I2208, 2026-12-05)

| Check | Result |
|---|---|
| CLI 1.6.154 supports Flutter 3.50.1, AGP 9.3.1, R8 + obfuscation | yes: release built in 7 min 21 s |
| Patch build (`patch_release.sh dev`) | 3 min 24 s; release obfuscation map reused automatically |
| Patch size for a one-line Dart change | 371 KB (arm64), download 380 KB |
| Signature check on the phone | "Patch signature is valid" (our dev key) |
| Delivery | downloaded at launch, applied on the next cold start, text visibly changed |
| Rollback | `patches rollback`: phone back on release code after one start |
| Cold start (`am start -W`, TotalTime) | release only 757 / 521 / 414 ms; with patch 475 / 539 / 392 ms; after rollback 392 / 369 ms: no regression |
| Sentry symbols | release and patch Dart symbols uploaded (meetifyy-dev) |
| Sentry `patch` tag | set by the app; not yet seen on a real event (none raised during the trial) |


## What Shorebird is for

`shorebird patch` updates the **Dart code** of an installed store release
without Play review. A phone downloads the patch in the background and
runs it on the **next launch**. A running app is never swapped.

Shorebird sits alongside the existing version gate (`GET /api/app/version`,
`core/version/version_gate.dart`):

| Situation | Lever |
|---|---|
| A Dart bug in a release that is already shipped | **Shorebird patch** |
| Native code, plugins, assets, permissions, Flutter upgrade | **Store release**, then `MOBILE_LATEST_VERSION_ANDROID` (nudge) |
| Old builds must stop: a broken API contract, or a security fix that is not Dart-only | Store release, then `MOBILE_MIN_VERSION_ANDROID` (wall) |

## What a patch can and cannot change

| Patchable (Dart only) | Store release only |
|---|---|
| Screens, widgets, layout, animations written in Dart | Anything under `app/android/`: Kotlin, Gradle, `AndroidManifest.xml`, R8 rules |
| Business logic, Riverpod providers, API calls (`packages/meetifyy_api`) | New or upgraded packages with native code (Firebase, Sentry native, media, camera, …) |
| Copy and strings in Dart | **Assets**: images (the opening-garden pictures), fonts, icons, Lottie/JSON files under `assets/` |
| Pure-Dart package changes | Flutter or Dart SDK version |
| `gone_content.dart` path list, filters, parsing fixes | `google-services.json`, app id, signing, permissions |
| Feature flags read from the server | The `--dart-define-from-file` config (API host, env) |

Rules that follow from this table:

1. **A patch may only call API that production already serves.** Ship the
   backend first, exactly as for a store release.
2. **A patch must not reference an asset the release lacks.** It would show
   a blank image or throw. The patch command warns about asset diffs. Never
   pass `--allow-asset-diffs` to silence it.
3. **A patch must not change the environment.** `config/<flavour>.json` is
   read at build time, and a patch built with a different file would point
   the release at a different backend. The release script pins it, see Phase 2.

## Phase 0: owner decisions and account (owner)

- [ ] Create the Shorebird account (free Hobby plan, one user). Only the
      owner signs in. No credentials go into the repo.
- [ ] **D1. Who ships a production patch?** Proposal: the owner runs it
      locally through `tool/release/patch_release.sh prod`, the same way the
      AAB is built today. A CI workflow can come later (Phase 6). Either way
      a production patch is a deployment, so it needs the owner's explicit
      go-ahead every time.
- [ ] **D2. Patch signing.** Proposal: **self-managed keys**, not the
      managed default. Then a stolen Shorebird login alone cannot push code
      to phones. The keypair lives in `local/keystore/shorebird/`, which is
      git-ignored and backed up with the upload keystore. The public key is
      baked into each release, and losing the private key means no more
      patches until the next store release.
- [ ] **D3. Update behaviour.** Proposal: silent. Download in the
      background and apply on the next cold start, with no prompt and no
      forced restart. A critical fix uses the version gate instead. Never
      restart the app on our own: a restart mid sign-in refresh is exactly
      the failure memory warns about.
- [ ] **D4. Privacy policy line.** The updater contacts Shorebird's servers
      at launch, sending app id, release version, platform, architecture and
      a random client id. Add one sentence to the privacy policy (web and app).

## Phase 1: trial on the dev flavour (agent, dev only)

Goal: prove Shorebird works with **Flutter 3.50.1, Dart 3.14.0, AGP 9.3.1,
Kotlin 2.4.20, R8 and obfuscation** before anything depends on it.

1. Install the Shorebird CLI under `~/.shorebird` and run `shorebird doctor`.
2. Run `shorebird flutter versions list` and confirm `3.50.1` is offered.
   If not, stop and wait for their release.
3. `shorebird init` in `mobile/app`. This writes `shorebird.yaml` and
   registers `app.meetifyy.dev`. Keep it uncommitted until Phase 2.
4. `shorebird release android --flavor dev --artifact apk -- --dart-define-from-file=config/dev.json`
   with obfuscation, all inside `tool/capped.sh`. Install it on the phone.
5. Change one visible Dart string, run `shorebird patch android --flavor dev`,
   then cold-start twice and confirm the string changed.
6. Measure and record in `docs/PROGRESS.md`:
   - patch download size, as Shorebird reports it, for (a) a one-line fix and (b) a medium screen change
   - APK size compared with a stock build (+1–3 MB expected for the engine)
   - cold-start time on the I2208 with `tool/perf` (baseline about 710 ms): with and without a pending patch
   - that Sentry still reports a crash with readable frames from the patched code
7. Roll the patch back in the Shorebird console. On the next launch the
   app must run the release code again.

Exit: every step passes, or the blocker is written down and we wait.

## Phase 2: release tooling (agent)

### `shorebird.yaml`

One Shorebird app per flavour, so a patch can never land on the wrong build:

```yaml
app_id: <dev-app-id>          # default = dev
flavors:
  dev: <dev-app-id>           # app.meetifyy.dev, dev API
  playtest: <playtest-app-id> # app.meetifyy, Play closed testing, dev API
  prod: <prod-app-id>         # app.meetifyy, store, production API
auto_update: true
patch_verification: install_only  # 'strict' re-hashes every launch (12–20 ms)
```

`playtest` and `prod` share the package `app.meetifyy` but are separate
Shorebird apps. **A playtest patch can never reach a production install.**
The app ids are not secrets and can be committed.

### `build_release.sh` becomes the single release entry point

- Calls `shorebird release android --flavor <f> --flutter-version=3.50.1`
  instead of `flutter build`, and keeps every existing guard: the
  MEETIFYY_ENV check, R8, `--obfuscate`, `--split-debug-info`, the
  obfuscation map, the ProGuard UUID, `capped.sh`, and the Sentry upload.
- Verify in Phase 1 that our `--extra-gen-snapshot-options=--save-obfuscation-map`
  works alongside Shorebird's own obfuscation handling. Shorebird applies
  the release's obfuscation to patches automatically.
- Adds `--public-key-path` (D2).
- Writes `build/releases/<flavour>-<version>+<code>.json` with the release
  commit and a SHA-256 of `config/<flavour>.json`. Commit this record.
- Tags the commit `android-<flavour>-v<version>+<code>`.

### New `tool/release/patch_release.sh <flavour> [--track staging|stable]`

Refuses to run unless all of these hold:

- the working tree is clean and HEAD descends from the release tag;
- `config/<flavour>.json` hashes the same as at release time;
- `app/android/`, `pubspec.lock` native packages, `assets/` and the Flutter
  version are unchanged since the tag (a `git diff` check, so mistakes are
  blocked in code rather than remembered);
- `flutter test` and `dart analyze --fatal-infos` pass (through `capped.sh`).

Then:

- `shorebird patch android --flavor <f> --track staging` (the default is
  staging, never straight to stable), signed with the private key;
- uploads the patch's Dart symbols to Sentry under release
  `meetifyy-android@<version>+<commit>`. The `MEETIFYY_COMMIT` dart-define
  changes with each patch, so every patch is its own Sentry release.

Like today, release and patch builds run from a **clean git worktree**.

## Phase 3: app code (agent, web parity not needed)

1. Add `shorebird_code_push` (pure Dart).
2. New `core/updates/patch_updater.dart` (Riverpod):
   - reads the current patch number at start-up and sets the Sentry tag
     `patch` so every report says which patch it came from;
   - re-checks on resume at most every 5 minutes, using the same
     `AppLifecycleListener` pattern as `VersionGate`, and downloads quietly;
   - never restarts the app or prompts (D3);
   - fails silently and logs to Sentry as a breadcrumb only. A Shorebird
     outage, or the free-tier limit (`patches_check_limit_exceeded`), must
     never affect the app.
3. Settings → About shows `2.0.2 (6) · patch 3`, so testers can report exactly what they run.
4. Tests: unit tests for the updater (fake `ShorebirdUpdater`: no patch,
   patch ready, error, limit exceeded) and a widget test for the About line.
5. Debug and profile builds have no updater. Code must handle "Shorebird not
   available" as the normal case.

## Phase 4: first Shorebird store releases (owner uploads)

1. Playtest: `build_release.sh playtest` gives versionCode **≥ 6**. Verify
   it with the existing checklist in memory (`play-test-bundle`), plus the
   Shorebird release record. The owner uploads it to closed testing.
2. Do a live patch drill on testers: a harmless visible change to staging,
   check on the owner's phone, promote to stable, confirm two testers got it.
3. Prod: the next production AAB is built the same way. Until then, prod
   installs are not patchable.

## Phase 5: hotfix workflow (written into `mobile/docs/`)

```
bug found in prod 2.0.2(6)
  → is the fix Dart-only and inside the "patchable" table?
      no  → normal store release (+ version gate if urgent)
      yes → branch hotfix/2.0.2 from tag android-prod-v2.0.2+6
          → fix + test, PR into the hotfix branch
          → patch_release.sh playtest   (staging → owner checks → stable)
          → patch_release.sh prod       (staging → owner checks → stable)   ← owner go-ahead
          → watch Sentry 1 h; roll back in the console if crash rate rises
          → merge the fix back into development
```

- One patch per real bug, and no features by patch. Bigger changes go
  through Play review, which keeps us inside store policy.
- A new store release resets the patch line. Patches apply to one release only.
- Rollback drill: once per quarter, roll back a no-op patch on dev.

## Phase 6 (optional, later): CI

Add a `workflow_dispatch` job `patch-android.yml` with a `SHOREBIRD_TOKEN`
secret in the **GitHub `Production` environment**, protected by required
reviewers so the owner approves each run. The dev and playtest tokens go in
`development`. Do not change the `environment:` key of existing workflows
(OIDC subjects). Only do this if local patching becomes a bottleneck.

## Costs and limits

- Hobby (free): 5,000 patch installs a month, one user. One install is one
  device downloading one patch. Dev and playtest patches count too.
- Over the limit, patches stop being delivered until next month or an
  upgrade (about $20/month for 50,000). The app keeps running the release
  code.
- Engine overhead: about +1.35 MB download and +2.6 MB on disk, per
  Shorebird's FAQ. Verify in Phase 1.

## Risks

| Risk | Mitigation |
|---|---|
| Shorebird lags a Flutter upgrade | Upgrade Flutter only once `shorebird flutter versions list` offers it. Dropping Shorebird is one plain `flutter build` away |
| AGP 9 / R8 incompatibility | Phase 1 proves it before anything depends on it |
| A bad patch reaches everyone fast | staging track → owner check → stable; Sentry watch; console rollback |
| Shorebird account compromise | Self-managed patch signing (D2) |
| Patch calls an API prod does not have | Backend ships first, same rule as store releases |
| Asset or native drift in a patch | `patch_release.sh` diff guard blocks it |
| Crash reports unreadable | Per-patch Sentry release + symbols, `patch` tag |
| Startup regression | Measured in Phase 1 against the 710 ms baseline; `install_only` verification |

## Sources

- Shorebird docs: FAQ, how devices get patches, patch signing, performance,
  flavors (docs.shorebird.dev), read 2026-12-05.
