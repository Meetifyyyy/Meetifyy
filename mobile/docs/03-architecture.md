# Architecture

How the Flutter app is put together: packages and layers, which way
dependencies point, who owns which state, and how a user action travels to the
API and back. The full file tree is in [04-structure.md](04-structure.md).

This follows the `flutter-architecture` skill's baseline (views render state and
forward intent; presentation logic owns UI state; repositories are the source of
truth for domain data; services wrap external systems; use cases only where
logic is shared or complex) with Riverpod as the one container for both
dependency injection and state.

---

## 1. Shape

```
┌───────────────────────────────────────────────────────────────────────────┐
│ app/ (Flutter application, package `meetifyy`)                            │
│                                                                           │
│  bootstrap/ ─► app/ (MaterialApp.router, router, shell, transitions)     │
│                    │                                                      │
│   features/<f>/presentation  (screens, widgets, sheets)                   │
│        │ watch/read                                                       │
│   features/<f>/application   (Riverpod notifiers: UI + feature state)     │
│        │ call                                                             │
│   features/<f>/data          (repositories: cache policy, mapping, sync)  │
│        │ use                                                              │
│   core/  (session, storage/db, network, realtime, query toolkit, media,   │
│           push, deep links, theme, system UI, monitoring, platform)       │
│   shared/ (domain widgets and state used by ≥ 2 features)                 │
└──────────┬──────────────────────┬──────────────────────┬──────────────────┘
           │                      │                      │
┌──────────▼─────────┐ ┌──────────▼──────────┐ ┌─────────▼──────────────────┐
│ packages/          │ │ packages/           │ │ packages/meetifyy_ui       │
│ meetifyy_api       │ │ meetifyy_realtime   │ │ (Flutter design system:    │
│ (pure Dart: Dio    │ │ (pure Dart:         │ │  tokens, theme, icons,     │
│  transport,        │ │  Engine.IO/         │ │  motion, primitives,       │
│  endpoints, models)│ │  Socket.IO client)  │ │  components; no data)      │
└────────────────────┘ └─────────────────────┘ └────────────────────────────┘
```

## 2. The workspace

`mobile/pubspec.yaml` is a Dart **pub workspace** root
(`workspace: [app, packages/meetifyy_api, packages/meetifyy_realtime, packages/meetifyy_ui]`).
One resolution and one lockfile for all four; each package keeps its own
`pubspec.yaml`, tests and analysis.

| Package | Kind | May depend on | Purpose |
|---|---|---|---|
| `meetifyy_api` | pure Dart | `dio`, `freezed_annotation`, `meta`, `collection` | Everything about talking to the REST API: transport, interceptors, endpoint classes, models, errors. Testable with `dart test`, no device. The Flutter counterpart of the web's `core/api/`. |
| `meetifyy_realtime` | pure Dart | `dart:io`, `meta` | A Socket.IO v4 client (polling + WebSocket upgrade, acks, reconnect policy). Protocol only, no app knowledge. |
| `meetifyy_ui` | Flutter | `flutter`, `material_ui`, `vector_graphics` | The design system: tokens, themes, typography, icons, motion, primitives and components. Takes plain values (strings, colours, callbacks), never models. |
| `app` (`meetifyy`) | Flutter app | all three packages + plugins | Features, app infrastructure, native glue. |

## 3. Dependency rules (enforced on every `flutter test` of the app, D-073)

Checked by `packages/meetifyy_test_support/lib/conventions.dart`, run by
`app/test/workspace_rules_test.dart` and by `dart run tool/check_imports.dart`.


1. `meetifyy_api` and `meetifyy_realtime` never import Flutter or the app.
2. `meetifyy_ui` never imports `meetifyy_api`, `meetifyy_realtime` or the app.
3. `app/lib/core/` may import the packages, never `shared/` or `features/`.
4. `app/lib/shared/` may import `core/` and the packages, never `features/`.
5. A feature may import `core/`, `shared/`, the packages, and **another feature
   only through its public barrel** `features/<other>/<other>.dart`. Files under
   `features/<other>/{data,application,presentation}/` are private to it.
6. `presentation/` never imports `dio`, `drift`, `meetifyy_realtime` or a
   repository directly; it talks to `application/` providers.
7. Nothing outside `core/storage/` touches Drift tables; nothing outside
   `core/session/` touches secure storage.

## 4. A feature's anatomy

```
features/<feature>/
  <feature>.dart        public surface: the widgets/providers other features may use
  data/                 <feature>_repository.dart (+ local sources); maps API models,
                        owns cache policy and optimistic patches for its entities
  domain/               (only when needed) pure policies/value objects, e.g. unsend window
  application/          Riverpod notifiers: one per screen state or interaction
  presentation/
    screens/            one file per routed screen
    widgets/            pieces of those screens
    sheets/             bottom sheets and dialogs owned by the feature
```

Features: `auth`, `feed`, `posts`, `profile`, `communities`, `messages`,
`notifications`, `search`, `campus`, `campus_events`, `confessions`, `crew`,
`instant_match`, `settings`, and `dev_lab` (dev flavour only).

## 5. State ownership

| Kind | Example | Owner | Lifetime |
|---|---|---|---|
| Ephemeral UI | a sheet's drag offset, a text field, an animation | `StatefulWidget` / controllers in the widget | widget |
| Screen/feature state | composer draft, chat input, signup step | feature `Notifier` (auto-dispose) | screen, or `keepAlive` while needed |
| Server data | feed pages, a post, a conversation's messages | repository + `AsyncNotifier`/`family` providers through `core/query/` | cache policy (stale/cache time), invalidated by mutations and socket events |
| App state | session, theme, connectivity, unread counts, chrome visibility | `core/` notifiers | app |
| Persisted | credentials, preferences, messages, outbox, snapshots, drafts, ETags | `core/session/`, `core/storage/` | until sign-out (session-scoped) or always (device-scoped) |

Rules (from the `flutter-state-management` skill): one source of truth per
entity, derived values computed rather than copied, `ref.watch` only in `build`,
`ref.read` in callbacks, `select` to keep rebuilds narrow (the web's lesson about
the users map re-rendering every bubble).

**One entity, one cache.** A post appears in Home, Profile, a Community, Saved
and Search. Lists hold post **ids**; the post itself lives once in a
`postProvider(id)` family fed by every list fetch. A like updates one place and
every list re-renders that card. This is the Flutter form of the web's
`postCache.js` / `likeSync.js`. The same applies to users (users map),
conversations and communities.

## 6. A user action, end to end (liking a post)

```
PostActions (presentation)
  └─ onTap → ref.read(postActionsProvider(postId).notifier).toggleLike()
       PostActionsNotifier (application)
         ├─ optimistic: postCache.patch(postId, liked: true, likeCount + 1)
         ├─ serialToggle: coalesce rapid taps; one request in flight per post
         └─ PostsRepository.like(postId)            (data)
              └─ PostsApi.likePost(postId)          (meetifyy_api)
                   └─ Dio: Origin, UA, Bearer, x-session-id, retry policy
         ├─ success: keep; server count reconciles on next fetch/event
         └─ failure: roll back the patch; toast via the error mapper
  realtime: domainEvent "post liked" by someone else
       └─ RealtimeSync → postCache.patch(postId, likeCount: n)
```

Loading a screen (Home): `HomeFeedNotifier.build()` restores the saved first page
(`QuerySnapshots`, ≤ 12 posts, user-scoped, ≤ 3 days) as stale data, the first
frame shows it, then the notifier fetches page 1 and replaces it in place (no
reorder unless asked). Paging appends through `PagedNotifier`.

## 7. Session lifecycle

```
cold start
  bootstrap: bindings → error handlers → preferences warm-up → read credentials
             (secure storage, awaited) → read saved profile → theme → runApp
  first frame deferred until auth is decided (cap ~1.2 s, then show what we have)
  ├─ saved profile + refresh token → SIGNED IN immediately (local-first)
  │     when foreground: refresh (includeProfile) → profile replaces the saved one
  │     refusal (401) → sign out locally (SessionReset)  │ offline → stay signed in
  └─ nothing stored → SIGNED OUT → opening screen

login  → POST /api/auth/login → store tokens (awaited) → profile → SIGNED IN
signup → signup → GoTrue verify → sync → adopt (bearer) → store → SIGNED IN
refresh → single flight; stored before the retried request; never during the
          ~3 s after a launch's rotation (replay revokes the family)
logout / account switch / revoked → SessionReset:
          POST logout → unregister push device → close socket → clear query
          caches, ETags, session-scoped preferences, Drift session tables,
          image cache for private media, drafts → SIGNED OUT
```

Profile before session (CLAUDE.md §9b): any flow that issues a session calls
`syncProfile` first. The signup hand-over passes its own bearer explicitly and is
signed in only if `session/adopt` succeeds.

## 8. Realtime lifecycle

`RealtimeService` (in `core/realtime/`) owns one `SocketClient` per signed-in
session:

- connects when signed in and the credential is loaded; handshake `auth` is a
  function evaluated on every (re)connect (fresh token and session id);
- disconnects 30 s after the app goes to the background; reconnects and runs the
  catch-up sync on resume;
- after 15 failed attempts it stops; the next resume or `online` revives it once;
- a server-initiated disconnect is not redialled; `session:revoked` triggers one
  authenticated request whose 401 signs out;
- events are decoded into a sealed `RealtimeEvent` type and dispatched by
  `RealtimeSync` to the caches (messages, conversations, notifications, unread
  counts, presence, posts, communities, activities), mirroring
  `SocketManager.jsx` and `useGlobalSocketSync.js` handler by handler.

## 9. Caching, offline and durability

| Data | Store | Policy |
|---|---|---|
| Query results | memory (Riverpod) | stale time per resource (copied from the web's React Query options), refetch on resume except infinite lists, never retry 4xx |
| First pages (Home, conversations) | Drift `query_snapshots` (JSON) | restored before first paint; user-scoped; max age; cleared on sign-out |
| Messages | Drift `messages` | per conversation, newest N kept; catch-up after reconnect |
| Outgoing messages | Drift `outbox` | durable pending sends with client ids (idempotent), retry with backoff, survive restarts; shown as pending/failed in the chat |
| Drafts | Drift `drafts` | composer and chat drafts per target |
| ETags | Drift `etags` (hydrated into memory at boot) | per URL |
| Images | image cache (S3) | stable keys; decode at display size; private media evicted on sign-out |
| Preferences | shared_preferences | device-scoped (theme) vs session-scoped (dismissals), the web's `SESSION_SCOPED_KEYS` list |

Offline: `core/network/connectivity.dart` exposes online/offline from interface
changes plus request failures; `OfflineNotice` shows; `OfflineGuard` blocks
mutations that cannot queue (the web's `offlineGuard.js`); campus sub-screens use
the online-only wrapper.

## 10. Navigation

- `GoRouter` with the web's paths (§ [01-inventory/screens.md](01-inventory/screens.md)).
- **Guards** as redirects: public routes (opening/login/signup/forgot) bounce a
  signed-in user to `/home`; protected routes bounce a signed-out user to `/login`
  with a return intent; static routes allow both.
- **Shell (D-045):** `StatefulShellRoute.indexedStack` holds the five tab roots
  (Home, Campus, Messages, Crew, Profile), kept alive with their scroll
  positions. Every other screen is pushed on the root navigator above the shell
  and draws its own chrome (`PageChrome`), lit by its path, so transitions move
  the whole screen, nav included, as the Capacitor window snapshot does.
- **Transitions:** every pushed page declares its effect (`slide` default,
  `centre` for posts). Back plays the same effect.
- **Overlays** are routes on the root navigator (sheets, dialogs, menus, the
  media viewer), so Android back closes them first.
- **Back:** `app/router/back_handling.dart` ports `useSmartNavigation`: inner page
  → pop; root of a non-Home tab → Home; Home root → leave the app.
- **Inbound intents:** push taps and App Links are parsed by one intent parser
  (port of `core/navigation/intents.ts`), held until auth is decided, then routed
  through the guards.

## 11. Theming and system UI

- `meetifyy_ui` provides `MeetifyyThemeData` for light and dark through its own
  `MeetifyyTheme` `InheritedWidget` (not Material `ThemeData`/`ThemeExtension`,
  D-018: the Material library is deprecated in Flutter 3.50 and the design is not
  Material). Values come from `frontend/src/styles/variables.css` and are checked
  against it by a test (D-044). Widgets read tokens through `context.colors` and
  `context.text`, never literals.
- The phone dark-mode rule (full-screen surfaces pure black, cards `#202020`) is a
  token (`surfaceScreen`), as in CSS.
- `ThemeController` persists light/dark/system; the switch runs the circle reveal
  (§ motion inventory) by capturing the current frame and clipping a growing
  circle of the new theme over it.
- Edge-to-edge with transparent bars; each screen sets its bar icon brightness with
  `AnnotatedRegion`. The window themes declare the bars transparent so no frame
  shows an opaque bar (D-019 update); Dart never sets a bar colour.

## 12. Keyboard

The keyboard overlays the page (no `Scaffold`, nothing resizes). `KeyboardLift`
(design system) translates docked UI by the keyboard inset; sheets stand on it.
Forms add bottom scroll padding equal to the inset and keep the focused field
visible (`Scrollable.ensureVisible` after the frame).

**Revised (2026-11-18, R-16):** the plan was to read
`MediaQuery.viewInsetsOf(context).bottom`, which Flutter updates on every frame
of the IME animation on Android 11+. Measured by screen recording on the
I2208, a sheet on that value jumps ahead of the keyboard in the first frame
and then trails it by 1–2 frames (the inset reaches the screen through
Flutter's pipeline after the IME has already moved). The inset is therefore
**predicted**: a small native channel reports each IME animation as it starts
(from, to, duration, the interpolator sampled, start time on the monotonic
clock), and a Dart controller computes the inset for each frame's presentation
time, the Capacitor app's model (one event, the IME's own curve) with Flutter's
frame clock. It falls back to `viewInsets` when no animation is reported
(floating or hardware keyboard), and holds an animation's end until
`viewInsets` catches up. Built (D-066): `KeyboardChannel.kt`,
`core/system_ui/keyboard_motion.dart`, `KeyboardInset`/`KeyboardLift` in the
design system; the lag that puts it in step on the I2208 is 31 ms
(docs/reference/keyboard.md).

## 13. Errors and gates

- `meetifyy_api` turns every failure into a sealed `ApiFailure`
  (network, timeout, cancelled, unauthorized, http(status, code, message), decode).
- An app-level error-code hook maps codes to gates: legal acknowledgement →
  `LegalUpdateGate`; suspended/banned → `SuspensionGate`; pending deletion →
  `AccountDeletionGate`; verification required → verification modal; reauth
  required → reauth sheet.
- Gates render above the router in `MeetifyyApp.builder`, so they cover any screen.
- UI copy for errors comes from the same strings as the web (`networkErrors.js`,
  `sendFailure.js`).
- Each routed screen has its own error boundary equivalent (`RouteErrorView`), so a
  failed screen never takes the shell down; uncaught errors go to Sentry.

## 14. Performance architecture

| Concern | Approach |
|---|---|
| Startup | Minimal work before `runApp` (credentials, preferences, saved profile, snapshot); Sentry, push, socket and prefetches after the first frame; deferred first frame capped; fonts bundled; no network on the critical path for a signed-in launch. Target: beat the Capacitor app's 1.17 s process-start → content on the perf build. |
| Lists | Slivers with builders everywhere; stable keys; `RepaintBoundary` around cards with media; no `shrinkWrap` lists in scroll views. |
| Images | Decode at display size; precache the next page's first images; placeholder colour from the API. |
| Rebuilds | `select` on providers; `const` widgets; the users map keeps identities stable. |
| Heavy work | JSON decoding of large pages, image crops, story rendering and waveform extraction on isolates (`Isolate.run`) once measured as UI-thread cost. |
| Blur | `BackdropFilter` only where the web uses `backdrop-filter` and it stays visible; bounded with `ClipRect`; profiled (the web removed invisible blurs for the same reason). |
| Measurement | Profile/release builds on the I2208; `flutter run --profile` + DevTools timeline; `dumpsys gfxinfo` for frames; `am start -W` + `reportFullyDrawn` for start-up. |

## 15. Security

- Credentials only in the Keystore session vault (D-061); never in plain preferences, Drift, logs
  or Sentry. Access token reused only with > 2 min left.
- Tokens are sent only to the configured API origin (the interceptor refuses
  other hosts; R2 uploads get only their signed headers).
- Android backup excludes the credential store and the database.
- Deep-link and push payloads are parsed into the typed intent and validated;
  a URL in a payload is never opened.
- Release builds are obfuscated with symbols uploaded for Sentry (Phase 12); no
  secrets exist in the binary (only public config).
- Logging goes through one logger that strips tokens and payloads.

## 16. Flavours and configuration

| Flavour | Application id (development) | Application id (after cutover) | API | Firebase |
|---|---|---|---|---|
| `dev` | development id (D-032) | `app.meetifyy.dev` | development | meetifyy-dev |
| `prod` | — | `app.meetifyy` | production | meetifyy-prod |

Public build values come from `--dart-define-from-file=config/<flavour>.json`
(git-ignored; `config/<flavour>.example.json` committed with empty values) and are
read in exactly one place, `core/config/app_config.dart`, like the backend's
`env.ts` rule. A `playtest` build mode (release-signed, dev API) matches the
Capacitor app's closed-testing bundle.

## 17. Testing strategy

| Layer | Tool | What |
|---|---|---|
| `meetifyy_api` | `dart test` + a fake Dio adapter | headers, refresh single-flight and replay safety, ETag, idempotency, error mapping, tolerant decoding against recorded payloads |
| `meetifyy_realtime` | `dart test` + a local fake Engine.IO server; interop test against the backend e2e rig | codec, handshake, upgrade, fallback, heartbeat, reconnect, acks |
| Repositories/notifiers | `flutter_test` with provider overrides | optimistic patches and rollback, paging, cache invalidation, socket event handling |
| Widgets | widget tests | states, interactions, semantics |
| Design system | goldens at widths 320/360/393/412/600 × text scale 1.0/1.3/2.0 × light/dark | visual regression and overflow |
| Device | `integration_test` on the I2208 + the parity rig ([06-roadmap-and-workflow.md](06-roadmap-and-workflow.md) §5) | real flows, motion, performance |
