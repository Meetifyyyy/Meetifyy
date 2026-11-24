# Planned structure of `mobile/`

The complete intended file tree. Each file has one responsibility, and where it
ports existing behaviour, the web source it is built from (`← …`, paths relative
to `frontend/src/` unless they start with `android/`). Layering and dependency
rules are in [03-architecture.md](03-architecture.md) §3–4.

This is a plan, not a contract: when building reveals a better split, the file
moves, this document changes in the same step, and DECISIONS.md records why.
Generated files (`*.g.dart`, `*.freezed.dart`) are not listed.

---

## 1. Root

```
mobile/
├── README.md                     # build/run quick start, flavours, links to docs/
├── pubspec.yaml                  # pub workspace root: app + 3 packages
├── analysis_options.yaml         # shared lints: flutter_lints + strict-casts/inference/raw-types, zero infos
├── .gitignore                    # build outputs, config/*.json, google-services.json, key.properties, *.jks
├── .flutter-version              # pinned SDK version (read by scripts and docs)
├── docs/                         # this documentation; docs/reference/ holds measured screen references (D-048)
├── tool/                         # developer tooling, never shipped
│   ├── check_imports.dart        # runs meetifyy_test_support/conventions.dart: import boundaries, code rules, test conventions (also run by flutter test, D-073, D-097)
│   ├── check_text_scale.dart     # large-text sweep: the app tests at 1.3x and 2.0x, fails on any overflow (D-099)
│   ├── icons/
│   │   ├── generate_icons.mjs    # renders the web's own icon components → meetifyy_icons.g.dart (D-043); --check
│   │   └── icons-manifest.json   # generated: every icon, its web source and export
│   ├── fonts/
│   │   └── build_fonts.py        # upstream variable fonts → web-coverage subsets, verified glyph-for-glyph against public/fonts/*.woff2
│   ├── config/
│   │   └── make_config.py        # frontend .env.<environment> → app/config/<flavour>.json (public keys only; refuses to cross environments)
│   ├── parity/web_reference/     # serve, capture, native_shim, plugin_headers, mock_api: measure the shipped Capacitor bundle offline, signed in (D-048)
│   ├── parity/
│   │   ├── capture.sh            # named-state screenshots / screen recordings on the I2208 (either app)
│   │   ├── compare.py            # side-by-side + pixel diff HTML report per state
│   │   └── mock_api/             # deterministic fake API for parity states (fixtures only, no real data)
│   │       ├── server.mjs
│   │       └── fixtures/         # feed, profile, conversations, messages, notifications… JSON
│   └── perf/
│       ├── measure_startup.sh    # interleaved cold/warm starts: am start -W, Fully drawn, marks
│       └── frame_stats.sh        # dumpsys gfxinfo around scripted swipes/transitions
├── packages/
│   ├── meetifyy_api/             # §2
│   ├── meetifyy_realtime/        # §3
│   ├── meetifyy_test_support/    # dev only: usePhone() (phone.dart), the workspace rules as checks (conventions.dart), D-073
│   └── meetifyy_ui/              # §4
└── app/                          # §5
```

## 2. `packages/meetifyy_api` (pure Dart)

```
meetifyy_api/
├── pubspec.yaml · analysis_options.yaml · build.yaml (freezed: models/**)
├── lib/
│   ├── meetifyy_api.dart                    # public exports
│   └── src/
│       ├── api_config.dart                  # base URL, native origin, user agent, timeouts
│       ├── meetifyy_api.dart                # composition: Dio + interceptors + endpoint objects (api.posts, api.messages…)
│       ├── transport/
│       │   ├── session_credentials.dart     # interface the app implements: read/save/clear access(+exp)/refresh/sessionId
│       │   ├── refresh_coordinator.dart     # single-flight refresh, deadline, includeProfile, boot-profile hand-off ← core/api/transport.js
│       │   ├── etag_store.dart              # interface + in-memory LRU ← core/api/etagCache.js
│       │   ├── api_failure.dart             # sealed failures (network/timeout/cancelled/unauthorized/http/decode)
│       │   ├── api_error_code.dart          # known server codes (legal, account status, verification, reauth…)
│       │   ├── request_flags.dart           # per-request: bearer override, idempotency key, public, timeout
│       │   ├── json_reader.dart             # tolerant typed reads with defaults and decode reports
│       │   ├── idempotency_key.dart         # UUID v4 from Random.secure + SubmissionKey (one key per submission) ← shared/lib/idempotencyKey.js
│       │   ├── paths.dart                   # public/bearer path policy ← core/api/paths.js
│       │   └── interceptors/
│       │       ├── native_identity_interceptor.dart  # Origin: https://localhost, User-Agent, Accept
│       │       ├── auth_interceptor.dart             # Bearer + x-session-id; 401 → refresh → one retry
│       │       ├── etag_interceptor.dart             # If-None-Match / 304 → stored body
│       │       ├── idempotency_interceptor.dart      # Idempotency-Key on every flagged create; an explicit key implies the flag
│       │       ├── error_interceptor.dart            # response → ApiFailure + error-code callback
│       │       └── retry_interceptor.dart            # GET only, never 4xx, bounded backoff
│       ├── endpoints/                       # one class per module, methods named as in core/api/endpoints.js
│       │   ├── auth_api.dart                # login, signup(+resend), checks, sync, session, adopt, refresh, logout, reset request, change password, events, request-college
│       │   ├── supabase_auth_api.dart       # GoTrue POST /auth/v1/verify (signup OTP)
│       │   ├── sessions_api.dart            # devices: list, revoke, revoke others
│       │   ├── account_api.dart             # email OTP/verify, reauth, deletion + recovery
│       │   ├── verification_api.dart        # status, live-request, capture
│       │   ├── suspension_api.dart          # status, appeal
│       │   ├── legal_api.dart               # documents, versions, consent, history
│       │   ├── app_api.dart                 # /api/app/version, /api/app-events, /health
│       │   ├── posts_api.dart               # feed, user posts, CRUD, like, vote, bookmarks, comments
│       │   ├── share_api.dart               # public post, story image URL, link preview
│       │   ├── users_api.dart               # profiles, lists, follow, me, settings, blocks, blocked contacts, prompt snooze
│       │   ├── follow_requests_api.dart
│       │   ├── communities_api.dart
│       │   ├── activities_api.dart
│       │   ├── messages_api.dart            # unified /api/messages
│       │   ├── dm_api.dart
│       │   ├── group_chats_api.dart         # + /api/group-invites
│       │   ├── instant_match_api.dart
│       │   ├── media_api.dart               # presigned-url, direct upload, confirm, discard, multipart, signed-urls, defaults
│       │   ├── campus_api.dart              # affiliation, academics colleges/catalog
│       │   ├── campus_events_api.dart
│       │   ├── confessions_api.dart
│       │   ├── notifications_api.dart
│       │   ├── push_api.dart
│       │   ├── search_api.dart              # search, suggestions, recent, trending hashtags
│       │   ├── reports_api.dart
│       │   └── support_api.dart
│       ├── media/                           # D-050
│       │   ├── media_refs.dart              # keys, thumbnails, Dicebear, platform default, CDN folders ← core/api/media.js, defaultAvatar.js
│       │   ├── media_signer.dart            # batch signing, URL cache, declines ← shared/utils/MediaCacheManager.js
│       │   └── media_fetcher.dart           # bytes: our /api/media/ via the API client, everything else bare
│       └── models/                          # freezed, tolerant fromJson
│           ├── common/      ids.dart (extension types), page.dart (cursor/offset pages), media_item.dart, image_placeholder.dart, link_preview.dart
│           ├── auth/        auth_result.dart, session_info.dart, device_session.dart, reauth.dart, availability.dart
│           ├── user/        user_summary.dart, user_profile.dart, current_user.dart, user_settings.dart, profile_completion.dart, gender.dart, verification_status.dart, campus_affiliation.dart, follow_status.dart, blocked_contact.dart
│           ├── post/        post.dart, comment.dart, poll.dart, feed_page.dart
│           ├── community/   community.dart, community_member.dart, community_role.dart, join_request.dart, moderator_permissions.dart, moderator_notice.dart
│           ├── activity/    activity.dart, attendee.dart, invitation.dart, invitation_status.dart, discussion_message.dart
│           ├── messaging/   conversation.dart, message.dart, attachment.dart, reaction.dart, reply_ref.dart, shared_content.dart, group_details.dart, group_permissions.dart, group_invite.dart, join_request_activity.dart, unread_summary.dart, messaging_eligibility.dart
│           ├── instant_match/ match_state.dart, queue_person.dart, match.dart
│           ├── notification/ app_notification.dart, notification_type.dart, follow_request.dart
│           ├── campus/      college.dart, academic_catalog.dart, campus_event.dart, directory_entry.dart
│           ├── confession/  confession.dart, confession_profile.dart, confession_reaction.dart
│           ├── search/      search_results.dart, search_suggestion.dart, trending_hashtag.dart
│           ├── legal/       legal_document.dart, consent_state.dart
│           ├── support/     help_centre.dart, support_request.dart, support_meta.dart
│           ├── push/        push_config.dart, push_preferences.dart
│           ├── media/       presigned_upload.dart, signed_urls.dart
│           └── app/         app_version_policy.dart
└── test/                                    # mirrors src/; fixtures/ holds recorded (anonymised) payloads
```

## 3. `packages/meetifyy_realtime` (pure Dart)

```
meetifyy_realtime/                  # as built (D-059): one level, the protocol is small
├── pubspec.yaml · analysis_options.yaml · dart_test.yaml (tag `interop`)
├── lib/
│   ├── meetifyy_realtime.dart
│   └── src/
│       ├── engine_packet.dart        # open/close/ping/pong/message/upgrade/noop; \x1e payload framing
│       ├── engine_socket.dart        # polling handshake + long-poll loop + POST writes (dart:io HttpClient), WebSocket
│       │                              # probe/pause/upgrade, heartbeat, maxPayload, close reasons
│       ├── socket_packet.dart        # CONNECT/DISCONNECT/EVENT/ACK/CONNECT_ERROR (text; binary refused)
│       ├── socket_client.dart        # Manager + Socket for "/": auth per connect, emit/emitWithAck(timeout), send
│       │                              # buffer, lifecycle (sealed), reconnect policy, give up, connect() revives
│       └── backoff.dart              # socket.io-client backo2
├── tool/probe.dart                   # credential-free probe of an API's realtime endpoint
└── test/  codec_test (packets, backoff), interop_test (14 scenarios against the backend's own socket.io 4.8,
           started by test/support/server.mjs: upgrade, held/refused upgrade, refusal, kick, drop + fresh auth,
           order, buffer, ack timeout, owed ack, heartbeat, give up + revive, disconnect)
```

## 4. `packages/meetifyy_ui` (design system)

```
meetifyy_ui/
├── pubspec.yaml · analysis_options.yaml
├── assets/fonts/                    # Inter + Inter Italic (variable opsz/wght), Changa (variable wght), Changa One + Italic,
│                                     # OFL licences, fonts-manifest.json (built by tool/fonts, D-035)
├── lib/
│   ├── meetifyy_ui.dart
│   └── src/
│       ├── tokens/
│       │   ├── css.dart               # CSS → Flutter conversions: box-shadow blur, blur(), rgba, linear-gradient angle, radial farthest-corner
│       │   ├── colors.dart            # MeetifyyColors light/dark ← styles/variables.css (byCssName for icons and the parity test)
│       │   ├── typography.dart        # Inter/Changa/Changa One styles (wght + opsz), type scale, semantic styles ← styles/typography.css
│       │   ├── shape.dart             # radii (8/12/16/20/full, community 28 % / 22), shadows sm/md/lg/premium light+dark, gradients
│       │   ├── motion.dart            # fast/normal/slow, slide, centre, sheet in/out, spring, chrome, theme reveal, keyboard, splash
│       │   └── layout.dart            # bottom nav 52, breakpoints, WindowSize, Space scale
│       ├── theme/
│       │   ├── meetifyy_theme.dart    # MeetifyyThemeData light/dark + MeetifyyTheme (InheritedWidget; base text + icon colour)
│       │   ├── theme_x.dart           # context.colors / context.text / context.windowSize
│       │   └── system_overlay.dart    # transparent-bar SystemUiOverlayStyle presets (icons on light / on dark)
│       ├── icons/
│       │   ├── icon_path_data.dart    # paths, viewBox, stroke/fill, default stroke width
│       │   ├── meetifyy_icon.dart     # widget + CustomPainter (colour, size, strokeWidth)
│       │   └── meetifyy_icons.g.dart  # generated by tool/icons
│       ├── motion/
│       │   ├── gesture_spring.dart    # ← shared/lib/gestureSpring.js
│       │   ├── flip.dart              # FLIP helper (composer expand, sheet keyboard rise) ← useExpandFlip.js, keyboardSheetRise.js
│       │   └── reduced_motion.dart
│       ├── primitives/
│       │   ├── pressable.dart         # :active feedback, no ripple
│       │   ├── glass.dart             # backdrop-blur surface (bounded)
│       │   ├── keyboard_lift.dart     # translate by the IME inset
│       │   ├── scroll_edge.dart       # ← ui/HeaderScrollEdge
│       │   ├── page_background.dart   # ← ui/Background.jsx, --page-gradient
│       │   ├── ambient_blobs.dart     # opening/auth backgrounds
│       │   ├── smooth_height.dart     # ← useSmoothHeight.js
│       │   └── skeleton.dart          # ← skeletons/Skeleton.jsx
│       └── components/
│           ├── buttons/       action_button.dart (built: `.action-btn` primary/secondary/danger), icon_circle_button.dart, link_text.dart, button_spinner.dart
│           ├── glass/         glass_surface.dart (built: every glass recipe — tones neutral/primary/translucent/danger and the menu slab — and GlassPainter with its shade cache, D-070, D-072)   # ← ui/GlassPill
│           ├── action_dot.dart · count_badge.dart · calendar_tile.dart (← ui/CalendarIcon)
│           ├── page_header.dart                   # ← layout/PageHeader.jsx
│           ├── collapsing_header.dart             # ← CollapsingHeader, useCollapsingHeader.js (built in P5 with Profile, D-076)
│           ├── tabs/          tab_strip.dart, swipe_tab_view.dart   # ← communities/hooks/useTabSwipe.js
│           ├── sheet/         drag_sheet.dart (built: route, frame, handle, skirt, backdrop), sheet_drag_gesture.dart (built: recognizer + SheetDragDetector, D-074),
│           │                  confirm_sheet.dart (built ← modals/ConfirmModal.jsx; a confirm is a DragSheet, D-063)   # ← DragSheet
│           ├── menu/          popover_menu.dart (built: route, placement, glass, items, anchor)           # ← ui/Menu
│           ├── inputs/        text_input.dart, password_input.dart, otp_code_input.dart, search_input.dart, select_input.dart, char_counter.dart
│           ├── toast/         toast.dart (built: ToastController, ToastHost, ToastClearanceRegion; D-068, D-069)   # ← utils/toast.js, .custom-toast
│           ├── feedback/      spinner.dart (built: .spinner), pull_to_refresh.dart (built: PullToRefresh, RefreshRing; D-075), offline_banner.dart
│           ├── states/        state_views.dart (built: Empty/Error/Offline/OfflineScreen/NotFound, D-077), critical_error_view.dart, placeholder_screen.dart
│           ├── media/         image_placeholder.dart, cover_frame.dart, blurred_cover.dart
│           ├── avatar/        avatar_frame.dart, default_avatar_glyph.dart
│           └── list/          list_row.dart, settings_row.dart, section_heading.dart, hairline.dart
└── test/  tokens/ (css_parity_test: every colour, size, radius and leading vs variables.css; typography_test: axes with
           the real bundled Inter), icons/ (all icons paint, stroke override, Campus gap, Crew CSS overrides, semantics),
           widget tests + goldens/ (widths × text scales × themes)
```

## 5. `app/` (the application)

### 5.1 Project files, assets, native

```
app/
├── pubspec.yaml · analysis_options.yaml · build.yaml (freezed + drift)
├── config/
│   ├── dev.example.json          # public keys with empty values (committed)
│   ├── playtest.example.json
│   └── prod.example.json         # real <flavour>.json files are git-ignored (tool/config/make_config.py writes them)
├── assets/                       # (fonts live in packages/meetifyy_ui)
│   ├── images/                   # auth_bg, auth_proof_cards, campus_hero, chai_collab, createactivitybackgroundcharacter,
│   │                             # default_avatar, instant_match_mascot, mascot, meetify_logo (.webp), logo-mark, thumbs_up_3d (.png)
│   └── vectors/                  # wordmark light/dark, Instant Match art, campus/event 3D icons (compiled to .vec)
├── android/
│   ├── gradle.properties         # heap sized for this machine (D-039); development id and label (D-032)
│   ├── app/build.gradle.kts      # flavours dev/playtest/prod (D-040), ids, release signing from local/keystore/release.properties, splash library
│   └── app/src/
│       ├── main/AndroidManifest.xml          # permissions, portrait, App Links, FCM defaults, Instagram <queries>  ← android/app/src/main/AndroidManifest.xml
│       ├── main/kotlin/app/meetifyy/
│       │   ├── MainActivity.kt               # FlutterActivity: launch theme, splash held to first Flutter frame (D-038), channels
│       │   ├── SplashExit.kt                 # logo-then-background exit ← MainActivity.java SPLASH_* constants
│       │   ├── SystemUiTheme.kt              # saved theme → launch theme, system night mode at onStop ← SystemUiHelper.java (D-037)
│       │   ├── SystemUiChannel.kt            # app.meetifyy/system_ui: get/setThemeMode
│       │   ├── InstagramStoriesChannel.kt    # ← InstagramStoriesPlugin.java (P12)
│       │   └── LegacySessionImporter.kt      # one-time import of Capacitor credentials (Q-02, P12)
│       ├── main/res/                         # ic_stat_notify, launcher icons, splash logo, colors (+night), Launch/Normal
│       │                                     # themes (values, v29, v33), xml/backup_rules, data_extraction_rules
│       ├── dev/ · playtest/ · prod/          # google-services.json per flavour (git-ignored)
│       └── debug/                            # AndroidManifest.xml + res/xml/network_security_config_debug.xml:
│                                             # cleartext to localhost only, for the parity rig's mock API
├── ios/                          # generated; not verified (no Mac)
├── test/                         # mirrors lib/
└── integration_test/             # device flows: launch, login, feed, chat send, push tap, deep link
```

### 5.2 `lib/` top level

```
lib/
├── main.dart                     # reads the flavour, calls bootstrap()
├── bootstrap/
│   └── bootstrap.dart            # ordered start-up (architecture §7), error zones, runApp  ← mobile/main.jsx
├── app/
│   ├── meetifyy_app.dart         # WidgetsApp.router, themes, builder: text-scale policy, theme reveal host, gates, toasts, island, viewer host
│   ├── update_gate.dart          # "Time to update" wall + "new version" banner over the whole app ← mobile/UpdateGate.jsx (D-054)
│   ├── app_lifecycle.dart        # foreground/background → socket timer, refetch, version check  ← mobile/backgroundSocket.js
│   ├── text_scale_policy.dart    # clamp of the system TextScaler (05-design-system §7)
│   ├── router/
│   │   ├── app_router.dart       # GoRouter: all routes ← App.jsx
│   │   ├── routes.dart           # typed path builders + param parsing
│   │   ├── route_guards.dart     # public/protected/static redirects ← PublicRoute/ProtectedRoute/StaticRoute
│   │   ├── back_handling.dart    # overlays → page → tab root → exit ← useSmartNavigation.js, nativeBackButton.js
│   │   ├── route_error_view.dart # per-route error boundary ← ui/RouteErrorScreen.jsx
│   │   └── transitions/
│   │       ├── meetifyy_page.dart        # Page factory by effect
│   │       ├── slide_transition.dart     # ← shared/lib/navigation/slideTransition.js, SlidePageEffect.java
│   │       └── centre_transition.dart    # ← centreTransition.js, CentrePageEffect.java
│   └── shell/
│       ├── app_shell.dart        # StatefulShellRoute scaffold ← layout/DashboardLayoutWrapper.jsx
│       ├── app_header.dart       # ← layout/Header.jsx
│       ├── app_drawer.dart       # ← Header.jsx (mobile drawer)
│       ├── drawer_communities.dart # ← layout/CommunitiesBox.jsx
│       ├── bottom_nav.dart       # ← layout/BottomNav.jsx, NavIcon.jsx
│       ├── nav_icon.dart         # two-layer outline/solid crossfade ← NavIcon.jsx (glyphs generated from CampusIcon/CrewIcon/MessageIcon)
│       ├── app_drawer.dart       # the drawer, inside the shell's page (D-051) ← layout/Header.jsx mobileDrawer
│       ├── (chrome controller: shared/chrome/chrome_controller.dart, D-051) ← shared/hooks/useAutoHideChrome.js
│       └── tab_prefetch.dart     # ← layout/tabPrefetch.js
├── core/        # §5.3
├── shared/      # §5.4
└── features/    # §5.5
```

### 5.3 `lib/core/`

```
core/
├── config/   app_config.dart (the only reader of build defines), flavor.dart
├── feedback/ toasts.dart                    # built: toastsProvider, the app's ToastController (D-068)
├── providers.dart                          # infrastructure providers: api, realtime, db, prefs, secure storage
├── session/
│   ├── session_vault.dart                  # built (D-061): launch snapshot + slots over app.meetifyy/session (background
│   │                                        # task queue) → android/…/SessionVault.kt, SessionChannel.kt (Keystore AES-GCM)
│   ├── session_store.dart                  # built: SessionStore (implements meetifyy_api SessionCredentials) on the vault,
│   │                                        # seeded from the launch snapshot ← platform/capacitor/secureStorage.js, sessionSource.js
│   ├── session_controller.dart             # AuthState + login/logout/adopt/boot ← shared/context/AuthContext.jsx
│   ├── current_user.dart                   # current user + saved profile
│   ├── session_reset.dart                  # ← resetClientStateForNewUser, shared/lib/clearCachedData.js, signOutFlow.js
│   ├── foreground_gate.dart                # no rotation while not visible ← whenForeground
│   ├── legacy_session_import.dart          # Dart side of LegacySessionImporter.kt (Q-02)
│   └── redirect_intent.dart                # ← shared/utils/redirectIntent.js
├── storage/
│   ├── preferences.dart                    # typed keys, session-scoped list ← platform/capacitor/storage.js
│   ├── storage_maintenance.dart            # ← shared/lib/storageMaintenance.js
│   └── database/
│       ├── app_database.dart               # Drift DB, schema version, migrations
│       ├── tables/  messages.dart, outbox.dart, query_snapshots.dart, drafts.dart, etags.dart
│       └── daos/    messages_dao.dart, outbox_dao.dart, snapshots_dao.dart, drafts_dao.dart, etags_dao.dart
├── lifecycle/
│   ├── first_frame_gate.dart               # deferFirstFrame until the first screen's essentials (cap 900 ms) ← mobile/launchReadiness.js (D-055)
│   ├── launch_marks.dart                   # Timeline marks, reportFullyDrawn, MEETIFYY_PERF print ← mobile/launchPerfLog.js
│   ├── frame_report.dart                   # MEETIFYY_PERF: frame bursts with build/raster times and slow frames
│   └── app_idle.dart                       # first idle moment after launch ← requestIdleCallback uses
├── network/
│   ├── api_provider.dart                   # builds MeetifyyApi ← shared/api/apiClient.js
│   ├── api_error_hooks.dart                # codes → gates ← shared/lib/legalConsent.js, accountStatusCorrection.js
│   ├── connectivity.dart                   # onlineProvider, reconnectEpochProvider ← shared/lib/networkStatus.js, platform/capacitor/network.js (D-057)
│   ├── offline_guard.dart                  # built (D-078) ← shared/lib/offlineGuard.js
│   └── error_messages.dart                 # ← shared/utils/networkErrors.js
├── realtime/
│   ├── realtime_service.dart               # built (D-060): socket per user, fresh-token auth, background release, revive,
│   │                                        # session:revoked ← shared/stores/useGlobalSocketStore.js, mobile/backgroundSocket.js
│   └── presence.dart                       # ← shared/utils/presence.js, usePresenceVisibility.js
│   (no central realtime_sync: each feature's application layer subscribes to the events it owns, D-060;
│    SocketManager.jsx and useGlobalSocketSync.js are ported handler by handler into those features)
├── query/                                # built (D-078, docs/reference/query.md)
│   ├── query_retry.dart                    # the root container's retry ← main.jsx retry/retryDelay
│   ├── cache_policy.dart                   # CachePolicy, ref.usePolicy, querySignalsProvider (resume, reconnect)
│   ├── paged_notifier.dart                 # infinite lists (cursor/offset) ← useInfiniteQuery
│   ├── entity_cache.dart                   # EntityNotifier: id → entity families (posts, users, conversations, communities)
│   ├── optimistic.dart                     # patch + rollback
│   ├── serial_toggle.dart                  # ← shared/utils/serialToggle.js, useToggleMutation.js
│   ├── guarded_mutation.dart               # P4 ← useGuardedMutation.js, mutationRegistry.js
│   └── query_snapshots.dart                # P4 (Drift) ← mobile/querySnapshots.js, feedSnapshot.js
├── media/
│   ├── media_image.dart                    # S3 (D-050): MediaLoader source chains + MediaImage keyed by reference
│   ├── media_disk_cache.dart               # bytes by media key, LRU 200 MB, conversation purge
│   ├── media_providers.dart                # signer/loader wiring, account-change clean-up
│   ├── signed_media.dart                   # ← shared/hooks/useSignedMediaSrc.js
│   ├── media_pipeline.dart                 # ← shared/utils/mediaPipeline.js
│   ├── image_compressor.dart · video_poster.dart (← generatedPoster.js, posterCheck.js) · upload_task.dart
│   ├── media_limits.dart                   # ← shared/constants/mediaLimits.js
│   ├── draft_media_cache.dart              # ← shared/utils/draftImageCache.js
│   ├── video_pool.dart                     # ← feedVideoRegistry.js, playbackPriority.js
│   ├── audio_playback.dart                 # single active voice player
│   └── voice_recorder.dart                 # ← messages/hooks/useVoiceRecorder.js (recording half)
├── push/
│   ├── push_service.dart                   # ← platform/capacitor/push.js, shared/push/pushRegistration.js, PushSync.jsx
│   ├── notification_channels.dart          # messages/social/activity/community
│   └── push_routing.dart                   # ← shared/push/intentPath.js
├── links/
│   ├── intents.dart                        # ← core/navigation/intents.ts
│   ├── intent_router.dart                  # ← mobile/navigation/intentToRoute.js, DeepLinkNavigator.jsx
│   ├── deep_link_service.dart              # ← platform/capacitor/deepLinks.js
│   └── in_app_links.dart                   # ← shared/utils/inAppLink.js, postLinks.js, conversationUrl.js
├── platform/
│   ├── permissions.dart · app_info.dart (← appInfo.js) · url_opener.dart (← OpenLegalOnWebsite.jsx)
│   ├── share_service.dart                  # system share + clipboard
│   └── instagram_stories.dart              # ← platform/capacitor/instagramStories.js
├── theme/
│   ├── theme_controller.dart               # ← shared/context/ThemeContext.jsx, core/theme/resolveTheme.js
│   └── theme_reveal.dart                   # snapshot, then switch, then a shader-drawn growing hole (D-056; app/shaders/theme_reveal.frag) ← shared/theme/themeTransition.js, ThemeRevealPlugin.java
├── system_ui/
│   ├── system_bars.dart                    # ← mobile/installSystemBars.js, shared/hooks/useSystemBars.js
│   ├── keyboard.dart                       # ← useKeyboardInset.js, useKeyboardRoom.js, keyboardFocus.js
│   └── orientation.dart                    # portrait lock; fullscreen immersive ← mediaFullscreen.js
├── version/    version_policy.dart (← core/version/compareVersions.js), version_gate.dart (← mobile/UpdateGate.jsx: check, 5 min resume re-check, store link)
├── monitoring/  sentry_setup.dart (← platform/capacitor/sentryBoot.js, shared/lib/sentryOptions.js), scrubber.dart (← sentryScrub.js), app_logger.dart
└── utils/       time_format.dart, text_limit.dart, slugify.dart, url_sanitize.dart, email_validation.dart,
                 date_validation.dart, debouncer.dart, public_origin.dart, body_text.dart, hashtags.dart   ← shared/utils/*
```

### 5.4 `lib/shared/` (domain widgets used by ≥ 2 features)

```
shared/
├── users/      users_map.dart (← useUsersMap.jsx), user_avatar.dart (← avatar/Avatar.jsx), avatar_image.dart (← dicebear.js,
│               generateAvatarImage.js, defaultAvatar.js), presence_dot.dart, verified_badge.dart, college_rep_badge.dart
│               (← badges/CollegeRepresentativeBadge.jsx), follow_button.dart (← ui/FollowButton.jsx), follow_controller.dart
│               (← useFollowMutation.js, useFollowState.js, followState.js), unfollow_dialog.dart, block_user_dialog.dart,
│               user_list_sheet.dart (← modals/UserListModal.jsx), user_row.dart
├── richtext/   rich_text_view.dart (← mentions/RichText.jsx), text_entity_parser.dart (← hashtags.js, postLinks.js),
│               mention_controller.dart · mention_input.dart (← MentionInput.jsx) · mention_suggestions.dart
│               (← MentionDropdown.jsx, useMentionSuggestions.js), safe_html_view.dart (← richtext/SafeHtml.jsx)
├── media/      network_media_image.dart, image_reveal.dart (← imageReveal.js), media_thumb.dart (← media/MediaThumb.jsx),
│               media_cropper.dart (← media/MediaCropper.jsx, cropImageUtils.js), image_search_sheet.dart (← ImageSearchModal.jsx)
│   └── viewer/ media_viewer_route.dart (← MediaViewerHost.jsx, MediaViewerContext.jsx), media_viewer.dart (← MediaViewer.jsx),
│               image_viewer.dart (← ImageViewer.jsx), video_viewer.dart (← VideoViewer.jsx), viewer_gestures.dart,
│               viewer_motion.dart (← viewerMotion.js), viewer_focus.dart (← useViewerFocus.js)
├── share/      share_sheet.dart (← share/ShareSheet.jsx), share_targets.dart (← ShareTargets.jsx), share_payload.dart
│               (← lib/share/sharePayload.js), share_content.dart (← content.js), share_target_list.dart (← shareTargets.js)
│   └── story/  story_model.dart, story_renderer.dart, story_images.dart (← lib/share/story/*), instagram_story_panel.dart
│               (← mobile/share/InstagramStoryPanel.jsx, useInstagramStory.js)
├── report/     report_sheet.dart (← ReportModal), report_reasons.dart (← report-constants.js), report_controller.dart
├── invite/     invite_friends_sheet.dart (← InviteFriendsModal.jsx), invitable_people.dart (← useInvitablePeople.js)
├── account/    reauth_sheet.dart (← AccountEmail/ReauthModal.jsx, withReauth.js), personal_email_form.dart, otp_dialog.dart
├── gates/      gate_host.dart, legal_update_gate.dart, suspension_gate.dart, account_deletion_gate.dart,
│               verification_gate.dart, verification_sheet.dart, verified_welcome.dart, profile_completion_sheet.dart,
│               sign_out_overlay.dart, offline_notice.dart              ← the components of the same names
├── island/     island_controller.dart (← islandStore.js), notification_island.dart (← NotificationIsland.jsx)
├── emoji/      emoji_picker_sheet.dart (← ui/LazyEmojiPicker.jsx)
├── academics/  academic_selection.dart (← AcademicSelection.jsx), academic_catalog.dart (← academicCatalog.js, useAcademicCatalog.js)
├── covers/     profile_covers.dart, activity_covers.dart, community_covers.dart, cover_style.dart, preset_media.dart
│               (← shared/lib/covers/*, constants/activityCovers.js, presetMedia.js, communities/.../coverSources.js)
├── skeletons/  post_preview_skeleton.dart, profile_preview_skeleton.dart, row_skeleton.dart
└── constants/  interests.dart, gender.dart, message_limits.dart, community_limits.dart, default_avatar.dart
```

### 5.5 `lib/features/`

Each feature has `<feature>.dart` (public surface) plus `data/`, `application/`,
`screens/`, `widgets/`, `sheets/` (and `domain/` when needed), flat (D-049; the
tree below still shows the planned `presentation/` level, read it as flat).

```
features/
├── auth/
│   ├── auth.dart
│   ├── data/        auth_repository.dart (login, signup, verify, adopt, checks, reset request)  ← AuthContext.jsx, SignupContext.jsx
│   ├── domain/      password_rules.dart (← auth/shared/passwordRules.js), signup_steps.dart (← ui/signupSteps.js)
│   ├── application/ login_controller.dart, signup_controller.dart (← SignupContext.jsx), signup_resume.dart (← signupResume.js),
│   │                availability_checker.dart (← useAvailabilityCheck.js), avatar_handoff.dart (← avatarHandoff.js),
│   │                forgot_password_controller.dart
│   └── presentation/
│       ├── screens/ app_open_screen.dart (← mobile/AppOpenScreen.jsx), login_screen.dart, signup_screen.dart (← SignupFlow.jsx),
│       │            forgot_password_screen.dart
│       ├── widgets/ auth_shell.dart (← AuthShell.jsx, Log in's layout), auth_page.dart (AuthPage, AuthProgressBar, AuthSwap:
│       │            the other auth pages, D-083), auth_back_button.dart, auth_parts.dart (AuthHeading, AuthFootLink,
│       │            AuthGhostButton, AuthStatus), auth_field.dart, auth_alert.dart,
│       │            auth_button.dart (← AuthButton.jsx), auth_palette.dart (the kit's own colours, D-048),
│       │            auth_status.dart, step_progress.dart, legal_link.dart, animated_step.dart, open_screen_motion.dart
│       │            (← openScreenMotion.js), open_screen_pager.dart
│       │   └── signup/ step_intro.dart, step_profile.dart, step_college.dart, step_password.dart, step_verify.dart,
│       │               step_photo.dart, signup_finishing.dart                              ← signup/components/Step*.jsx
│       └── sheets/  avatar_picker_sheet.dart (← AvatarPickerModal.jsx)
├── feed/
│   ├── feed.dart
│   ├── data/        feed_repository.dart (← feed/utils/feedQuery.js)
│   ├── application/ home_feed_controller.dart, saved_controller.dart, feed_scroll_memory.dart (← feedScrollMemory.js),
│   │                viewed_posts.dart (← useViewedPosts.js), feed_snapshot.dart (← mobile/feedSnapshot.js)
│   └── presentation/
│       ├── screens/ home_screen.dart (← FeedRoute.jsx, Feed.jsx, VirtualFeedList.jsx), saved_screen.dart (← SavedPage.jsx)
│       └── widgets/ home_communities_strip.dart (← communities/components/home/HomeCommunities.jsx), feed_list.dart,
│                    home_skeleton.dart, saved_skeleton.dart
├── posts/
│   ├── posts.dart                       # exports PostCard, post providers, composer entry
│   ├── data/        posts_repository.dart, post_cache.dart (← postCache.js, likeSync.js), drafts_repository.dart (← drafts.js)
│   ├── domain/      poll_view.dart (← pollView.js)
│   ├── application/ post_actions_controller.dart (← useLikePost, useSavePost, useDeletePost), poll_vote_controller.dart
│   │                (← useVotePoll), post_detail_controller.dart, comments_controller.dart (← useAddComment, useDeleteComment,
│   │                useLikeComment), composer_controller.dart (← PostComposer.jsx state, useComposerDraft.js)
│   └── presentation/
│       ├── screens/ post_detail_screen.dart (← PostDetailRoute.jsx, PostView.jsx)
│       ├── widgets/ post_card.dart (← Post.jsx), post_header.dart, post_actions.dart (← PostActions.jsx), media_grid.dart
│       │            (← MediaGrid.jsx), poll_card.dart (← PollCard.jsx), link_preview_card.dart, comment_node.dart
│       │            (← CommentNode.jsx), reply_dock.dart (← ReplyDock.jsx), post_skeleton.dart,
│       │            composer/ composer_card.dart, post_composer.dart (← PostComposer.jsx), composer_expand.dart
│       │            (← useExpandFlip.js), poll_editor.dart (← PollEditor.jsx), composer_media_strip.dart
│       └── sheets/  post_options_sheet.dart, share_post_sheet.dart (← SharePostModal.jsx)
├── profile/
│   ├── profile.dart
│   ├── data/        profile_repository.dart (← useProfile.js)
│   ├── application/ profile_controller.dart, profile_posts_controller.dart, follow_lists_controller.dart, cover_editor_controller.dart
│   └── presentation/
│       ├── screens/ profile_screen.dart (← ProfilePage.jsx)
│       ├── widgets/ profile_header.dart, profile_stats.dart, profile_chips.dart, profile_actions.dart, arrival_reveal.dart
│       │            (← ArrivalReveal.jsx), profile_skeleton.dart (← ProfilePageSkeleton.jsx), private_profile_notice.dart
│       └── sheets/  cover_editor_sheet.dart (← CoverEditorSheet.jsx), share_profile_sheet.dart
├── communities/
│   ├── communities.dart                 # exports CommunityRow, CommunityAvatar, JoinAction
│   ├── data/        communities_repository.dart (← useCommunities.js, communityCache.js, community.js)
│   ├── application/ communities_controller.dart, community_detail_controller.dart, join_controller.dart (← useJoinCommunity.js),
│   │                community_admin_controller.dart (← useCommunityActions.js), recommendations_controller.dart,
│   │                moderator_permissions.dart (← useModeratorPermissions.js), community_search_controller.dart
│   └── presentation/
│       ├── screens/ communities_screen.dart (← CommunitiesRoute.jsx), community_search_screen.dart,
│       │            community_detail_screen.dart (← CommunityDetailRoute.jsx, CommunityView.jsx)
│       ├── widgets/ community_row.dart, community_avatar.dart, join_action.dart, your_communities.dart,
│       │            explore_communities.dart, community_header.dart, community_about.dart, community_posts.dart,
│       │            community_row_skeleton.dart, communities_skeleton.dart, community_meta.dart
│       └── sheets/  create_community_sheet.dart, community_admin_sheet.dart, community_members_sheet.dart,
│                    moderator_welcome_sheet.dart, promote_moderator_sheet.dart, moderator_permission_list.dart,
│                    share_community_sheet.dart                                   ← components/modals/*, moderation/*
├── messages/
│   ├── messages.dart                    # exports shared previews, openDirectMessage
│   ├── data/        messaging_repository.dart (← endpoints messages/dm/groupChats), message_store.dart (← idbMessages.js),
│   │                outbox.dart (← outbox.js, outboxClient.js, outboxRestore.js), conversation_media_cache.dart
│   ├── domain/      unsend_window.dart, message_runs.dart, reply_preview.dart, group_membership.dart, group_settings.dart,
│   │                messaging_eligibility.dart, conversation_live_state.dart, invite_summary.dart, draft_conversation.dart
│   │                                                                           ← messages/shared/utils/*
│   ├── application/ conversations_controller.dart (← conversationList.js, useUnreadCounts.js), chat_controller.dart
│   │                (← useChatManager.js, useChatAreaState.js, messageSync.js, prefetchHistory.js), message_actions.dart
│   │                (← useMessageActions.js), group_actions.dart (← useGroupActions.js), group_invite_controller.dart
│   │                (← useGroupInvite.js, useGroupJoinActivity.js), typing_controller.dart (← useTypingIndicator.js),
│   │                voice_note_controller.dart (← useVoiceRecorder.js), conversation_media_controller.dart
│   │                (← useConversationMedia.js), open_direct_message.dart (← useOpenDirectMessage.js)
│   └── presentation/
│       ├── screens/ conversations_screen.dart (← MessagesLayout.jsx), chat_screen.dart (← ChatAreaLayout.jsx, DMChatArea.jsx,
│       │            GroupChatArea.jsx), chat_details_screen.dart (← ChatDetailsPanel.jsx), chat_gallery_screen.dart
│       │            (← ChatGalleryPage.jsx), group_settings_screen.dart, group_edit_screen.dart, group_change_owner_screen.dart,
│       │            group_join_requests_screen.dart                                  ← details/*
│       ├── widgets/ conversation_tile.dart (← DMItem.jsx, GroupItem.jsx), conversation_empty_state.dart, chat_header.dart
│       │            (← DMChatHeader.jsx, GroupChatHeader.jsx), message_list.dart (← ChatMessageList.jsx), message_bubble.dart
│       │            (← MessageBubble.jsx), swipe_to_reply.dart, reply_preview_content.dart, post_reply_preview.dart,
│       │            chat_input_bar.dart (← ChatInputArea.jsx), voice_message_player.dart (← VoiceMessagePlayer.jsx),
│       │            live_waveform.dart (← LiveWaveform.jsx), media_unavailable.dart, admin_join_request_line.dart,
│       │            typing_dots.dart, date_chip.dart, group_preview.dart (← GroupPreview.jsx), group_invite_panel.dart,
│       │            gallery_grid.dart (← galleryShared.jsx, galleryLayout.js), skeletons (conversation/messages route),
│       │   └── previews/ shared_post_preview.dart, shared_profile_preview.dart, shared_community_preview.dart,
│       │                 shared_activity_preview.dart, shared_confession_preview.dart, preview_image.dart  ← shared/previews/*
│       └── sheets/  new_message_sheet.dart, invite_sheet.dart, clear_chat_dialog.dart, mute_alerts_sheet.dart,
│                    group_preview_sheet.dart, message_context_menu.dart, conversation_context_menu.dart, forward_sheet.dart
├── notifications/
│   ├── notifications.dart               # exports NotificationBell
│   ├── data/        notifications_repository.dart (← useNotifications.js), follow_requests_repository.dart (← useFollowRequests.js)
│   ├── domain/      group_notifications.dart (← groupNotifications.js), invite_lifecycle.dart (← inviteLifecycle.js),
│   │                notification_target.dart (← shared/utils/notificationTarget.js)
│   ├── application/ notifications_controller.dart, invitations_controller.dart, follow_requests_controller.dart,
│   │                unread_count.dart, push_opt_in_controller.dart
│   └── presentation/
│       ├── screens/ notifications_screen.dart (← NotificationsRoute.jsx), follow_requests_screen.dart
│       └── widgets/ notification_tile.dart (← NotificationItem.jsx), invitation_tile.dart, invitation_list.dart,
│                    follow_requests_row.dart, notification_bell.dart, notifications_loading.dart, push_opt_in_card.dart
├── search/
│   ├── data/        search_repository.dart
│   ├── application/ global_search_controller.dart (← useGlobalSearch.js, useSearchSuggestions.js), search_results_controller.dart,
│   │                recent_searches.dart, trending_hashtags.dart (← useTrendingHashtags.js)
│   └── presentation/
│       ├── screens/ search_results_screen.dart (← SearchResultsRoute.jsx, SearchLayout.jsx)
│       └── widgets/ global_search_overlay.dart (← GlobalSearch.jsx), search_result_tiles.dart, trending_hashtags.dart,
│                    search_skeleton.dart
├── campus/
│   ├── campus.dart
│   ├── data/        campus_repository.dart (← useCampusAffiliation.js, campusAccess.js, campusCache.js)
│   ├── application/ campus_access_controller.dart, affiliation_flow_controller.dart (← useCampusAffiliationActions.js),
│   │                directory_controller.dart, campus_communities_controller.dart
│   └── presentation/
│       ├── screens/ campus_screen.dart (← CampusPage.jsx), directory_screen.dart, campus_communities_screen.dart
│       └── widgets/ campus_hero.dart, campus_banner_bars.dart, campus_3d_icon.dart, campus_skeleton.dart, college_logo.dart,
│                    affiliation/ affiliation_gate.dart, join_flow.dart, college_picker.dart, college_email_verify.dart,
│                    request_college.dart                                       ← components/affiliation/*
├── campus_events/
│   ├── data/        campus_events_repository.dart (← useCampusEvents.js)
│   ├── domain/      event_date_time.dart (← eventDateTime.js), format_event.dart (← formatEvent.js)
│   ├── application/ events_controller.dart, event_detail_controller.dart, event_form_controller.dart
│   └── presentation/
│       ├── screens/ campus_events_screen.dart, campus_event_detail_screen.dart
│       ├── widgets/ event_card.dart, event_card_view.dart, event_section.dart, event_3d_icons.dart, event_skeleton.dart,
│       │            event_date_time_fields.dart
│       └── sheets/  event_form_sheet.dart (← CampusEventForm.jsx, useKeyboardOverlayForm.js)
├── confessions/
│   ├── data/        confessions_repository.dart (← useConfessions.js, confessionHandle.js, confessionReactions.js)
│   ├── application/ confessions_controller.dart, handle_controller.dart, confession_reactions_controller.dart
│   └── presentation/
│       ├── screens/ confessions_screen.dart (← ConfessionsPage.jsx)
│       ├── widgets/ confessions_deck.dart (← ConfessionsDeck.jsx, useSwipeDeck.js), confession_card.dart, confession_reactions.dart,
│       │            rolling_count.dart, handle_mark.dart, handle_setup.dart, confession_composer.dart
│       └── sheets/  reaction_counts_sheet.dart (← ReactionCountsModal.jsx)
├── crew/
│   ├── crew.dart                        # exports CrewCard
│   ├── data/        crew_repository.dart (← useCrew.js, mapActivity.js), saved_activities.dart (← savedActivitiesStore.js)
│   ├── domain/      crew_tabs.dart (← crewTabs.js), activity_date_options.dart (← activityDateOptions.js)
│   ├── application/ crew_controller.dart, activity_detail_controller.dart, rsvp_controller.dart (← useActivityRsvp.js),
│   │                join_activity_controller.dart (← useJoinActivity.js), lifecycle_controller.dart (← useActivityLifecycle.js),
│   │                discussion_controller.dart (← useActivityDiscussion.js), create_activity_controller.dart,
│   │                crew_search_controller.dart
│   └── presentation/
│       ├── screens/ crew_screen.dart (← FindYourCrewPage.jsx), activity_detail_screen.dart, create_activity_screen.dart,
│       │            crew_search_screen.dart
│       ├── widgets/ crew_card.dart, create_activity_card.dart, instant_match_card.dart, rsvp_buttons.dart, activity_discussion.dart,
│       │            attendee_list.dart, date_time_dropdown.dart, crew_skeleton.dart, crew_card_skeleton.dart, activity_detail_skeleton.dart
│       └── sheets/  activity_joined_sheet.dart, share_activity_sheet.dart
├── instant_match/
│   ├── instant_match.dart               # exports the FAB and the sheet launcher
│   ├── data/        instant_match_repository.dart, match_socket.dart (← utils/matchSocketClient.js)
│   ├── domain/      match_constants.dart, conversation_starters.dart, activity_classifier.dart, timer_by_activity.dart, unread_rules.dart
│   ├── application/ instant_match_controller.dart (← context/InstantMatchContext.jsx), match_chat_controller.dart
│   │                (← useInstantMatchChatState.js), countdown.dart (← useCountdown.js, useMatchTimer.js), searching_now.dart,
│   │                gps_location.dart (← useGPSLocation.js)
│   └── presentation/
│       ├── widgets/ instant_match_fab.dart, instant_match_sheet.dart, steps/ (people, activity, time, details, location),
│       │            searching_view.dart, match_popup.dart, matched_panel.dart, ended_panel.dart, countdown_ring.dart,
│       │            people_list.dart, people_summary.dart, chat/ (match_chat.dart, match_chat_surface.dart),
│       │            art/ (campus_map.dart, face.dart, im_icons.dart, decor.dart), im_typography.dart
│       └── sheets/  leave_match_dialog.dart, request_match_dialog.dart
├── settings/
│   ├── data/        settings_repository.dart (settings, privacy, interests, password, sessions, blocked, verification, deletion)
│   ├── application/ settings_controller.dart, edit_profile_controller.dart, email_controller.dart, academic_controller.dart,
│   │                verification_controller.dart, devices_controller.dart, blocked_contacts_controller.dart,
│   │                push_settings_controller.dart, delete_account_controller.dart, help_hub_controller.dart,
│   │                support_request_controller.dart (← useSupportAttachments.js), settings_back.dart (← useSettingsBack.js)
│   └── presentation/
│       ├── screens/ settings_screen.dart (← SettingsRoute.jsx), panels/ edit_profile_panel.dart, email_panel.dart,
│       │            academic_panel.dart, verification_panel.dart, interests_panel.dart, blocked_contacts_panel.dart,
│       │            change_password_panel.dart, devices_panel.dart, visibility_panel.dart, notifications_panel.dart,
│       │            help_panel.dart
│       ├── widgets/ settings_section.dart, settings_skeleton.dart, deletion_scheduled_notice.dart, push_notifications_settings.dart,
│       │            verification_camera.dart (← VerificationCameraCapture.jsx, cameraAccess.js), blocked_contact_row.dart,
│       │            help/ (help_view.dart, help_actions.dart, help_footer.dart, my_requests.dart, safety_centre.dart, service_status.dart)
│       └── sheets/  support_request_sheet.dart (← SupportRequestModal.jsx), unblock_dialog.dart, delete_account_sheet.dart
└── dev_lab/                             # development debug/profile builds only (D-065; core/dev/dev_tools.dart)
    └── screens/ component_lab_screen.dart (built), parity_states_screen.dart, perf_overlay_toggle.dart
```

## 6. Where the connections are

| Connection | Defined in |
|---|---|
| Route table ↔ screens | `app/router/app_router.dart` + `routes.dart` |
| Screen ↔ state | each screen watches its feature's `application/` providers |
| State ↔ data | notifiers call their feature repository; repositories call `meetifyy_api` endpoints and Drift DAOs |
| Cross-feature entity updates | `core/query/entity_cache.dart` families (posts, users, conversations, communities) |
| Realtime → caches | `core/realtime/realtime_sync.dart` → entity caches and feature controllers |
| Push/App Links → screens | `core/links/intents.dart` → `intent_router.dart` → router |
| API errors → gates | `core/network/api_error_hooks.dart` → `shared/gates/*` controllers |
| Theme/tokens → widgets | `meetifyy_ui` theme extensions via `context.colors` / `context.text` |
| Infra singletons | `core/providers.dart` (overridden in tests) |
