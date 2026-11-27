# Technology stack

Each choice below was made for this app (a parity rebuild of a social app with
real-time messaging, heavy media and a custom visual language, developed on a
7 GB-RAM machine against an existing API), not because a package is popular.
Versions are the ones researched on 2026-11-18; exact resolved versions are
pinned in `pubspec.lock` at Phase 0 and copied into the table in §10.

Status legend: **Chosen**, **Chosen, spike-gated** (a short measured spike in
the named phase confirms it before anything depends on it), **Deferred**
(considered and parked with a trigger to revisit).

---

## 1. Platform

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| SDK | **Flutter stable, latest at Phase 0** (3.50 / Dart 3.14 at the time of research), pinned in `mobile/.flutter-version` and the pubspec `environment` | FVM-managed versions | One pinned SDK under `~/.local/flutter` is enough for one developer machine; FVM adds a tool for no gain here. |
| Renderer | **Impeller** (default on Android API 29+), Skia/OpenGL fallback below | — | Default and maintained; precompiled shaders avoid first-run jank. Verify on the I2208 (Snapdragon 4 Gen 1, Vulkan). |
| Widget libraries | **`material_ui`** (the standalone Material package since Flutter 3.47) used only for behaviour primitives: text editing and selection, localizations, `MaterialApp.router`. **No stock Material look** anywhere: every surface is themed by the design system. Cupertino not used. | Pure `widgets` layer (`WidgetsApp`) with hand-built text fields | Re-implementing text selection, IME handling and autofill is a large source of bugs. Taking the primitives and theming them fully is safer. |
| Language features | Dart 3 records, patterns, sealed classes, extension types for ids | — | Exhaustive `switch` over sealed state/event types catches unhandled cases at compile time. |

## 2. Architecture and state

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| State management + DI | **Riverpod 3** (`flutter_riverpod`), manual providers, **no `riverpod_generator`** | Bloc/Cubit 9, Provider, signals, get_it + ChangeNotifier | Riverpod is both the dependency graph and the state layer (one container, overridable in tests), has `AsyncValue` for load/error/data, family providers per id (post, conversation), auto-dispose with `keepAlive` for cache lifetimes, built-in retry (configured to skip 4xx) and automatic pausing of off-screen listeners. Bloc's event classes would multiply boilerplate across ~25 features; signals' ecosystem is thin. Skipping the generator keeps `build_runner` small on a 7 GB machine. |
| Riverpod experimental features | **Not used**: offline persistence and mutations are still experimental in 3.x | — | Their APIs may change without a major version. Optimistic updates and snapshots are implemented in our own small toolkit (`core/query/`). |
| Server-state toolkit | **Own thin layer on Riverpod** (`core/query/`): stale/cache times, refetch-on-resume, paged lists, optimistic update + rollback, snapshot restore | A TanStack-Query port (`fquery`, `flutter_query`) | Those ports are small, single-maintainer projects. The behaviours the web relies on are few and well understood, and ~400 lines we own beats a dependency we can't fix. |
| Models | **`freezed`** (immutability, `copyWith`, equality, sealed unions) with **hand-written tolerant `fromJson`** through a `JsonReader` helper | `json_serializable`, `dart_mappable`, plain classes | The API is JavaScript with optional and loosely typed fields, and every old app build depends on it staying that way. Generated decoders throw on a type surprise; a tolerant reader degrades to defaults and reports. `copyWith` is needed everywhere for optimistic updates. |
| Code generation | **Only `freezed` and `drift`**, `build_runner` scoped with `generate_for` | Macros (cancelled by the Dart team in 2025) | Keeps generation fast and memory-bounded. |
| Architecture | **Feature-first app + a Dart pub workspace** with three packages: `meetifyy_api` (pure Dart), `meetifyy_realtime` (pure Dart), `meetifyy_ui` (Flutter design system) | Single package with folders; clean architecture with use-case layers everywhere | Packages make the important boundaries compile-time facts (the design system cannot import the API; the API cannot import Flutter). Use cases only where logic is shared or complex (the `flutter-architecture` skill's baseline). |

## 3. Navigation

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| Router | **`go_router`** (Flutter team; feature-complete, in maintenance mode) with `StatefulShellRoute.indexedStack` for the 5 tabs | `auto_route`, raw Navigator 2.0, `beamer` | URL-based routes match the app's existing paths 1:1 (deep links, push intents, in-app links work unchanged). Maintenance mode means stable, not abandoned. `auto_route` needs code generation. |
| Typed routes | Central `Routes` class with path builders and parameter parsing (no `go_router_builder`) | `go_router_builder` | Avoids another generator; ~30 routes are easy to type by hand and test. |
| Page transitions | **Custom `Page`s** reproducing the slide and centre motions exactly (numbers from `slideTransition.js` / `centreTransition.js`) | Platform default (predictive back / fade forwards) | Parity. Flutter draws the real outgoing and incoming pages, so no screenshot tricks are needed. |
| Overlays | Sheets, dialogs and menus are **Navigator routes**, so Android back, focus and scroll blocking come for free | A separate overlay manager (the web needed `OverlayManager` + history bridge) | Removes a whole class of back-button bugs the web had to fix by hand. |

## 4. Networking and realtime

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| HTTP client | **`dio`** with interceptors (native identity, auth + single-flight refresh, ETag, idempotency, error codes, GET-only retry), default `dart:io` adapter | `package:http` + `RetryClient`; Chopper/Retrofit (generated) | Interceptors map one-to-one onto `transport.js`'s responsibilities; cancellation and upload progress built in. |
| Native HTTP stack | **Deferred** to the Phase 12 performance pass: `native_dio_adapter` (Cronet on Android: HTTP/2, QUIC, native connection pooling) | — | Its own docs warn that switching adapters changes TLS, proxy, cookie and protocol behaviour. Adopt only with a measured gain on the I2208 and on a campus-style network. |
| Socket.IO | **Own client `meetifyy_realtime`** (Engine.IO v4 + Socket.IO v5 protocol) with **polling first, then WebSocket upgrade**. **Chosen; spike S2 passed 2026-11-18 (D-059).** | `socket_io_client` 3.1.4 (Jan 2026) | `socket_io_client` (and its forks) supports **only the WebSocket transport** outside the browser. The Capacitor app deliberately starts on long-polling because campus and public Wi-Fi proxies hang WebSocket upgrades for the full timeout. A WebSocket-only client would lose realtime on exactly those networks. The protocol is small and fully specified (handshake, `\x1e`-separated polling payloads, ping/pong, upgrade probe, acks). The spike also measures `socket_io_client` as the fallback. |
| Supabase | **No SDK.** One typed call to GoTrue `POST /auth/v1/verify` | `supabase_flutter` | The app uses Supabase for exactly one call (signup OTP). The full SDK brings realtime, storage, PostgREST and its own session persistence, which the app must not use (tokens belong to our API). |
| Connectivity | `connectivity_plus` (interface changes) + request outcomes (reachability) | `internet_connection_checker_plus` | Interface state alone lies on captive portals; failures from real requests decide "offline", as the web does. |

## 5. Persistence and security

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| Credentials | **The app's own Keystore vault** (`SessionVault.kt`: AES-256-GCM, key never leaves the Keystore; replaced `flutter_secure_storage` v11 on 2026-11-18, D-061) | `flutter_secure_storage` v11 | Measured on the I2208: the plugin's first read costs ~100 ms after Dart starts and its replies wait for the busy main thread, all before the first frame; the vault is decrypted while the engine starts. Same protection (MASVS-STORAGE); Keystore invalidation degrades to sign-out, never a crash. |
| Local database | **Drift** (SQLite) for messages, outbox, query snapshots, drafts and ETags | Isar (original unmaintained; community fork), ObjectBox, Hive CE, sqflite | Relational queries (messages per conversation ordered by time, outbox by state), transactions, typed schema migrations with tests, reactive streams. Isar's maintenance history is a risk; ObjectBox is heavier and its sync features are irrelevant. |
| Preferences | `shared_preferences` (`SharedPreferencesWithCache`) | Hive CE | Small typed settings (theme, dismissals); synchronous reads after one async warm-up. |
| Files | `path_provider` + app cache directory | — | Voice recordings, upload staging, rendered story images. |

## 6. Media

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| Network images | **Spike-gated (S3, Phase 2)** between `extended_image` and `cached_network_image_ce` | `cached_network_image` (Baseflow; its community fork reports it unmaintained for 2+ years), plain `Image.network` | Requirements: disk cache with a **stable cache key** (private media uses expiring signed URLs), decode-size limits (`cacheWidth`) so small avatars never decode 512 px originals, memory budget control, fade-in over a placeholder. The spike measures memory and scroll smoothness on the feed. |
| Video | **`video_player`** (official; ExoPlayer/Media3 on Android, hardware decode) with our own **controller pool** (2–3 controllers, one playing at a time) | `media_kit` (libmpv; reuses one player across sources but adds 10–20 MB of native libraries per ABI), `better_native_video_player` | Small, official, maintained; the feed's single-autoplay rule means few live controllers. `media_kit` is the fallback if the spike in Phase 4 shows controller re-creation jank. |
| Audio playback | **`just_audio`** (ExoPlayer) | `audioplayers` | Plays both `audio/webm` (Opus) from web users and `audio/mp4` (AAC); precise position streams for the waveform scrubber. |
| Voice recording | **`record`** (AAC-LC in `.m4a`, uploaded as `audio/mp4`), amplitude stream for the live waveform | Native MediaRecorder channel | Format accepted by the API and playable in every browser; 5-minute cap enforced client-side as today. |
| Picking | `image_picker` (Android Photo Picker) | `file_picker`, `wechat_assets_picker` | System picker, as the WebView used. |
| Image compression | `flutter_image_compress` (native) | `image` (pure Dart, slow on large photos) | Matches the web's resize/quality rules on device quickly; runs off the UI thread. |
| Video thumbnails/posters | `video_thumbnail` (or `get_thumbnail_video`, decided in Phase 4) | ffmpeg-kit (retired, huge) | Poster frame for uploads, like the web's `capturePoster`. |
| Cropping | **Custom `MediaCropper`** widget matching the web's react-easy-crop UI; the crop itself on an isolate | `image_cropper` (native uCrop UI: looks different), `crop_your_image` | Parity of the cropper UI requires our own widget. |
| Camera (selfie) | `camera` | — | Front camera preview and capture for live verification. |
| Viewer | **Custom** image/video viewer (zoom, pan, double-tap, swipe-to-dismiss, paging) on `InteractiveViewer` + our gesture code | `photo_view` | The web viewer's behaviour is bespoke (1,300 + 864 + 1,712 lines); copying its physics needs our own code. |

## 7. UI building blocks

| Area | Decision | Alternatives considered | Why |
|---|---|---|---|
| Icons | **Generated Dart icon set** from the exact SVG sources the web uses (Heroicons, Hugeicons, `shared/components/icons`), drawn by one `MeetifyyIcon` `CustomPainter` with colour and stroke-width parameters | Icon fonts (freeze stroke widths, outline conversion artefacts), `flutter_svg` with `colorFilter` (each tinted icon costs a `saveLayer`), the `heroicons`/`hugeicons` Flutter ports (different versions/paths) | Pixel-identical paths, per-icon stroke widths as the bottom nav needs, no runtime SVG parsing, cheapest rendering. |
| Illustrations | `vector_graphics` (precompiled `.vec` via `vector_graphics_compiler`) for multi-colour SVG art (wordmark, Instant Match art, 3D-style campus/event icons) | `flutter_svg` at runtime | Precompiled binaries parse faster and reduce overdraw. |
| Fonts | **Variable Inter 4.001** (opsz + wght) and **Changa 3.003**, static **Changa One**, subset from the complete Google Fonts builds to the web's coverage and verified glyph-for-glyph against the web's woff2 files; bundled in `meetifyy_ui` | `google_fonts` (runtime download), static weight instances | The web uses Inter's optical-size axis implicitly (`font-optical-sizing: auto`); only the variable font with `opsz` set per size reproduces it. See [05-design-system.md](05-design-system.md) §3 (D-035). |
| Emoji picker | `emoji_picker_flutter`, restyled to the web picker's layout | Custom grid | Mature; emoji glyphs come from the system font in both apps (Noto Color Emoji on Android). |
| HTML (help content) | `flutter_widget_from_html_core` | `flutter_html` | Lightweight renderer for the sanitised help/support HTML. |
| Rich text and mentions | Own `TextSpan` builder + custom `TextEditingController` | `flutter_mentions`, `detectable_text_field` | Parsing rules must match `RichText.jsx` / `MentionInput.jsx` exactly. |
| Visibility (autoplay, viewed tracking) | `visibility_detector` | Manual scroll math | Used by the video pool and "viewed posts". |
| Chat list | **Spike-gated (S4, Phase 6)**: `super_sliver_list` (variable-height jump-to-index) vs a reversed `CustomScrollView` | `scrollable_positioned_list` | Jumping to a replied-to message in long histories needs reliable extent estimation. |
| Animation | Flutter's own (`AnimationController`, `Tween`, physics `SpringSimulation`); no animation package | `flutter_animate`, Rive, Lottie | The web's motion is CSS/JS curves and springs, which map directly onto core APIs. **Rive and Lottie are not needed**: the app has no Rive or Lottie assets (all art is SVG/CSS). Revisit only if a designer supplies one. |

## 8. Platform integrations

| Area | Decision | Why |
|---|---|---|
| Push | `firebase_core` + `firebase_messaging`; `flutter_local_notifications` only to create the four channels | Same FCM projects and channel contract as today. |
| Deep links | `app_links` | Cold and warm links. |
| Share | `share_plus`; Instagram Stories through our own Kotlin method channel (ported from `InstagramStoriesPlugin.java`) | No package supports Instagram's story intent with `source_application`. |
| URLs | `url_launcher` | Legal and help hand-offs. |
| Permissions | `permission_handler` | Camera, microphone, location, notifications with the same "ask only when needed" rules. |
| Location | `geolocator` | Instant Match location step. |
| App info | The vault's launch read (`versionName`), D-061 | Version gate, User-Agent; `package_info_plus` removed (a main-thread round trip before the first frame). |
| Notification settings | `app_settings` | "Open settings" when notifications are blocked. |
| Error monitoring | `sentry_flutter` (initialised after the first frame is drawn, like today) with the same scrubbing rules | Needs a DSN decision (Q-04). |
| Native code | Kotlin in `app/android` only where no package fits: Instagram Stories, Capacitor credential import | Small and testable; Pigeon is used if either channel grows beyond a couple of calls. |

## 9. Quality tooling

| Area | Decision | Why |
|---|---|---|
| Lints | `flutter_lints` + strict language modes (`strict-casts`, `strict-inference`, `strict-raw-types`) + extra rules; **`flutter analyze --fatal-infos` at zero**, mirroring the backend's zero-warning policy | No `dynamic` leaks; same discipline as the backend. |
| Import boundaries and test conventions | `meetifyy_test_support/conventions.dart`, run by the app's test suite (`workspace_rules_test.dart`) and by `tool/check_imports.dart` (D-073) | Enforces [03-architecture.md](03-architecture.md) §3 and how tests set the phone, without a custom lint package; a repeated mistake becomes a rule here. |
| Tests | `flutter_test` (widget), `package:test` (pure Dart packages), golden tests with Flutter's built-in `matchesGoldenFile` and bundled fonts, `integration_test` on the device | Standard and dependency-free. |
| Mocks | `mocktail` | No code generation. |
| Localization | English only; no `gen_l10n` for now | The app is English-only today; extraction later is mechanical. Material/Cupertino localizations still installed. |

## 10. Pinned versions (filled at Phase 0)

| Component | Version | Note |
|---|---|---|
| Flutter / Dart | **3.50.1** / **3.14.0** (stable; was 3.50.0 until 2026-11-27, the suite passes on 3.50.1) | `~/.local/flutter`, sha256-verified archive; `mobile/.flutter-version` |
| Android Gradle Plugin / Gradle / Kotlin | 9.3.1 / 9.5.0 / 2.4.20 | From the Flutter 3.50 template |
| JDK | Temurin 21.0.12 | `~/.local/android/jdk21` (`flutter config --jdk-dir`) |
| Android SDK | compile/target 36, build-tools 37, NDK as Flutter requires | `~/.local/android/sdk` |
| `androidx.core:core-splashscreen` | 1.2.0 | Same as the Capacitor app |
| `flutter_lints` | ^6.0.0 | Workspace root dev dependency |
| Further packages | added per phase | Each recorded here when it enters `pubspec.lock` |

## 11. Spikes (short, measured, before dependants are built)

| ID | Phase | Question | Pass criteria |
|---|---|---|---|
| S1 | P0 | Does the toolchain build and run a profile-mode Flutter APK on the I2208 next to the Capacitor app, and does Flutter 3.50 map `fontWeight` onto a variable font's `wght` axis? | Installs under the development id beside the DEV APP, starts, renders a test frame; weight mapping measured. |
| S2 | P1 | Polling-first Socket.IO client against the dev API | Connects via polling, upgrades to WebSocket, survives a blocked upgrade (falls back to polling within the 8 s budget), auth per reconnect, acks, revive after giving up; interop test against the backend's e2e Socket.IO rig. |
| S3 | P2 | Image cache choice | Feed scroll with 50 image posts in profile mode: no janky-frame increase versus the alternative; memory stays under the budget; signed-URL keys hit the cache. |
| S4 | P6 | Chat list | Jump to a message 2,000 items back lands exactly and keeps anchoring while older pages load. |
| S5 | P4 | Video pool | Scrolling a feed of 20 videos: one plays at a time, no frame drops above the baseline, and the first frame appears in ≤ 500 ms on the dev network. |
| S6 | P12 | Cronet adapter | Measured latency/throughput gain on the I2208 justifies the behaviour change. |
