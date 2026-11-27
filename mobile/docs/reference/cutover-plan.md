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
| Version code | 2 (`1.1`, `frontend/android/app/build.gradle`) | 3 (`2.0.0+3`, `app/pubspec.yaml`) | Must be higher than every upload on every track. Check the Play Console's highest code before each upload. |
| Sign-in | `capacitor-secure-storage` (Keystore AES-GCM) | `SessionVault` (Keystore AES-GCM) | `LegacySessionImporter` carries the refresh token over on the first launch (Q-02); verified by installing over a signed-in Capacitor app on the I2208 (2026-11-26). |
| Push | Firebase, `google-services.json` per build | the same Firebase projects; files in `app/android/app/src/<flavour>/` (git-ignored) | Same app id and Firebase project, so the device normally keeps its FCM token; the app registers it on first launch and the server upserts it by token (`push-devices.service.ts`). A token that did change leaves the old row until FCM reports it invalid or the per-user cap prunes it. |
| App Links | `meetifyy.app` | `meetifyy.app` (playtest, prod), `dev.meetifyy.app` (dev) | `assetlinks.json` must list the Play signing key's SHA-256 (it is the same key, so nothing changes). |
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

1. **Closed testing first.** `tool/release/build_release.sh playtest` →
   `build/app/outputs/bundle/playtestRelease/app-playtest-release.aab`. It talks
   to the development API (as the Capacitor playtest build does) and is signed
   with the release key. Verify as for the Capacitor bundle
   (memory note "play-test-bundle"): package and version in the bundle
   manifest, `project_id` meetifyy-dev in the Firebase values, the signing
   certificate's SHA-256 equal to the previous bundle's. Upload to the closed
   track; testers who have the Capacitor test build get it as an update and
   stay signed in.
2. **Regression on the closed track** for a few days: crash-free sessions in
   Sentry (playtest reports to `meetifyy-dev`), sign-in kept across the update,
   push arriving, links opening the app.
3. **Production, staged.** `tool/release/build_release.sh prod`, upload to the
   production track with a staged rollout (10 % → 50 % → 100 %), watching
   Sentry `meetifyy` / `meetifyy-android` at each stage. Play's "halt rollout"
   stops it at any point.
4. **Nudge the rest.** Once at 100 % and healthy, set
   `MOBILE_LATEST_VERSION_ANDROID=2.0.0` on the production API (the Container
   App's environment): Capacitor installs below it see the dismissible update
   prompt on their next cold start.
5. **Close the door later.** After most installs have moved (the Play
   Console's version distribution), raise `MOBILE_MIN_VERSION_ANDROID` to the
   Flutter version: older installs then show the blocking update wall.
6. **Remove the Capacitor app** from the repository (frontend/android, the
   Capacitor plugins and `src/mobile`), and switch the dev application id to
   `app.meetifyy.dev`.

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
