# Meetifyy (Flutter)

The native Meetifyy app, rebuilt in Flutter to replace the Capacitor app in
`frontend/android/`. It must look, feel and behave like the current Capacitor dev
build.

**Current state:** Phase 0 is done. Phase 1 is in progress: the design system,
app entry, theme, system bars, router with guards, tab shell and bottom nav are
built and run on the device; every screen is still a placeholder. See
[docs/PROGRESS.md](docs/PROGRESS.md).

| Path | What |
|---|---|
| `app/` | The Flutter app (Android project, flavours, config examples) |
| `packages/meetifyy_api/` | API client (pure Dart): transport, auth, version |
| `packages/meetifyy_ui/` | Design system: tokens, theme, typography, fonts, icons, page-transition scope |
| `tool/` | Import-boundary check, font builder, icon generator, config generator |
| `docs/` | Inventory, stack, architecture, structure, design system, roadmap, decisions, risks, progress |

Common commands (from `mobile/`, with `~/.local/flutter/bin` on `PATH`):

```sh
flutter analyze --fatal-infos app packages/meetifyy_ui packages/meetifyy_api   # zero infos
dart run tool/check_imports.dart                         # architecture boundaries
node tool/icons/generate_icons.mjs --check               # icons match the website
(cd packages/meetifyy_ui && flutter test --concurrency=1)
(cd packages/meetifyy_api && dart test --concurrency=1)
(cd app && flutter test --concurrency=1)
# device build (dev flavour beside the Capacitor DEV APP):
(cd app && flutter build apk --profile --flavor dev --dart-define-from-file=config/dev.json)
```

Start with [docs/README.md](docs/README.md).
