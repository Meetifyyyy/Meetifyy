# Cutover: from the Capacitor app to the Flutter app (P12)

How the Flutter app replaces the Capacitor app on people's phones, in order,
and what each step needs. Nothing here is automatic: every outward step
(an upload, a rollout, an environment change) is the owner's.

## What makes it an update, not a second app

| | Capacitor app | Flutter app | Why it matters |
|---|---|---|---|
| Application id (store) | `app.meetifyy` | `app.meetifyy` (playtest and prod flavours) | Same id: Play installs it as an update over the old app, keeping its data. |
| Application id (dev) | `app.meetifyy.dev` | `app.meetifyy.dev` since 2026-11-27 (D-110; `meetifyy.devApplicationId` in `app/android/gradle.properties`) | Installs over the Capacitor DEV APP and keeps its sign-in, Firebase and dev App Links. |
| Signing | upload key `local/keystore/meetifyy-release.jks` + Play App Signing | the same file: `app/android/app/build.gradle.kts` reads `local/keystore/release.properties` | Play refuses an update signed with another key. |
| Version code | 2 (`1.1`, `frontend/android/app/build.gradle`) | 3 = the first closed-testing bundle (`2.0.0+3`, 2026-11-27: could not start, see below); 4 = its replacement (`2.0.0+4`); the production bundle is **5 or higher** | One sequence for the whole app across every track: a code used on closed testing can never be used on production. Raise `version:` in `app/pubspec.yaml` before each new bundle and check the Play Console's highest code first. |
| Sign-in | `capacitor-secure-storage` (Keystore AES-GCM) | `SessionVault` (Keystore AES-GCM) | `LegacySessionImporter` carries the refresh token over on the first launch (Q-02); verified by installing over a signed-in Capacitor app on the I2208 (2026-11-26). |
| Push | Firebase, `google-services.json` per build | the same Firebase projects; files in `app/android/app/src/<flavour>/` (git-ignored) | Same app id and Firebase project, so the device normally keeps its FCM token; the app registers it on first launch and the server upserts it by token (`push-devices.service.ts`). A token that did change leaves the old row until FCM reports it invalid or the per-user cap prunes it. |
| App Links | `meetifyy.app` (no fingerprint published yet) | `meetifyy.app` (playtest, prod), `dev.meetifyy.app` (dev, verified 2026-11-27) | `meetifyy.app` gets the Play app-signing SHA-256 at the production launch (production step 4). |
| Crash reports | Sentry `meetifyy-android` | Sentry `meetifyy-android` (D-025) | Same project; releases `meetifyy-android@<version>+<commit>`; symbols uploaded by `tool/release/build_release.sh`. |

## Before the first upload (owner-held, never committed)

1. `app/config/prod.json`: `tool/config/make_config.py` (production values,
   produced fresh, never copied from development).
2. `app/android/app/src/prod/google-services.json` from the **meetifyy-prod**
   Firebase project (the release build stops without it,
   `checkPushConfigProdRelease`). **On this machine since 2026-11-27**, moved
   from the Capacitor release build; `app/config/prod.json` likewise.
3. `local/keystore/release.properties` and the keystore (already on this
   machine for the playtest bundle).
4. For symbol upload: prod reads the `meetifyy` token from
   `local/sentry-release.env` (present); playtest and dev use `~/.sentryclirc`
   (`meetifyy-dev`). `SENTRY_AUTH_TOKEN` in the environment overrides both.
5. App Links: in the same window as the production rollout (not before: the
   closed-testing build shares the package and key but uses the development
   API), add the Play **app-signing** SHA-256 (Play Console → Test and release
   → App integrity → Play app signing → Settings) and the upload key
   `B6:E0:CD:C0:…:B0:5A` to `"meetifyy.app"` in `frontend/app-links.json`,
   deploy the website, and check `https://meetifyy.app/.well-known/assetlinks.json`.

## Steps

### A. Closed testing (2.0.0, version code 4)

Version code 3 stopped on "Oops! Something Went Wrong" on every install: its
config said `MEETIFYY_ENV` "playtest", which the app rejects at start-up. Code 4
fixes it (`development`); `build_release.sh` and `app_config_test.dart` now
refuse any other value. A release config error only shows on a phone, so the
first launch of every store bundle is checked before it is rolled out.

1. **Build**: `tool/release/build_release.sh playtest` →
   `app/build/app/outputs/bundle/playtestRelease/app-playtest-release.aab`.
   Development API, meetifyy-dev Firebase, Sentry `meetifyy-dev`, release key.
2. **Verify the bundle** (done for the 2026-11-27 build, see PROGRESS): package
   `app.meetifyy`, version 2.0.0 (3), only meetifyy-dev in the Firebase values,
   only `dev-api.meetifyy.app` in the code, the upload key's SHA-256
   `B6:E0:CD:C0:…:B0:5A`, `jarsigner -verify` passes.
3. **Upload** (owner): Play Console → Test and release → Testing → Closed
   testing → the existing track → Create new release → upload the `.aab` →
   release notes → Review → Start rollout.
4. **Check on a tester phone that has 1.1 from Play**: it updates to 2.0.0
   without signing out; push arrives; Sentry `meetifyy-dev` shows release
   `meetifyy-android@2.0.0+<commit>`. Give it a few days.

### B. Production on the Play Store (2.0.0, version code 5 or higher)

Do these in one sitting, in this order.

1. **Before**: a production backend release on `main` that serves this app's
   API (CI runs the migrations first). Raise the production API to 1 vCPU /
   2 GiB (load test, 2026-11-12) and check `VITE_IDEMPOTENCY_KEYS=true` on the
   production website.
2. **Version**: set `version: 2.0.0+4` (or the next code above the highest in
   the Play Console) in `app/pubspec.yaml` and commit it.
3. **Build**: `tool/release/build_release.sh prod` →
   `app/build/app/outputs/bundle/prodRelease/app-prod-release.aab`. Symbols
   upload to Sentry `meetifyy`/`meetifyy-android` by themselves (the script
   says so; if it says "not uploaded", keep `build/symbols/prod-<commit>`).
   Verify like A.2, but with meetifyy-prod and `api.meetifyy.app` only.
4. **App Links**: add the Play app-signing SHA-256 (Play Console → Test and
   release → App integrity → Play app signing → Settings → "App signing key
   certificate") and the upload key to `"meetifyy.app"` in
   `frontend/app-links.json`; deploy the website through `main`; check
   `https://meetifyy.app/.well-known/assetlinks.json` returns both.
5. **Upload** (owner): Test and release → Production → Create new release →
   upload the `.aab` → release notes → Review → **staged rollout 10 %**.
   Play's own review can take hours to days.
6. **Watch** Sentry `meetifyy`/`meetifyy-android` (crash-free sessions, the
   release `meetifyy-android@2.0.0+<commit>`), the first production push
   arriving as a notification, and Play's Android vitals. Then 50 %, then
   100 %. "Halt rollout" stops it at any point.
7. **Nudge the rest.** Once at 100 % and healthy, set
   `MOBILE_LATEST_VERSION_ANDROID=2.0.0` on the production API (the Container
   App's environment): Capacitor installs below it see the dismissible update
   prompt on their next cold start.
8. **Close the door later.** After most installs have moved (Play Console →
   Statistics, by app version), raise `MOBILE_MIN_VERSION_ANDROID` to 2.0.0:
   older installs then show the blocking update wall.
9. **Remove the Capacitor app** from the repository (frontend/android, the
   Capacitor plugins and `src/mobile`; the full list and what must stay is in
   PROGRESS → Migration readiness). The dev id switch is already done (D-110).

## Rolling back

- During a staged rollout: halt it in Play; installs that already updated keep
  the Flutter app.
- A Capacitor build can be shipped again only with a version code above the
  Flutter one. It cannot read the Flutter vault, so anyone it updates is
  signed out once; acceptable for a rollback, worth saying in the release note.
- The server gate is the other lever: lowering `MOBILE_MIN_VERSION_ANDROID`
  takes effect on the next cold start.

## What is not carried over

- Settings kept in the Capacitor WebView's local storage (theme choice,
  recent searches, drafts): the Flutter app starts with its defaults; the
  theme follows the system until changed. The WebView's data is deleted on
  the first launch.
- Parked sign-outs (`mf.session.parkedSignOuts`, refresh tokens the
  Capacitor app still meant to revoke when back online): dropped with the old
  credentials. Their sessions expire on their own (30 days).
