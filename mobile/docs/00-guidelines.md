# Guidelines: the standing rules for the Flutter app

These rules apply to every step of the project, not only the first. They come
from the owner's brief (2026-11-18) and from the repository's own rules
(`CLAUDE.md`, `.agents/AGENTS.md`), which keep applying inside `mobile/`.

---

## 1. The goal, precisely

1. **Parity.** The Flutter app looks, feels and behaves like the Capacitor dev
   build: same layout, sizes, colours, typography, copy, motion, gestures, states
   and flows. "Feel" includes timing curves, scroll physics, keyboard behaviour,
   back behaviour and the system bars.
2. **Better technology underneath.** Where Flutter offers a better native way to
   do something (a real native video player, a SQLite store, real page
   transitions instead of screenshot tricks), use it, **as long as the result is
   indistinguishable to the user**. A change the user could notice is not a
   technology choice; it is a design change and needs the owner's approval and a
   decision record.
3. **Fast and optimised.** Cold start, scrolling, transitions and memory are
   measured on the I2208 in profile/release mode, not judged in debug mode.
4. **Responsive and accessible.** Works on any phone width (320 dp and up),
   honours the system font size and display size without overflow or clipped
   text, and keeps light and dark themes consistent (see
   [05-design-system.md](05-design-system.md) §6–7).
5. **Best outcome on every risk** (owner, 2026-11-18): where the Capacitor app
   has a weakness or a risk applies, choose the best achievable result even if
   it differs from the Capacitor app. Parity governs what the user sees; it is
   never a reason to keep a known defect.

## 2. Working rules

- **Inspect before building.** For every screen or component, read its web
  source and look at the reference build first. Sizes, colours, durations and
  copy are copied from source, never approximated.
- **Docs stay current.** After every meaningful step, update
  [PROGRESS.md](PROGRESS.md), and [DECISIONS.md](DECISIONS.md) or
  [RISKS_AND_ISSUES.md](RISKS_AND_ISSUES.md) when something was decided or found.
- **Every file is written complete.** No half-finished versions, no `TODO`
  stubs standing in for behaviour. When a screen depends on something not yet
  built, it links to an explicit `PlaceholderScreen` that names the missing
  feature and the phase that delivers it, and the placeholder is listed in
  PROGRESS.md until it is removed.
- **Nothing is marked done until it is implemented and verified**, with
  evidence: tests passing, analyzer clean, and the parity check in §5 done on the
  device. "Builds and installs" is not verification.
- **Use the installed skills** (`.claude/skills/`) for their areas:
  `flutter-architecture`, `flutter-state-management`, `flutter-navigation`,
  `flutter-networking`, `flutter-persistence`, `flutter-authentication`,
  `flutter-security`, `flutter-animation`, `flutter-visual-effects`,
  `flutter-ui-design`, `flutter-ui-patterns`, `flutter-responsive-layout`,
  `flutter-accessibility`, `flutter-text-rendering`, `flutter-performance`,
  `flutter-notifications`, `flutter-platform-integration`, `flutter-testing`,
  `flutter-add-widget-test`, `flutter-device-testing`, `flutter-build-release`,
  `flutter-observability`, `dart-language`, `dart-concurrency`,
  `dart-run-static-analysis`. When skills conflict, the order is: existing project
  architecture, then official Flutter/Dart docs, then the specialist skills, then
  `ui-ux-pro-max`.
- **Review regularly.** A change the owner will see is shown on the phone
  (side by side with the Capacitor app while it still exists, §6) and signed
  off before it is called done. The build phases P0–P12 and their gates are
  finished; their record is [PROGRESS.md](PROGRESS.md).
- **Measure, don't assume.** Performance claims come with before/after numbers
  from the device. Visual claims come with screenshots or recordings.

## 3. Repository rules that apply here too

- **Production is off limits.** The app is developed against the **development**
  API only. No production credentials, URLs or Firebase files are copied into a
  dev build, and no dev value into a production build.
- **Secrets are never committed.** The repository is public. Flavour config files
  (`mobile/app/config/*.json`), `google-services.json`, keystores and
  `key.properties` are git-ignored; only `*.example` files are committed, with no
  real values. Grep any diff that touches config or docs for live values before
  committing.
- **Public build config is not secret config.** Only public values (API URL, site
  URL, Supabase URL and anon key, Sentry DSN, Facebook App ID) go into the Dart
  build defines. They end up in the binary and must be treated as public.
- **Git:** the owner is the only author (no attribution trailers); never commit
  to `main`; never push, merge or open a PR unless asked.
- **Do not weaken security to make something work.** In particular, never ask
  for `@AllowBearerToken` on a route, never send tokens anywhere but the API, and
  never log a token.

## 4. Backend compatibility contract

The Flutter app is a **new client of the existing API**. It must work against
the API exactly as it is: no backend change is required or allowed for parity.
If one ever seems necessary, stop and ask. What the client must do:

| Concern | Contract | Source |
|---|---|---|
| Native client identity | Send `Origin: https://localhost` on every API request. The API returns tokens in the body, and marks the device row as the app, only for that origin. | `backend/src/auth/auth.controller.ts` (`isNativeAppClient`), `config/app.config.ts` |
| Credentials | `Authorization: Bearer <access>` **plus** `x-session-id` on every authenticated request. A bare bearer is refused. | `docs/SECURITY.md` §3, `core/api/transport.js` |
| Refresh | `POST /api/auth/session/refresh` with the refresh token in the body; single flight (concurrent rotations look like a replay and revoke the session); store the new pair **before** anything else uses it. Stored access token reused at launch only with > 2 min left. | `core/api/transport.js` |
| Device label | User-Agent contains `Android` (e.g. `Meetifyy/2.0.0 (Android 14; I2208)`), so Settings → Devices shows "Meetifyy app on Android". | `user-session.service.ts` (`describe`) |
| Realtime | Socket.IO v4 at path `/socket.io`; handshake `auth: { token, deviceId, sessionId }` re-read on every (re)connect; polling first, then upgrade to WebSocket; 8 s timeout; 15 reconnect attempts, 1 s → 10 s; revive once on resume/online after giving up; never redial after a server-side disconnect (revoked session). | `shared/stores/useGlobalSocketStore.js` |
| Idempotent creates | `Idempotency-Key` on posts, comments, conversations, group chats, communities, activities, discussion messages, events, support requests and Instant Match messages, always (the app has no switch: a native client sends no CORS preflight, D-097). One key per submission (`SubmissionKey.keyFor(payload)`): kept across the user's retries, renewed when the payload changes; the `check_code` rule forbids per-request keys in features. | `docs/FEATURES_AND_FLOWS.md` §3, `shared/lib/idempotencyKey.js` |
| ETags | `If-None-Match` from a per-URL ETag store; a 304 reuses the stored body. | `core/api/etagCache.js` |
| Error codes | `LEGAL_ACKNOWLEDGEMENT_REQUIRED`/`LEGAL_ACK_REQUIRED` → legal gate; `ACCOUNT_SUSPENDED`/`SUSPENDED`/`ACCOUNT_BANNED` → suspension gate; `ACCOUNT_PENDING_DELETION` → deletion gate; `VERIFICATION_REQUIRED` → verification modal; `reauth_required` → reauth sheet; never retry a 4xx. | `core/api/transport.js`, gates |
| Push | FCM. Channel IDs `messages` (high), `social`, `activity`, `community`. Small icon resource `ic_stat_notify`, tint `#2563EB`. Tap payload = intent wire format `{v, t, id \| username \| conversationId}`. These names are permanent contracts. | `docs/FEATURES_AND_FLOWS.md` §2, `core/navigation/intents.ts` |
| Deep links | App Links on the site host for `/post/`, `/profile/`, `/communities/`, `/crew/`, `/inbox/`, `/messages/`, `/g/`. | `frontend/android/app/src/main/AndroidManifest.xml` |
| App identity | Release `app.meetifyy`, debug `app.meetifyy.dev` (at cutover; see D-032 for the development-time id). Same signing keys. `versionCode` > 2, `versionName` > 1.1. | `frontend/android/app/build.gradle` |
| Version gate | `GET /api/app/version` (public): below MIN → blocking wall; below LATEST → dismissible nudge; fail open on any error; checked at cold start and on resume. | `docs/MOBILE_APP.md` §1, `mobile/UpdateGate.jsx` |
| Media formats | Uploads: images are re-encoded as WebP by the Android encoder at the website's quality (80, stepped to 60 above 1 MB; thumbnails 70; D-098), GIFs kept as they are; video mp4, voice `audio/mp4` (AAC in m4a; accepted by the API and playable in every browser). Playback must handle web users' `audio/webm` (Opus) voice notes. Limits from `shared/constants/mediaLimits.js`. | `backend/src/uploads/mime-extension.ts` |
| Share links | Built on the site URL (`VITE_SITE_URL` equivalent), never on a local origin. | `shared/utils/publicOrigin.js` |
| Signup | `POST /api/auth/signup` (our API), then Supabase GoTrue `verify` (type `signup`) with the emailed code, then `POST /api/auth/session/adopt` with that session's refresh token and its access token as `bearer`. `syncProfile` runs before any session is issued. | `shared/context/AuthContext.jsx`, CLAUDE.md §9b |

## 5. Definition of done (a screen or component)

A screen or component is **done** only when all of these hold:

1. Its web source has been read and every state it has is implemented: loading
   (skeleton), empty, error, offline, populated, long content, and any
   permission/eligibility state.
2. It uses design-system tokens only (no ad-hoc colours, sizes or durations).
3. Unit/widget tests cover its logic and states; goldens exist for design-system
   components. `flutter analyze` is clean at zero infos, and the import-boundary
   check passes.
4. **Parity check** against the reference build (§6 below):
   light and dark, populated and edge states, side-by-side screenshots; motion
   compared from screen recordings.
5. **Responsive check:** widths 320/360/393/412/600 dp and text scale 1.0/1.3/2.0
   (goldens), plus the device at a larger font size. No overflow, no clipped
   text, no hidden action.
6. Performance-sensitive surfaces (lists, transitions, media) checked in profile
   mode for janky frames.
7. PROGRESS.md updated; the owner has reviewed it.

## 6. How parity is verified

| What | How |
|---|---|
| Reference screens | The Capacitor DEV APP on the I2208, signed in by the owner: `adb exec-out screencap` per state, both themes, saved under the git-ignored `mobile/.parity/<screen>/<state>-capacitor-{light,dark}.png`. |
| States the dev data cannot show | The web dev build in Chrome at the phone's exact viewport (393 × 873 CSS px, DPR 2.75: the same Chromium engine as the WebView) against `tool/parity/mock_api` fixtures; or the Capacitor live APK against the same mock (this replaces the installed DEV APP, so only with the owner's permission). |
| The Flutter side | The dev flavour on the I2208 against the dev API, or against the mock API through `adb reverse` (debug builds only allow plain HTTP to localhost). |
| Comparison | `tool/parity/compare.py` aligns the pair and produces side-by-side and difference images per state; differences beyond anti-aliasing are fixed or recorded with a reason. |
| Motion | `adb shell screenrecord --size 720x1604` of the same gesture on both apps, `ffmpeg` to frames, compare positions/opacity per frame (target: within one frame at 60 Hz). |
| Responsiveness | Goldens at 320/360/393/412/600 dp × text scale 1.0/1.3/2.0; on the device at a larger font size (changing the phone's font setting only with the owner's OK; restored afterwards). |
| Performance | Profile/release builds only; `am start -W` cold starts (interleaved runs, same data) and `tool/perf/frame_stats.py`; compared with the Capacitor perf build's published numbers (`docs/MOBILE_APP.md` §6). |

## 7. Working constraints on this machine

- **Every `flutter test`, analyzer run and build goes through `tool/capped.sh`**
  (a memory cap per command, default 1800 MB): an uncapped runaway test made
  the kernel kill the whole terminal twice on 2026-11-25 (R-22). Agents too.

- ~7 GB RAM: one heavy job at a time (Gradle build, `build_runner`, full test
  suites, the analyzer on the whole workspace); no full suites while a build
  runs; scratch databases on disk, not in `/tmp` (tmpfs).
- The Capacitor DEV APP stays installed and signed in for reference captures.
  Never `am force-stop` it within ~3 s of a launch (refresh-token replay signs it
  out).
- No Mac: iOS is kept compiling in principle but is not run (R-07).
