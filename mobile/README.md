# Meetifyy (Flutter)

The native Meetifyy app, rebuilt in Flutter to replace the Capacitor app in
`frontend/android/`. It must look, feel and behave like the current Capacitor dev
build.

**Current state:** Phase 0 (toolchain and skeleton) is done; Phase 1 has started
with the design system (`packages/meetifyy_ui`). See
[docs/PROGRESS.md](docs/PROGRESS.md).

| Path | What |
|---|---|
| `app/` | The Flutter app (Android project, flavours, config examples) |
| `packages/meetifyy_ui/` | Design system: tokens, theme, typography, fonts, icons |
| `tool/` | Import-boundary check, font builder, icon generator, config generator |
| `docs/` | Inventory, stack, architecture, structure, design system, roadmap, decisions, risks, progress |

Common commands (from `mobile/`, with `~/.local/flutter/bin` on `PATH`):

```sh
flutter analyze --fatal-infos app packages/meetifyy_ui   # zero infos
dart run tool/check_imports.dart                         # architecture boundaries
node tool/icons/generate_icons.mjs --check               # icons match the website
(cd packages/meetifyy_ui && flutter test --concurrency=1)
```

Start with [docs/README.md](docs/README.md).
