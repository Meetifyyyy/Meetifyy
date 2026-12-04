# Structure of `mobile/`

What is where, as built (rewritten 2026-11-27 from the tree itself; the earlier
version was the pre-build plan and listed ~380 files that were never created
because building found better splits). Layering and the dependency rules
between these folders are in [03-architecture.md](03-architecture.md) §3–4
and are enforced by `tool/check_imports.dart` on every `flutter test`.

Counts are Dart files on 2026-11-27 (499 in `lib/` folders).

## Workspace root

| Path | What |
|---|---|
| `pubspec.yaml`, `pubspec.lock` | Pub workspace: `app` and the four packages, one resolution |
| `analysis_options.yaml` | Shared strict lints; the analyzer must report zero infos |
| `.flutter-version` | The pinned SDK (read by CI) |
| `app/` | The Flutter app and its Android project |
| `packages/` | Code with no app dependency (below) |
| `tool/` | Checks, generators, device and release scripts (below) |
| `docs/` | This documentation |

## `app/lib/`

| Folder | Files | What |
|---|---|---|
| `main.dart`, `bootstrap/` | 2 | Entry; reads the launch snapshot (theme, session, profile) before the first frame |
| `app/` | 15 | `meetifyy_app.dart` (root: theme, toasts, gates, notification banner, sign-out cover), `router/` (routes, guards, `MeetifyyPage` and the slide/centre transitions), `shell/` (tab shell, bottom nav, nav chrome, drawer), `navigation/` (intent router: push/link taps), `update_gate.dart`, `sign_out_cover.dart`, `error_fallback.dart` |
| `core/` | 64 | Cross-feature services: `config`, `session` (controller, Keystore vault, sign-out flow, redirect intent), `network` (API provider, connectivity, submission keys), `realtime`, `push`, `query` (entity cache, paging, snapshots), `storage` (drafts, messages, outbox, flags), `media` (signed media, images, video pool, audio, voice), `lifecycle` (first-frame gate, warm-up, idle), `system_ui`, `theme`, `version`, `observability` (Sentry), `platform`, `navigation`, `utils`, `dev`, `feedback` |
| `features/` | 263 | One folder per product area with a barrel file (`<area>.dart`, the only import other code may use) and, as the area needs them, `domain/` (models), `application/` (controllers and providers), `screens/`, `sheets/`, `widgets/`: `auth`, `feed`, `posts`, `profile`, `messages`, `notifications`, `search`, `communities`, `campus`, `campus_events`, `confessions`, `crew`, `instant_match`, `settings`, `info`, `dev_lab` (Component Lab, never in release) |
| `shared/` | 52 | UI used by several features: `gates` (legal update, suspension, account deletion, verification and verified welcome, profile completion), `banner` (in-app notification banner), `share` (share sheets, Instagram story renderer), `media` (full-screen viewer, feed video, cropper), `social`, `richtext`, `account`, `academics`, `covers`, `badges`, `report`, `validation`, `errors`, `widgets` |

## `app/android/`

| Path | What |
|---|---|
| `app/build.gradle.kts` | Flavours `dev` / `playtest` / `prod`, release signing from `local/keystore/release.properties`, R8, the push-file check (D-100) |
| `gradle.properties` | `meetifyy.devApplicationId` / `devAppLabel`: the dev flavour's id and name |
| `app/src/main/AndroidManifest.xml` | Permissions, App Links, push defaults, FileProvider: the Capacitor app's, line for line |
| `app/src/main/kotlin/app/meetifyy/` | 17 Kotlin files: `MainActivity`, `SplashExit`, `SessionVault` + `SessionChannel` + `LegacySessionImporter` (Capacitor sign-in carried over), `PushChannel` + `MeetifyyFirebaseMessagingService`, `DeepLinkChannel`, `KeyboardChannel`, `SystemUiChannel`/`SystemUiTheme`, `VerificationCameraActivity`/`Channel`, `VoiceChannel`, `LocationChannel`, `ImageEncodeChannel`, `InstagramStoriesChannel` |
| `app/src/<flavour>/google-services.json` | Firebase, per flavour, **git-ignored**, owner-held |

Flavour configs: `app/config/<flavour>.json` (git-ignored, made by
`tool/config/make_config.py`); only `*.example.json` are committed.

## `packages/`

| Package | Files | What |
|---|---|---|
| `meetifyy_api` | 58 | Pure Dart API client: transport (Dio, keep-alive, refresh coordinator, failures), endpoints, models, media signing |
| `meetifyy_realtime` | 6 | Own Engine.IO v4 / Socket.IO v5 client, polling first then upgrade (D-059) |
| `meetifyy_ui` | 37 | Design system: tokens (from `frontend/src/styles/variables.css`), theme, fonts, the 157 icons, motion, primitives, components |
| `meetifyy_test_support` | 2 | `usePhone()`: the I2208's size, bars and 8 px touch slop for every widget test |

## `tool/`

| Path | What |
|---|---|
| `capped.sh` | Runs a command under a memory cap (use for every test, analyzer and build on this machine) |
| `check_imports.dart` | Import boundaries, test conventions and code rules (`check_code`) |
| `check_text_scale.dart` | The whole app suite at 1.3x and 2.0x text; fails on any overflow |
| `live.sh` | Hot reload on the phone (see [live-reload.md](live-reload.md)) |
| `release/build_release.sh`, `release/upload_symbols.sh` | Signed, obfuscated release builds and Sentry symbols |
| `config/make_config.py` | Writes a flavour config from the frontend env file of the same environment |
| `fonts/build_fonts.py`, `icons/generate_icons.mjs` | Fonts subset to the web's coverage; icons rendered from the web's own components |
| `parity/` | `compare.py` (side-by-side images) and `web_reference/` (the mock API used for signed-in device checks) |
| `perf/frame_stats.py` | Frame timings from a profile build |

## Tests

`app/test/` mirrors `app/lib/` (`app`, `core`, `shared`, `features/<area>`),
plus `workspace_rules_test.dart`, which runs the import and convention checks.
`app/integration_test/` holds the on-device tests. Each package has its own
`test/`.
