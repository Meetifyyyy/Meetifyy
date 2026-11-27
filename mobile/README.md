# Meetifyy (Flutter)

The native Meetifyy Android app, built in Flutter to replace the Capacitor app
(`frontend/android/`, the website in a WebView). Same application id
(`app.meetifyy`), same signing key, same Firebase projects and the next version
code, so Play installs it as an update and users stay signed in.

**State (2026-11-27):** every screen is built (no placeholders); phases P0–P12
are done and recorded in [docs/PROGRESS.md](docs/PROGRESS.md), including the
final migration audit. What still stands between this and production is listed
there under "Migration readiness".

| Path | What |
|---|---|
| `app/` | The app: `lib/`, tests, the Android project with flavours `dev`, `playtest`, `prod` |
| `packages/meetifyy_api/` | API client (pure Dart) |
| `packages/meetifyy_realtime/` | Socket.IO client, polling first (D-059) |
| `packages/meetifyy_ui/` | Design system: tokens, theme, fonts, icons, components |
| `packages/meetifyy_test_support/` | `usePhone()` for widget tests |
| `tool/` | Checks, generators, live reload, release scripts |
| `docs/` | Start at [docs/README.md](docs/README.md) |

## Commands

From `mobile/`, with `~/.local/flutter/bin` on `PATH`. On the 7 GB development
machine, wrap every test, analyzer run and build in `tool/capped.sh` (it caps
memory so a runaway cannot take the terminal down).

```sh
flutter pub get
dart analyze --fatal-infos app packages        # zero infos
dart run tool/check_imports.dart               # boundaries, test and code rules
(cd packages/meetifyy_api && flutter test)
(cd packages/meetifyy_realtime && flutter test)
(cd packages/meetifyy_ui && flutter test)
(cd app && flutter test --concurrency=1)       # every app test
dart run tool/check_text_scale.dart            # app tests at 1.3x and 2.0x text
```

CI runs the same checks on every pull request (`.github/workflows/ci.yml`, job
`flutter`).

## Builds

Flavour configs are git-ignored; create them from the frontend env file of the
same environment (never across environments):

```sh
python3 tool/config/make_config.py --env-file ../frontend/.env.development --flavor dev --out app/config/dev.json
python3 tool/config/make_config.py --env-file ../frontend/.env.production  --flavor prod --out app/config/prod.json
```

Firebase files go in `app/android/app/src/<flavour>/google-services.json`
(git-ignored; `dev` from meetifyy-dev, `playtest` from meetifyy-dev,
`prod` from meetifyy-prod). A playtest or prod release without its file stops.

```sh
# profile build for the phone, beside the Capacitor DEV app
(cd app && flutter build apk --profile --flavor dev --dart-define-from-file=config/dev.json)
# signed, R8 + obfuscated release (needs local/keystore/release.properties)
tool/release/build_release.sh playtest            # Play closed testing (development API)
tool/release/build_release.sh prod                # Play production
```

Release steps, signing, version codes and the cutover order:
[docs/reference/cutover-plan.md](docs/reference/cutover-plan.md).
