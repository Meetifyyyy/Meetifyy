# Progress

Updated after every meaningful step. "Done" means implemented **and** verified
as defined in [00-guidelines.md](00-guidelines.md) §5, with the evidence noted.

**Current state (2026-11-18):** Phase 0 done, with one item carried into P1
(see below). P1 has started with the design-system foundation in
`packages/meetifyy_ui` (tokens, theme, typography, icons: analyzer clean, 19 tests
passing). Next: the app's own entry point, theme controller and system UI, then
the router, shell and placeholders, the API and realtime packages, and the opening
and Login screens.

---

## Phase overview

| Phase | Status | Gate |
|---|---|---|
| Planning (inventory, stack, architecture, structure, roadmap) | Done; owner answered Q-01, Q-04–Q-10 | Owner review of `mobile/docs/` |
| P0 Toolchain and skeleton | Done (one item carried into P1) | G0 |
| P1 Core platform and walking skeleton | In progress | G1 |
| P2 Design system and shared components | Not started | G2 |
| P3 Auth | Not started | G3 |
| P4 Home and posts | Not started | G4 |
| P5 Profile and social graph | Not started | G5 |
| P6 Messages | Not started | G6a, G6b |
| P7 Notifications, search, push, links | Not started | G7 |
| P8 Communities | Not started | G8 |
| P9 Campus | Not started | G9 |
| P10 Crew and Instant Match | Not started | G10 |
| P11 Settings | Not started | G11 |
| P12 Hardening and release | Not started | Release candidate |

## Planning (2026-11-18): done

| Item | Evidence |
|---|---|
| Codebase inspected: routes (`App.jsx`), all `features/`, `shared/`, `layout/`, `mobile/`, `platform/` files (721 source files), endpoints, socket events, native Android code, design tokens, repo docs (`MOBILE_APP.md`, `FEATURES_AND_FLOWS.md`, `ARCHITECTURE.md`, `SECURITY.md` §3, `.agents/AGENTS.md` §6b–6g) | [01-inventory/](01-inventory/README.md) |
| Reference build inspected on the I2208 (`app.meetifyy.dev` 1.1, Android 14, 1080×2408 @ 440 dpi, dark mode) | Signed-out screens seen; signed-in screens pending the owner's sign-in (offered). Found K-01. |
| Backend contract confirmed from code: native `Origin`, Bearer + `x-session-id`, device label from UA, accepted audio types | [00-guidelines.md](00-guidelines.md) §4 |
| Package research (Flutter 3.50/Dart 3.14, Riverpod 3.x, go_router 18.x, flutter_secure_storage 11, socket_io_client 3.1.4 WebSocket-only, cached_network_image status, video_player Media3, native_dio_adapter, text scaling) | [02-tech-stack.md](02-tech-stack.md) |
| Installed Flutter skills read and applied (architecture, state, navigation, networking, persistence, responsive, accessibility, performance, security, animation, UI design) | [03-architecture.md](03-architecture.md) |
| Architecture, full file plan, design system, roadmap, decisions, risks | docs 03–06, DECISIONS.md, RISKS_AND_ISSUES.md |

## P0 Toolchain and skeleton (2026-11-18): done

| Item | Evidence |
|---|---|
| Flutter 3.50.0 / Dart 3.14.0 at `~/.local/flutter` (pinned in `.flutter-version`); JDK 21, Android SDK reused; fontTools in `~/.local/venvs/meetifyy-tools` | `flutter --version`; D-004 |
| Pub workspace (`mobile/pubspec.yaml`: `app`, `packages/meetifyy_ui`), shared strict analysis options (zero infos), `.gitignore` (build outputs, `config/*.json`, `google-services.json`, keystores, `GeneratedPluginRegistrant`) | `flutter analyze --fatal-infos` clean on `app` and `meetifyy_ui` |
| Import-boundary checker `tool/check_imports.dart` (the 7 rules of 03 §3) | Caught all 10 seeded violations; clean on the tree |
| Config: `app/config/*.example.json`; `tool/config/make_config.py` writes `dev.json`/`playtest.json` from the frontend env file of the same environment, refuses to cross environments, never prints values | Generated files are git-ignored; D-040 |
| Android project: flavours `dev` (`app.meetifyy.flutter.dev`, "Flutter DEV") / `playtest` / `prod`; memory-safe Gradle (D-039); manifest (portrait, permissions, App Links for the 7 paths, FCM defaults, Instagram/PROCESS_TEXT queries, back-invoked callback); launcher icons, notification icon, splash logo copied from the Capacitor app; debug-only cleartext for localhost | `app/android/` |
| Native launch: Capacitor-compatible theme prefs (D-037), splash held to Flutter's first frame with the Capacitor exit motion (D-038), `app.meetifyy/system_ui` channel, transparent bars in the window themes (D-019 update) | S1 device run below |
| Fonts: variable Inter (+ italic), Changa, Changa One (+ italic), subset to the web's coverage and verified glyph-for-glyph against the web's woff2 files | `tool/fonts/build_fonts.py`; `fonts-manifest.json`; D-035 |
| Icons: `tool/icons/generate_icons.mjs` renders the web's own icon components; 157 icons, all exact path data; `--check` mode | `icons-manifest.json`; D-043 |
| Token checker | Done as a package test instead of a tool (D-044) |
| Spike S1 | See Spikes; D-041, D-042 |

**Carried into P1 (not done in P0):**

- The app's own Dart entry (`app/lib/`). The device build was proven with the S1
  spike, which used a copy of this exact `android/` folder and Gradle files; the
  real `app` is built and installed at the first P1 step.
- The `meetifyy_api` and `meetifyy_realtime` package skeletons: created with
  their first real code in P1 rather than as empty packages (every file is
  complete when it is written).

## P1 Core platform and walking skeleton: in progress

| Item | Status | Evidence |
|---|---|---|
| `meetifyy_ui` tokens: CSS conversions (`css.dart`), colours light/dark, type scale and semantic styles, radii/shadows/gradients, motion, layout/breakpoints/spacing | Done | `test/tokens/css_parity_test.dart` checks every colour, size, radius, leading and the phone-width dark surface against `variables.css`; shadow blur conversion checked against Flutter's sigma |
| Typography with the web's optical sizing | Done | `test/tokens/typography_test.dart` with the real bundled Inter (axes honoured; `opsz` and `wght` follow restyling) |
| Theme (`MeetifyyTheme` InheritedWidget, base text, icon colour), `context.colors/text/windowSize`, system-bar presets | Done | analyzer clean; used by the icon tests |
| `MeetifyyIcon` painter (cached paths, inherited stroke widths, theme-token colours, cut-outs, semantics) | Done | `test/icons/meetifyy_icon_test.dart`: all 157 icons paint; stroke override; the Campus gap is transparent; Crew CSS overrides; decorative icons hidden from TalkBack |
| App entry, theme controller, system UI, first-frame gate | Next | |
| Router, guards, shell, transitions, `PlaceholderScreen` on every route | Pending | |
| `meetifyy_api`, session, `meetifyy_realtime` (spike S2) | Pending | |
| App opening screen, Login | Pending | |

## Placeholders in use

None yet (no app code).

## Spikes

| ID | Status | Result |
|---|---|---|
| S1 toolchain | Done 2026-11-18 | Profile APK (dev flavour, `app.meetifyy.flutter.dev`) installed and ran beside the Capacitor DEV APP on the I2208. `am start -W` cold start of the bare engine with the splash hold: 621–811 ms (4 runs). `fontWeight` maps to `wght` by itself; `opsz` must be set (24 px line: 327.7 px at opsz 14, 315.5 at 24, 305.7 at 32). Transparent bars verified (status and navigation bar pixels = page colour `#F0F5FC`). Two build fixes found (D-042). |
| S2 realtime polling | Not started | |
| S3 image cache | Not started | |
| S4 chat list | Not started | |
| S5 video pool | Not started | |
| S6 Cronet adapter | Not started | |

## Screen sign-off tracker

Filled in from P1 onward: screen, states implemented, parity evidence (paths
under `mobile/.parity/`), owner sign-off date.

| Screen | Phase | States | Parity evidence | Signed off |
|---|---|---|---|---|
| — | | | | |
