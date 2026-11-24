# Risks, open questions and known issues

## Owner's standing principle (2026-11-18)

> "For all risks mentioned I want you to make sure the outcome must be best,
> even if you have to do something different from the Capacitor app."

So for every risk below, the target is the **best achievable outcome**, not a
copy of the Capacitor app's behaviour. Visual and interaction parity still
governs what the user sees; where the Capacitor app has a weakness (K-01, no text
scaling, fragile reconnects), the Flutter app fixes it.

## Questions for the owner (Q)

| ID | Question | Answer (2026-11-18) | Status |
|---|---|---|---|
| Q-01 | Replace the Capacitor app in place (same ids, same signing key, version 2.0.0)? | Yes, keep the same app ids at cutover; use a different id during development so both apps can be installed and compared. | **Answered** → D-002, D-032 accepted |
| Q-02 | Keep users signed in across the update (one-time import of the Capacitor credentials)? | Not answered yet. Default: yes, built and tested in P12 by installing over a signed-in Capacitor install. | Open (default applies) |
| Q-03 | Back: Capacitor behaviour (back plays the close animation) or gesture-driven predictive back? | The owner left it to me (2026-11-19): parity inside the app, the system's back-to-home kept. | **Answered** → D-081 |
| Q-04 | Sentry: new project or reuse? | **Reuse** the existing Android Sentry project (its DSN, `VITE_SENTRY_ANDROID_DSN`). | **Answered** → D-025 |
| Q-05 | Honour the system font size up to 200%? | Yes, and optimise it properly (the Capacitor app never did). | **Answered** → D-022 accepted |
| Q-06 | Install the Flutter SDK and fontTools? | Yes. Done: Flutter 3.50.0 at `~/.local/flutter`; fontTools in the venv `~/.local/venvs/meetifyy-tools` (the system Python is externally managed). | **Answered**, done |
| Q-07 | Commit `mobile/` to the public repository? | Yes, start committing `mobile/`. Commits contain only `mobile/` paths, on the current branch, never pushed unasked. | **Answered** |
| Q-08 | Tablets/foldables layout? | "Somewhat the website layout but more customised for mobile screens, not a copy of the website." | **Answered** → D-036 |
| Q-09 | Firebase app for the development id? | The owner adds it later; build the push work first. 2026-11-25: nothing is added for the Flutter app now; when the Capacitor app is retired, its Firebase registrations and `google-services.json` files move to the Flutter app (the playtest file is already present, git-ignored). Releases without a file stop at build time (D-100). | **Answered** |
| Q-10 | Install the live Capacitor APK against the mock API for reference states? | Yes, allowed. | **Answered** |

## Risks (R)

| ID | Risk | Impact | Mitigation |
|---|---|---|---|
| R-01 | Socket.IO polling: no maintained Dart client supports long-polling off the web. | Realtime fails on campus/public networks that hang WebSocket upgrades. | Own polling-first client (D-008), spike S2 with a blocked-upgrade test, interop test against the backend's e2e rig. |
| R-02 | Text rendering differs between Chromium and Impeller (shaping, line breaking, sub-pixel positioning). | Small visible differences in line breaks/truncation. | Same fonts, glyph-verified, with the web's optical sizing (D-035, D-041), CSS-equivalent leading (`even`), per-screen side-by-side checks; record any unavoidable difference. **Recorded (2026-11-18):** the text engine rounds each line's height to a whole logical pixel, so a 15.2 px line at `line-height: 1.5` is 23 px, not 22.8 (three lines: 69 vs 68.4, the update wall); positions otherwise match to 0.1 px. **Recorded (2026-11-19):** Chrome rounds a font's ascent and descent to whole pixels and floors the half-leading (a 14.4 px line at `line-height: 1.45` puts 1 px above its 17 px text box, not 1.94); Flutter splits it evenly, as the spec says. Text whose line height leaves fractional leading therefore draws 0.5–1.1 px lower inside a box at the same place (NotFoundState's message: 1.09 px; titles whose line height is a whole pixel match exactly). Measured with word spans in the rig. Not corrected: Flutter exposes no per-line baseline control, and at 2.75 dpr it is invisible side by side. |
| R-03 | `BackdropFilter` blur cost on the I2208 (glass pills, headers). | Jank on scroll or transitions. | Bounded blurs, profile-mode checks, the same "only where visible" rule the web adopted. **Measured with the sheets (2026-11-18, D-063):** a blur whose radius changes each frame costs 16–28 ms of raster per frame, so radii stay fixed and blurs fade by opacity on a layer that does not come and go. Open issue: the first frame that draws a full-screen blur after a few seconds without one costs 30–38 ms (56 ms on the first sheet of a process), because the blur's targets are allocated again; a sheet's entrance therefore starts with one late frame. Not taken: blurring a snapshot of the page once (live content under the sheet, a video or a spinner, would freeze). To revisit with Impeller updates or if the owner notices it. |
| R-04 | Video feed: controller creation per item. | Frame drops, slow first frame. | Controller pool, spike S5, `media_kit` fallback. |
| R-05 | Refresh-token rotation replay: a kill before the new pair is stored revokes the session family. | Unexpected sign-outs. | Store-before-use, single flight, no rotation before foreground; tests; never force-stop within ~3 s of a launch while testing. |
| R-06 | Machine has ~7 GB RAM. | OOM kills during Gradle/analyzer/test runs. | One heavy job at a time; scoped `build_runner`; tests with limited concurrency. |
| R-07 | iOS untested (no Mac). | Unknown iOS issues later. | Keep iOS-neutral code; no iOS-only APIs without a fallback; flag clearly. |
| R-08 | APK size: Flutter adds its engine (the WebView app relied on the system WebView). | Larger download. | App bundle with per-ABI splits; R8 at P12; measure and report. **Measured 2026-11-18:** the dev profile APK is 94.5 MB, but it is unminified (12.8 MB of dex in 11 files) and carries three ABIs (arm64 libraries 22.4 MB: engine 12.1, app code 8.4, VM service 1.8); assets are 2.7 MB. The number that matters is the release bundle per device (R8, one ABI, no VM service), measured at P12. |
| R-09 | Release signing keys and Firebase files are local-only (git-ignored) and owner-held. | Cutover blocked without them. | Owner provides at P12; never committed. |
| R-10 | Parity of bespoke components (MediaViewer ~3,900 lines, MessageBubble ~1,500, CommunityView ~1,600, Settings ~1,900). | Long tail of small behaviours. | Read source line by line; per-screen state list; side-by-side reviews. |
| R-11 | Some shared web components have app-specific branches that may or may not show in the app (e.g. the cookie preferences dialog). | Shipping something the Capacitor app never shows, or missing something it does. | Confirm on the device during each screen's reference capture. |
| R-12 | Development data gaps (e.g. dev post thumbnails missing in R2). | Reference screenshots show broken states. | Use the mock API fixtures for those states. |
| R-13 | `go_router` is in maintenance mode. | Slower fixes for edge bugs. | Mature and Flutter-team owned; routing is isolated in `app/router/`. |
| R-14 | The Instagram story image is drawn by a canvas renderer in the web. | Visual mismatch in shared stories. | Port `story/renderer.js` to a `PictureRecorder` renderer and compare output PNGs. |
| R-15 | Warm-return behaviour (Android 12+ splash on return, surface retention on Vivo). | A flash or stuck splash on return. | Device test at P1 (return after 15 s, 6 min, from Chrome via Recents). |
| R-16 | The keyboard inset Flutter reports (`MediaQuery.viewInsets`, per frame from the IME animation) reaches the screen 1–2 frames after the keyboard's own position: measured by screen recording on the I2208 (2026-11-18), a sheet standing on the keyboard jumps ahead of it in the first frame, then trails it so the keyboard briefly covers the sheet's bottom edge, on opening and closing. The Capacitor app moves its surfaces with one animation started from the IME's start event, with the IME's duration and curve, and is in step. | Every keyboard surface (sheets, composers, chat input) looks detached from the keyboard while it moves. | P2: a predicted keyboard inset — the native side reports each IME animation (start time, from/to, duration, its interpolator sampled), Dart animates the inset for the frame's presentation time, falling back to the reported inset when there is no animation (floating or hardware keyboards); `DragSheet` and `KeyboardLift` read it. Verified frame by frame by screen recording. **Done (2026-11-18, D-066):** opening in step (+0.5 ms mean over 11 frames), closing in step from its third frame; the first two frames of a closing still trail by about one frame (open). |
| R-17 | Glass surfaces are costly to rasterise on Impeller (no raster cache; blurred inner shades are offscreen blur passes each frame). | Jank on any screen with glass (header buttons, post pills) whenever anything moves. | **Measured and fixed (2026-11-19, D-072):** Lab scroll over a dozen glass surfaces 50–100 ms raster per frame → 5 ms (baseline without glass 3 ms). Remaining: the first frame that shows a new glass size draws its shade once (one 18 ms frame seen). Re-measure on the Home feed at P4 (many pills, same sizes, cached once). |
| R-18 | Widget tests run with Flutter's default 18 px touch slop and smooth 10 px steps, not the phone's 8 px slop and fast events: gesture races can pass in tests and fail on the device. | A gesture that works in tests and not for users. | **Found and fixed (2026-11-19):** pull-to-refresh lost every quick pull to the list on the I2208. Every test now sets the phone with `usePhone()` (8 px slop, D-073), enforced by `workspace_rules_test.dart`; drags that compete with a list use `SheetDragDetector` (D-074). Device check by screen recording stays part of every gesture item. |
| R-19 | Widget tests drew text in the test font (one em per glyph) at 1.0x only. | Large-text overflow went unseen: 22 sites at 2.0x across P4–P11 were found by the 2026-11-24 review. | Real fonts in every app test and the `tool/check_text_scale.dart` sweep at 1.3x and 2.0x, which fails on any overflow (D-099). Run it before every gate. |

## Known issues found in the Capacitor app (K)

| ID | Found | Issue | Relevance |
|---|---|---|---|
| K-01 | 2026-11-18 | Changing the system font size while the app is open recreates the activity, and the opening screen stays **black** (`AppOpenScreen` at `opacity: 0` waits for a splash-exit signal a recreated activity never sends). Reproduced at font scale 1.3 on the I2208 (signed out); recovered by force-stopping the signed-out app. | Must not be reproduced in Flutter (it is not: Flutter handles font-scale changes without an activity restart). The owner may want it fixed in the Capacitor app until cutover. |
| K-02 | 2026-11-18 | The update wall ("Time to update") ignores dark mode: in a dark theme it stays white (`#FDFDFD`) with pale grey body text, because its colours fall back to light values the app's dark theme never defines (UpdateGate.module.css). Seen in the dark capture of `--scenario update-blocked`. | Fixed in Flutter: the wall follows the dark theme (D-054); the light wall is unchanged. |
