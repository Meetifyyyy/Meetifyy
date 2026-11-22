# Progress

Updated after every meaningful step. "Done" means implemented **and** verified
as defined in [00-guidelines.md](00-guidelines.md) §5, with the evidence noted.

**Current state (2026-11-22):** P4 Home and posts is **Done (G4 signed off)**, and **P5 Profile and social graph** is implemented, tested, and installed on the I2208 (`10BD5708Z6000TG`, profile build against the real `dev` API, waiting for G5 review). Every P5 screen and shared social primitive is wired: `/profile` (tab root) and `/profile/:username` (`ProfileScreen` with collapsing blurred cover header, `CoverImage` rendering all 14 canonical CSS patterns/gradients + R2 photos + optimistic upload progress, `showCoverEditorSheet`, `showAvatarPickerSheet` + `showMediaCropper` avatar editing, balanced 1-or-2-row academic/interest chips, live `Posts`/`Followers`/`Following` stats synced to `SessionController` & `AppDrawer`, `Edit Profile` / `Share Profile` / `FollowButton` / `Message`, private-account lock state, `ProfilePageSkeleton`, and paginated user posts), shared tri-state `FollowGraphController` + `FollowButton` (Follow / Requested / Following + Unfollow confirmation), `showUserListSheet` (Followers/Following tabs + debounced server search + infinite scroll), `showShareProfileSheet`, `blockUser` confirmation, and `/notifications/follow-requests` (`FollowRequestsScreen` with optimistic Accept/Decline). Tests: 120 design system, 51 API, 22 realtime, 282 app (including workspace rules, 235 source files / 71 test files, 0 violations).

---

## Phase overview

| Phase | Status | Gate |
|---|---|---|
| Planning (inventory, stack, architecture, structure, roadmap) | Done; owner answered Q-01, Q-04–Q-10 | Owner review of `mobile/docs/` |
| P0 Toolchain and skeleton | Done | G0 |
| P1 Core platform and walking skeleton | Built; **waiting for the G1 review** (see below) | G1 |
| P2 Design system and shared components | Built and verified on the I2208; **waiting for the G2 review** | G2 |
| P3 Auth | Built and verified on the I2208; **waiting for the G3 review** | G3 |
| P4 Home and posts | **Done (G4 signed off 2026-11-22)** | G4 |
| P5 Profile and social graph | Built, tested, and installed on the I2208; **waiting for the G5 review** | G5 |
| P6 Messages | Not started | G6a, G6b |
| P7 Notifications, search, push, links | Not started | G7 |
| P8 Communities | Not started | G8 |
| P9 Campus | Not started | G9 |
| P10 Crew and Instant Match | Not started | G10 |
| P11 Settings | Not started | G11 |
| P12 Hardening and release | Not started | Release candidate |

## G1 review (ready 2026-11-18)

**How:** the "Flutter DEV" app on the I2208 is a profile build against the dev
API. Sign in with your dev account. Everything except the opening screen,
Login, Home's header, the drawer and the bottom nav is a labelled placeholder.

**What to judge (roadmap G1):** opening screen; Login, including the keyboard;
Home's header and auto-hiding chrome; drawer (profile card, Communities box,
Settings row, theme toggle); icons; slide and centre transitions and back;
the theme switch (circle from the toggle); system bars in both themes.

**Measured against the shipped app on this phone** (offline capture of the
exact bundle, the phone's own bar sizes): opening screen within 1 px per
region; Login within 0.73 px; drawer 0 px in dark and light; update wall
within 0.4 px. Text lines can differ by up to 0.2 px each (R-02).

**Cold start** (`am start -W`, profile build, warm page cache): opening screen
901–972 ms, signed-in Home 843–937 ms to display (was 974–1052 before the
session vault, D-061), the native splash held until that first frame. For reference, the Capacitor perf build measured on
2026-11-11: splash reveal at +1171 ms and Home painted 858 ms in-app (median).
Not like for like yet: Home has no feed until P4.

**Deliberate differences from the Capacitor app:** the update wall follows
dark mode (K-02, D-054); Dicebear (SVG) avatars are drawn into PNGs once
(D-058); the socket renews an expiring token before connecting (D-060).

**Known open points:** the theme switch's own frame is still over budget
(about 12–18 ms build and 34–47 ms raster on this phone, D-056; the app root
no longer rebuilds the router on a switch, which did not change that frame,
and this phone's raster times vary up to twofold between runs); the start-up
storage read is solved (D-061); `KeyboardLift` moves to P2 with the sheets; realtime has
not yet run on the phone with a real account (the bell's dot should follow
new notifications once you sign in).

**Questions that become relevant now:** Q-03 (back: Capacitor-style close
animation, or Android's predictive back; parity is the default). Q-02 (keep
Capacitor users signed in across the update) can wait until P12.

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

- The app's own Dart entry (`app/lib/`). The device build was first proven with
  the S1 spike (a copy of this exact `android/` folder); **done in P1 step 1**:
  the real app builds (dev flavour, profile, 63.4 MB), installs beside the DEV
  APP and runs (see below).
- The `meetifyy_api` and `meetifyy_realtime` package skeletons: created with
  their first real code in P1 rather than as empty packages (every file is
  complete when it is written). `meetifyy_api` done; `meetifyy_realtime` with
  spike S2.

## P1 Core platform and walking skeleton: in progress

| Item | Status | Evidence |
|---|---|---|
| `meetifyy_ui` tokens: CSS conversions (`css.dart`), colours light/dark, type scale and semantic styles, radii/shadows/gradients, motion, layout/breakpoints/spacing | Done | `test/tokens/css_parity_test.dart` checks every colour, size, radius, leading and the phone-width dark surface against `variables.css`; shadow blur conversion checked against Flutter's sigma |
| Typography with the web's optical sizing | Done | `test/tokens/typography_test.dart` with the real bundled Inter (axes honoured; `opsz` and `wght` follow restyling) |
| Theme (`MeetifyyTheme` InheritedWidget, base text, icon colour), `context.colors/text/windowSize`, system-bar presets | Done | analyzer clean; used by the icon tests |
| `MeetifyyIcon` painter (cached paths, inherited stroke widths, theme-token colours, cut-outs, semantics) | Done | `test/icons/meetifyy_icon_test.dart`: all 157 icons paint; stroke override; the Campus gap is transparent; Crew CSS overrides; decorative icons hidden from TalkBack |
| App entry (`main.dart`, `bootstrap/`), build config (`core/config/app_config.dart`: validated once, names bad keys, never values) | Done | `test/core/config/app_config_test.dart` |
| Theme controller (web semantics: system until toggled, 50 ms press gap; stored in the native launch-theme prefs) | Done | `test/core/theme/theme_controller_test.dart`; on device the app follows the system's dark mode |
| System bars (edge-to-edge, transparent, icon brightness per theme) | Done | I2208: status and navigation bar pixels = page colour (`#000000` dark) |
| Router: every web path, aliases, guards (opening screen + remembered intent when signed out, public post view, not-found), `PlaceholderScreen` on every route | Done | `test/app/router/route_guards_test.dart`, `app_router_test.dart` |
| Tab shell + bottom nav (D-045): exact geometry, per-glyph sizes and strokes, instant glyph swap, unread dot, spoken labels, back rules | Done | `test/app/shell/bottom_nav_test.dart`; router tests |
| Real app on the device | Done | Installs as `app.meetifyy.flutter.dev` ("Flutter DEV"); `am start -W` cold start 836–1003 ms (3 runs; bare engine was 621–811); Impeller runs its **OpenGL ES** backend on this phone (noted for the P12 performance pass) |
| Page transitions (D-046): slide and centre with the native geometry, curves and timings, per-navigation effect, close with the opening effect, delegated motion of the page beneath, `FadeEarly` | Done (tests); device check at the first real push (opening → Login) | `test/app/router/transitions_test.dart` |
| Auto-hiding chrome (D-051): `nextChromeState` ported rule for rule (top zone 72, jitter 6, hide after 64, min scrollable 240, keyboard holds it), one shared 0.26 s `cubic(0.22, 0.9, 0.3, 1)` animation retargeted like a CSS transition, 600 ms settle on every route change; the nav slides `100 % + 24`, the launcher slot rides on its own 0.28 s transition | Done (tests) | `test/app/shell/chrome_controller_test.dart` (9 tests: every case of the web's `autoHideChrome.test.js`, retargeting, settle, the nav sliding off and back under a real drag) |
| Home header (D-051): measured layout, glass circles, bell with unread dot, wordmark; screen-fixed page gradient and one-colour status strip sliding as one block with the header | Done (tests); device check pending | `test/features/feed/home_header_test.dart` (every measured position; strip colour = the captured `rgb(217, 232, 249)`) |
| Drawer (D-051): measured panel, profile card and counts, Communities box (joined list after idle, 2 min fresh, open/close motion), Settings, theme toggle glyph motion; lives in the shell's own page so a page opened from it slides over it, closes itself once covered; back and the scrim close it | Done (tests); device check pending | `test/app/shell/app_drawer_test.dart` (open curve mid-flight, 12 measured positions, scrim close, every link), `app_router_test.dart` (menu opens, back closes, back then leaves) |
| Glass material and inset shadows (D-053), wordmark, avatar (meetifyy_ui) | Done (tests) | `test/components/glass_and_wordmark_test.dart`: the neutral glass circle matches the shipped app's pixels within 5 levels at 6 points in both themes |
| Media (spike S3, D-050): reference rules, batch signer, fetcher (bearer only for our own API), `MediaImage` with the web's fallback chains, disk cache by media key; `UserAvatar`, `CommunityAvatar`; the bottom nav now shows the user's avatar | Done (tests); device check pending | `packages/meetifyy_api/test/media_test.dart` (10), `app/test/core/media/media_test.dart` (5) |
| Back for a page with nothing beneath (deep link, notification): replaced by its fallback without motion (each page's `goBack(fallback)`: Campus pages → /campus, Crew → /crew, communities → /communities, a chat → /messages, a settings panel → /settings, otherwise /home) instead of leaving the app | Done (tests) | `app_router_test.dart` (deep-linked page → fallback, opened from Home → pops; fallback table) |
| Version gate (D-054): the web's version rules and tests, launch check + 5-minute resume re-check, fail-open, "Time to update" wall (dark-mode fix, K-02) and dismissible banner, store link limited to https/`market:` | Done (tests + device: wall) | `test/core/version/version_policy_test.dart` (the web's cases), `test/app/update_gate_test.dart`: wall and banner at the captured positions within 0.1 px (body text 0.6 px, R-02); [reference/update-gate.md](reference/update-gate.md) |
| First-frame gate and start-up marks (D-055): first frame held until the opening screen's front photos are decoded at their drawn size (cap 900 ms), Timeline marks, `reportFullyDrawn` once (opening screen; Home's first frame until P4), `MEETIFYY_PERF` print | Done (tests); device measurement pending | `test/core/lifecycle/first_frame_gate_test.dart` |
| Theme reveal (D-056): snapshot taken before the switch, growing circular hole drawn by a fragment shader from the drawer's toggle, 800 ms linear, reversal on a second press without a flash, a press during capture cancels, bar icons flip as the circle passes, reduced motion instant | Done (tests + device) | `test/core/theme/theme_reveal_test.dart` (6, incl. consecutive reveals); recorded on the I2208 (profile, mock API): the circle grows from the toggle on every press. Frames: see D-056; the switch frame (~18 ms build, 34–47 ms raster) is still over budget |
| Connectivity (D-057): system connectivity, the web's offline rule, change beats launch read; avatars retry on reconnect | Done (tests) | `test/core/network/connectivity_test.dart` |
| Session vault (D-061): credentials in the app's own Keystore AES-GCM store, decrypted during `onCreate`, one launch read off the main thread; `flutter_secure_storage` and `package_info_plus` removed | Done (tests + device) | `test/core/session/session_vault_test.dart` (5); on the I2208: sign-in persists, ciphertext only, tampered entry → signed out and removed; cold start ~70–130 ms faster (D-061) |
| Keyboard lift primitive (`KeyboardLift`, 03 §12) | Moved to P2 with its first consumer (DragSheet and composers); Login handles its keyboard itself (D-020) | |
| Realtime in the app (`core/realtime/realtime_service.dart`, D-060): one socket per signed-in user from after the first frame; token renewed before a handshake when under 30 s; released 30 s after the app is hidden and reopened when shown; revive after giving up (shown, network back); a server-closed socket redialled only under a new session id; `session:revoked` checked with one signed-in request | Done (tests) | `test/core/realtime/realtime_service_test.dart` (8, fake socket). On the phone: pending a realtime-capable mock or a real sign-in |
| Bell kept current: pushed `notification:count` / `notifications:unread_count`, re-read after every reconnect after the first | Done (tests) | same test file |
| **Device checks, 2026-11-18** (I2208, dark, three-button navigation: bars 32 / 42.18 CSS px) | Done for what is listed | Against the shipped bundle captured with the phone's own insets: opening screen within 1 px per region (headline 0.7 px left: text rasterisation); Login within 0.73 px in every region; Home header and drawer in dark, and the light drawer after the theme reveal, at 0 px offset with identical panel colours; back from Login returns to the opening screen; theme reveal recorded on screen (circle from the toggle, ends light); update wall (mock `--scenario update-blocked`) within 0.4 px of the shipped app (logo and button boxes), in its dark variant (D-054). Cold start, profile build, signed out: `am start -W` 1051–1080 ms (two runs after install 1413–1487), splash released 342–383 ms after Dart starts, fully drawn right after. Signed-in screens ran on a debug build against the mock API (rig README). |
| Fixes from the device checks | Done (tests) | Theme reveal showed only on the first press after launch (controller restart reported `dismissed`); fixed, see D-056. |
| Fixes from the device checks (first pass) | Done (tests) | Login sent two sign-ins for one Enter (no guard while loading; the web disables its button) — guarded, test fails without it; `fullyDrawn` was reported before the held first frame was shown — now after it; both session keys read in one round trip (signed out no longer deletes before the first frame); capture rig served `index.html` for every asset when started with a relative path, and lacked the splash-exit flag |
| Measurement tools: `FrameReport` (frame bursts with build/raster times and the slow frames, `MEETIFYY_PERF`), launch marks per start-up read, profile builds against the mock API (`MEETIFYY_MOCK_API`, never release) | Done | Used for the numbers above; rig README |
| SVG pictures (Dicebear avatars are SVG; the mock's images too) (D-058) | Done (tests + device) | Found on the device (the decoder reads no SVG, so such avatars showed the default glyph). Now drawn once into a 512 px PNG when fetched and kept on disk as PNG; `test/core/media/media_test.dart` (detection, size, pixels); on the I2208 the mock's SVG avatars show in the drawer and the bottom nav |
| `meetifyy_api` transport + auth (login, session with boot profile, launch refresh, logout) + app version (D-047) | Done | `packages/meetifyy_api/test/` (22 tests) |
| Session (secure store with in-memory cache, local-first boot read before the first frame, launch refresh after it, login with IANA time zone, logout/refusal reset, foreground gate for rotation); `sessionStatusProvider` now derived from it | Done (tests); **device run pending**: the phone disconnected from adb after the APK built (2026-11-18) | `test/core/session/session_controller_test.dart` (10 tests); APK builds (76.7 MB) |
| `meetifyy_realtime` (spike S2, D-059): own Engine.IO v4 / Socket.IO v5 client, polling first then WebSocket upgrade | Done (package) | 22 tests: 8 codec/backoff, 14 against the backend's own socket.io 4.8.3 (incl. a middlebox holding the upgrade: stays on polling; refusal and kick not redialled; drop reconnects with fresh auth). Dev API probe (`tool/probe.dart`, no credentials): polling handshake 647 ms, upgraded 330 ms later, refusal = `io server disconnect`. App wiring below |
| App opening screen (`features/auth/screens/app_open_screen.dart`): three slides with the web's spring pager (stiffness 120, critical damping, 8 px slop, 0.35 rubber band, turn at 20 % or 450 px/s), 4 s auto-advance (paused while dragging, backgrounded, leaving, or with reduced motion), travelling blobs that never overlap, stage parallax, photo fan, badge, tiles, accent-word underline drawn on first view, dots, actions with press feedback; launch fade + staggered entrance; leaving fades the content (170 ms) then opens with no motion and replays the entrance on return; display text follows the system size up to 1.3×, body up to 1.5× | Done (tests); **side-by-side device check pending** (phone disconnected); the signup-resume redirect arrives with sign-up (P3) | `test/features/auth/` (13 tests); the tests caught that auto-advance never started on mount (fixed) |
| Login (`features/auth/screens/login_screen.dart` + `widgets/auth_{shell,field,button,alert,palette}.dart`): measured phone layout (hero with the 13-stop mask, frosted back button, 104 px top spacer and footer, content centred between), fields with focus ring / invalid tint / inline errors, password eye that keeps the caret, brand button with the label-up / spinner-in loading swap, bottom alert with the 4 s countdown, lower-case-unless-email, trimmed submit, the web's error texts, keyboard overlays and reveals the button, Android autofill, return to the remembered destination, one sign-in at a time | Done (tests + device: layout within 0.73 px of the shipped app; the keyboard overlays and the button is revealed above it) | `test/features/auth/login_screen_test.dart` (7 tests: both measured layouts, disabled until filled, lower-casing, refused login → alert that hides after 4 s, offline message, good login stores the session); `route_guards_test.dart` (intent after sign-in); reference in `docs/reference/login.md` |

## P2 Design system and shared components: in progress

| Item | Status | Evidence |
|---|---|---|
| `DragSheet` (D-063): bottom sheet / centred dialog route above everything; entrance, exit, drag to dismiss with the web's thresholds and springs, rubber band with skirt, dim and blur that follow the drag, handle, scrolled-content and text-field rules, Back / not dismissible / multi-step Back, tap outside, stands on the keyboard and moves with it (D-066), reduced motion, content scrolls when too tall | Done (tests + device) | `packages/meetifyy_ui/test/components/drag_sheet_test.dart` (25, each drag rule fails when broken: checked by mutation for the scroll and stale-release rules); on the I2208: geometry beside the capture, a short drag springs back, a long one closes, Back hides the keyboard first; frame times in docs/reference/drag-sheet.md |
| `showConfirmSheet` (ConfirmModal) | Done (tests + device) | positions within 0.7 px of the capture with the real Inter; on the device within one device pixel (title glyphs 0.9 px, R-02) |
| `ActionButton` (`.action-btn` primary / secondary / danger, disabled, icon) and its colour tokens | Done (tests + device) | used by the confirm sheet tests; held state per the CSS |
| CSS blur sigma (D-064) | Done | measured in Chrome; the auth back button's blur corrected |
| Component Lab (D-065) | Done (device) | `/dev/lab` from the route extra on the I2208; `test/core/dev/dev_tools_test.dart` (dev builds only; the route exists only with dev tools) |
| Predicted keyboard inset and `KeyboardLift` (R-16, D-066): IME animations reported natively at their start, the inset computed per frame on the IME's curve with a 31 ms lag, `KeyboardInset` scope read by `DragSheet` and `KeyboardLift` | Done (tests + device) | `test/core/system_ui/keyboard_motion_test.dart` (8), sheet and `keyboard_lift_test.dart` (3); screen recordings at five lag values on the I2208: opening +0.5 ms mean (−1…+2), closing −1…−2 ms from its third frame (docs/reference/keyboard.md) |
| Menus (D-067): anchored and at a point, sizes sm/md/lg, rows with icon / danger / disabled, separator, placement and flip rules, spring open and quick close, press-through, Back | Done (tests + device) | `test/components/popover_menu_test.dart` (10); on the I2208 against the capture: 1.5–1.6 levels mean difference inside the menu, light and dark (docs/reference/menu.md) |
| Toasts (D-068, D-069): types, repeat window, replace, duration, placement above the nav / composer / keyboard, centred notices for offline and copy, motion, reduced motion, live region, large screens; `toastsProvider` and the host over every route | Done (tests + device) | `test/components/toast_test.dart` (21, four checked by mutation); geometry against the rig capture (reference/toast.md); on the I2208 the two-line toast sits where the shipped one does |
| Glass action buttons and red glass (D-070); every glass recipe in `glass_surface.dart` | Done (tests + device) | the shipped-pixel glass test still passes; on the I2208 in the Lab |
| Glass painting cost (R-17, D-072) | Done (tests + device) | cached vs live within 2 levels (`glass_and_wordmark_test.dart`); Lab scroll raster p50 5 ms (was 50–100) |
| Component Lab in the drawer (D-071, temporary) | Done (tests + device) | `test/app/shell/app_drawer_test.dart` (row only with the callback, above Settings) |
| Pull-to-refresh (D-075): rubber band, 72 px trigger, 0.45 s hold, lock, settle spring, ring (draw, arm pulse, spin, breathe, reduced motion), sheet surface, offline notice / quiet, refresh from code, nested-scroll and sideways rules; `AppPullToRefresh` | Done (tests + device) | `test/components/pull_to_refresh_test.dart` (21; nested, hold, lock, offline, slop and arena order checked by mutation), `app_pull_to_refresh_test.dart` (3); I2208 recordings of a slow pull and a quick flick; frames 0 over budget (reference/pull-to-refresh.md) |
| Spinner (`.spinner`, button spinner) | Done (tests + device) | sizes by width, 0.75 s turn, semantics; in the Lab |
| `SheetDragDetector` (D-074): drag recognizers join the arena before a list | Done (tests + device) | fast-flick test fails without it; DragSheet suite passes with the phone's slop |
| Workspace rules in `flutter test`, `meetifyy_test_support` with `usePhone()` (D-073) | Done | `app/test/workspace_rules_test.dart` (a probe test with a hand-made screen fails it); all 15 hand-made screens migrated |
| On-screen frame readout in the Lab (`FrameReport.last`) | Done (device) | the vivo log daemon drops app logs; bursts of 10+ frames shown |
| State views (D-077): empty, error with Try Again, offline (inline and full screen with Go back), not found (7 kinds, covers the screen, fades in) | Done (tests + device) | `test/components/state_views_test.dart` (9): positions against the rig captures to the pixel (two gaps checked by mutation), dark colours, text scale 1.3 / 2.0; checked on the I2208 in the Component Lab in dark, light, and 1.3× text scale. Host renders (real Inter, real shadows) on the shipped feed against the rig captures: mean difference 0.16–0.34 of 255 for empty, error and offline, light and dark; the not-found page 1.6–1.9, all of it the message drawn 1.09 px lower (R-02, Chrome floors the half-leading) |
| Skeletons (`Skeleton` rect / circle / text, `RowSkeleton`, `PostPreviewSkeleton`, `ProfilePreviewSkeleton`): the web's greys, 1.5 s band, no band with reduced motion, line heights that grow with text scale, announced once | Done (tests + device) | `test/primitives/skeleton_test.dart` (5: sizes and radii, band pixels at 0 / 750 / 1500 ms, reduced motion and dark pixels, card heights 128 and 256 from the CSS); checked on the I2208 in the Component Lab in dark, light, and 1.3× text scale |
| Query toolkit (D-078, reference/query.md): `queryRetry` on the root container, `CachePolicy` / `usePolicy` with resume and reconnect signals, `PagedNotifier`, `EntityNotifier`, `optimistic`, `SerialToggles`; `OfflineGuard` | Done (tests) | `test/core/query/` (15) and `test/core/network/offline_guard_test.dart` (5); five rules checked by mutation (4xx, staleness, undo, coalescing, page repeats). The tests found two bugs, both fixed: a refetch inside Riverpod's `onResume` (asserts) and a page landing after a refresh appended to the new list |
| Not-found page for unknown paths (D-079): over the whole screen; signed in goes back or to the feed, signed out is light and goes to the opening screen | Done (tests) | `test/app/router/app_router_test.dart` (3; the light theme checked by mutation) |
| Collapsing header | Moved to P5 (D-076) | |
| Tabs, inputs incl. OTP, avatar frame, shared domain widgets (FollowButton and the like) | `OtpCodeInput` (`meetifyy_ui`) and `AppSelect` built with P3 signup; remaining widgets built with their first screens (D-080) | `packages/meetifyy_ui/test/components/otp_code_input_test.dart` (4) |
| Query snapshots, guarded mutations | Done in P4 (D-089) | `FileFeedSnapshotStore`, `FileDraftsStore`, `MutationRegistry`, `LikeSync` |
| Critical and route error screens | P12, with crash reporting (D-080) | |

## P3 Auth: done (waiting for G3 review)

| Item | Status | Evidence |
|---|---|---|
| `AuthPage` and `AuthSwap` (D-083, D-087): centred auth layout, pinned header with back and signup progress, direction-aware page swap, single-pass predicted-keyboard layout without `IntrinsicHeight` or per-frame `ensureVisible` thrashing | Done (tests + device) | `test/features/auth/forgot_password_screen_test.dart`, `test/features/auth/auth_keyboard_layout_test.dart` (4): header and progress bar stay pinned at 0 px delta while form body lifts above 160 px and 320 px keyboard insets and restores to 0.01 px on close; verified on the I2208 |
| Reset your password (`/forgot-password`): format check, no-account message, sent screen naming the address, toast when the mail failed or the address is rate-limited, sent screen on other failures, one request at a time, Back / Back to login / Return to log in | Done (tests + device) | 16 widget tests + E2E check on the I2208 (`nobody@example.edu` → missing-account error; `test@example.edu` → "Check your email" confirmation → "Return to log in") |
| `AuthField` reserved message line, hint, availability status indicator, and reliable tap/re-tap keyboard invocation (`EditableTextState.requestKeyboard()` + `selectPosition`, D-087); `AuthButton` lift; `AuthStatus`, `AuthGhostButton`, `AuthFootLink`, `AuthHeading`; `requestPasswordReset` | Done (tests + device) | `test/features/auth/auth_keyboard_layout_test.dart` + on-device IME verification (`mInputShown=true` on 1st tap, `false` after Back, `true` on re-tapping the already-focused field, `false` after 2nd Back) |
| Sign-up (`/signup`, 6 steps, finishing screen, cold-start resume, GoTrue OTP verification, academic catalog select sheets, password rules, legal consent, D-084) | Done (tests + device) | `test/features/auth/signup_screen_test.dart` (24 tests: step validators, availability debounce, OTP verification, avatar handoff, full 6-step walk-through → Finishing → `/home`, Back rules, cold-start resume); verified E2E on the I2208 against the parity mock server |
| Avatar Picker (`AvatarPickerSheet`) and `MediaCropper` (`showMediaCropper`, D-085): `GlassSurface` action pills, tick-free `"Apply Crop"` primary pill, close-`X`-free Avatar Picker header with symmetric padding below the drag handle, `GridView.builder` + `RepaintBoundary` avatar tiles, isolate PNG crop | Done (tests + device) | `test/features/auth/avatar_picker_sheet_test.dart` (3), `test/shared/media/media_cropper_test.dart` (2); verified on the I2208 in dark, light, and 1.3× text scale |
| Global gates (`GateHost`: legal consent, suspension, account deletion, profile completion sheet, verification sheet, verified welcome dialog), `ReauthSession` + `PersonalEmailForm`, and redesigned full-card-tappable stochastic dotted-gradient `VerificationBanner` (D-086) | Done (tests + device) | `test/shared/gates/gates_test.dart` (5), `packages/meetifyy_api/test/p3_auth_endpoints_test.dart` (7); verified on the I2208 in dark, light, and 1.3× text scale |
| Flicker-free 60 fps page transitions between `AppOpenScreen` and all auth routes (D-088): `_MeetifyyPageRoute` binds `_progress` to `TransitionRoute.controller` and skips `HeroController`'s Frame-0 offstage probe; invariant-depth `SlideTop`/`SlideUnder` with `GlobalKey` + `RepaintBoundary`; `BackdropFilter`-free `AuthBackButton`; pre-warmed `auth_bg.webp` and paused carousel tickers | Done (tests + device) | `test/app/router/transitions_test.dart`, `test/features/auth/auth_transitions_test.dart` (4); measured in profile mode on the I2208 (`SurfaceFlinger --latency`, vsync 16.67 ms): `open -> Log in` went from `max 49.9 ms (1 janky, 1 stall)` to **`p50 16.7 ms, max 17.1–17.3 ms (0 janky, 0 stalls)`**; `open -> Create account`, `Login -> Forgot password`, `Login -> Create account link`, `Signup -> Log in link` all at **`p50 16.7 ms, max 17.0–17.1 ms (0 janky, 0 stalls)`** |

## P4 Home and posts: done (G4 signed off 2026-11-22)

| Item | Status | Evidence |
|---|---|---|
| Shipped Capacitor bundle reference capture (`docs/reference/home-and-posts.md`): `/home` (dark & light), `/post/p-1`, `/saved`, and `PublicPostPage` layout + 0.97-zoom geometry | Done | `mobile/docs/reference/home-and-posts.md`; `tool/parity/web_reference/mock_api.mjs` updated with P4 fixtures |
| `meetifyy_api` P4 endpoints & models: `PostsApi`, `ShareApi`, `ReportsApi`, `UsersApi.searchMentions`, `Post`, `Comment`, `PostPoll`, `PollOption`, `PostMediaItem`, `PostLinkPreview`, `PostMention`, `PostAuthor`, `FeedPage`, `CommentsPage`, `LikeResult`, `PublicSharedPost`, `applyOptimisticCommentDelete` | Done (tests) | `packages/meetifyy_api/test/posts_and_share_api_test.dart` (48/48 API tests pass, 0 analyzer issues) |
| Core query, snapshots, drafts, video pool (Spike S5), and pure text/link/time utilities: `MutationRegistry`, `LikeSync`, `FileFeedSnapshotStore`, `FileDraftsStore`, `FeedVideoRegistry`, `time_format`, `body_text`, `text_limit`, `post_links`, `hashtags`; sign-out reset in `SessionController` | Done (tests) | `app/test/core/query/p4_query_and_drafts_test.dart` (10 unit tests covering coalescing, rollback, user-scoped snapshot isolation, mention validation, TTL, video priority preemption, and all utils) |
| Shared P4 widgets & sheets: `CollegeRepresentativeBadge`, `RichTextView` (`@mentions`, `#hashtags`, shortened links, `"See more"`/`"See less"`), `MentionInput` (with D-087 keyboard re-assertion & `@query` autocomplete), `showReportSheet` (12 reasons, scrollable body + pinned actions), `showSharePostSheet` (copy link + centred toast), `showMediaViewer` (pinch/double-tap zoom, paging, drag-to-dismiss, `PlaybackPriority.viewer`) | Done (tests + device) | `app/test/features/feed/home_and_posts_test.dart`; `dart run tool/check_imports.dart` (0 violations); verified on the I2208: `CollegeRepresentativeBadge`, `#campuslife` / `@kabir_dev` rich text, `showReportSheet` (scrollable reasons + pinned `Cancel` / `Submit Report` footer), `showSharePostSheet` (blurred backdrop, post preview, link pill, `Copy link`), and fullscreen `showMediaViewer` |
| Posts feature (`features/posts/`): single-source `postEntityProvider` + `PostCacheController`, `PostActionsController` (like via `LikeSync`, save via `SerialToggles` + `MutationRegistry`, poll vote with largest-remainder percentages, 12s delete with `"Deleting post…"` overlay), `PostComposer` + `PollEditor` (draft persistence, background media upload up to 6 items, 2–5 poll options, tappable `N/2000` character-limit pill), `PostCard`, `PostActions` (`FadeEarly`), `MediaGrid`, `PollCard`, `LinkPreviewCard`, `PostDetailScreen` + `CommentsSkeleton` + 2-level `CommentTreeView` + `ReplyDock` (`KeyboardLift`), `PublicPostScreen`, bundled Unicode 16.0 `NotoColorEmoji.ttf` | Done (tests + device) | `app/test/features/feed/home_and_posts_test.dart` (12 end-to-end widget tests); verified on the I2208 in dark and light themes; G4 signed off by owner 2026-11-22 |
| Feed & Saved (`features/feed/`): `HomeFeedController` (snapshot restore + head-only refresh + pagination + `ViewedPostDetector` + `FeedScrollMemory`), `HomeCommunitiesStrip` (`lastPostAt` sort, loading ghost, empty prompt), `HomePostSkeleton`, `HomeScreen` (`/home`), `SavedScreen` (`/saved`, expanded/compact toggle persisted in `LocalFlagsStore`), router wiring (`/saved`, `/post/:id`) | Done (tests + device) | `app/test/features/feed/home_and_posts_test.dart`, `app/test/app/router/app_router_test.dart`; verified on the I2208; G4 signed off 2026-11-22 |

## P5 Profile and social graph: built (waiting for G5 review)

| Item | Status | Evidence |
|---|---|---|
| `meetifyy_api` P5 endpoints & models: `UserProfile`, `UserProfileStats`, `UserListItem` (tri-state `isFollowing`), `FollowResult`, `FollowRequestItem`, `FollowRequestsPage`, `FollowRequestAnswerResult`, `UsersApi.getByUsername`, `getFollowers`, `getFollowing`, `follow`, `unfollow`, `getFollowRequests`, `acceptFollowRequest`, `declineFollowRequest`, `blockUser`, `unblockUser`; `CurrentUser` cover/bio/interests/counts getters | Done (tests) | `packages/meetifyy_api/test/users_and_social_api_test.dart` (51/51 API tests pass, `dart analyze --fatal-infos` clean) |
| Shared social graph, covers, interests & share: `userProfileCacheProvider`, tri-state `FollowGraphController` (`SerialToggles` + `MutationRegistry` + live session/drawer count sync), `FollowButton` (Follow / Requested / Following + Unfollow confirmation sheet), `showUserListSheet` (Followers/Following tabs + 250 ms debounced server search + `RowSkeleton` + infinite scroll), `CoverImage` (14 native canonical CSS patterns/gradients + R2 photos + local upload preview), `interests_catalog.dart` (140 emojis + 2-row balancer), `showShareProfileSheet` | Done (tests) | `app/test/features/profile/profile_and_social_test.dart`; `dart run tool/check_imports.dart` (235 source / 71 test files, 0 violations) |
| Profile & Follow Requests screens (`features/profile/`): `ProfileScreen` (`/profile` tab root & `/profile/:username`, collapsing blurred cover header, `showCoverEditorSheet` with 8 patterns + 6 gradients + 3:1 cropped upload, avatar edit via `showAvatarPickerSheet` + 1:1 `showMediaCropper`, balanced academic/interest chips, `Posts`/`Followers`/`Following` stats, private-account lock state, `ProfilePageSkeleton`, paginated user posts, `⋮` menu with Settings / Share / Saved / Report / Block), `FollowRequestsScreen` (`/notifications/follow-requests`, hides `BottomNav`, optimistic Accept/Decline) | Done (tests; installed on I2208 for G5 review) | `app/test/features/profile/profile_and_social_test.dart` (4 end-to-end tests), `app/test/app/router/app_router_test.dart`; full app suite 282/282 passing; `flutter analyze --fatal-infos` clean; real `dev`-API profile APK installed on I2208 (`10BD5708Z6000TG`) |

## Placeholders in use

Removed in the phase named; none may ship (test at P12).

| What | Where | Replaced in |
|---|---|---|
| Messages, chat, group invite | `/messages`, `/messages/:a(/:b)`, `/g/:code` | P6 |
| Search, Notifications | `/search`, `/notifications` | P7 |
| Communities, search, detail | `/communities`, `/communities/search`, `/communities/:id` | P8 |
| Campus hub, directory, communities, events, confessions | `/campus`, `/campus/*` | P9 |
| Crew, search, create, activity | `/crew`, `/crew/*` | P10 |
| Settings, About, website documents | `/settings(/:panel)`, `/about`, legal paths | P11 |
| Bottom nav unread dot not fed | `app/shell/nav_chrome.dart` | P6 |

## Spikes

| ID | Status | Result |
|---|---|---|
| S1 toolchain | Done 2026-11-18 | Profile APK (dev flavour, `app.meetifyy.flutter.dev`) installed and ran beside the Capacitor DEV APP on the I2208. `am start -W` cold start of the bare engine with the splash hold: 621–811 ms (4 runs). `fontWeight` maps to `wght` by itself; `opsz` must be set (24 px line: 327.7 px at opsz 14, 315.5 at 24, 305.7 at 32). Transparent bars verified (status and navigation bar pixels = page colour `#F0F5FC`). Two build fixes found (D-042). |
| S2 realtime polling | Done 2026-11-18 | Own client works against the real server library and the dev API through Cloudflare (D-059); `socket_io_client` not needed as a fallback |
| S3 image cache | Done 2026-11-18 (SVG sources added, D-058) | No image package: a custom `MediaImage` keyed by media key (signed URLs change hourly) walks the web's own fallback chains, keeps bytes on disk (LRU, 200 MB) so pictures show offline, and sends the bearer token only to our API (D-050). Device timing pending. |
| S4 chat list | Not started | |
| S5 video pool | Done 2026-11-22 | `FeedVideoRegistry` (`core/media/video_pool.dart`) enforces a single-active-player policy with `PlaybackPriority` (`feed < voice < viewer`), pausing inline feed video when another plays or when `showMediaViewer` opens (`app/test/core/query/p4_query_and_drafts_test.dart`). |
| S6 Cronet adapter | Not started | |

## Screen sign-off tracker

Filled in from P1 onward: screen, states implemented, parity evidence (paths
under `mobile/.parity/`), owner sign-off date.

| Screen | Phase | States | Parity evidence | Signed off |
|---|---|---|---|---|
| — | | | | |
