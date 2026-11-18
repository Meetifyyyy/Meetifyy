# Native and platform behaviour

What the installed app does at the Android level, from
`frontend/android/` (MainActivity, 9 local plugins/helpers), `frontend/src/mobile/`,
`frontend/src/platform/capacitor/` and `docs/MOBILE_APP.md`. For each, the
Flutter column says what replaces it. Most of the WebView workarounds simply
disappear, because Flutter draws its own frames and owns its own surface.

---

## 1. Identity and packaging

| Item | Capacitor app | Flutter app |
|---|---|---|
| Application id | `app.meetifyy` (release), `app.meetifyy.dev` (debug, label "DEV APP"), `playtest` build type = `app.meetifyy` against the dev API | Same ids at cutover. During development a separate id so both apps sit side by side (D-032). |
| Version | `versionCode 2`, `versionName "1.1"` | Continues the sequence (`2.0.0`, code ≥ 3) (D-002). |
| SDK levels | min 24, compile/target 36 | Same (min 24 is also flutter_secure_storage v11's floor). |
| Orientation | Portrait only, everywhere, including video fullscreen | `SystemChrome.setPreferredOrientations([portraitUp])` + manifest `screenOrientation="portrait"`. |
| Launcher icon | Adaptive, background `#FFFFFF` light / `#202020` night, monochrome layer | Same resources copied. |
| Permissions | INTERNET, POST_NOTIFICATIONS, CAMERA, RECORD_AUDIO, MODIFY_AUDIO_SETTINGS, ACCESS_COARSE/FINE_LOCATION; camera/mic/GPS features `required="false"`; `<queries>` for Instagram | Same set, same reasons, asked at the same moments (never at launch). |
| Backup | `allowBackup=false`; credential prefs excluded in `backup_rules.xml` and `data_extraction_rules.xml` | Same; exclude flutter_secure_storage's file and the Drift DB. |

## 2. Launch

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| Splash | Android 12 splash API, colours `#FFFFFF` / `#000000` (`values/colors.xml`, `values-night`), mark at 34% of the 1024 px webp; held as a view until the page is ready **and** the WebView has drawn it; exit animates logo then background. `icon_preferred` on v33 for killed-app restores. | `androidx.core.splashscreen` with the same colours and icon. Flutter keeps the splash until its first frame, and the first frame is deferred (`deferFirstFrame`) until auth is decided and the Home snapshot is loaded, with a cap. No blank-first-frame problem exists. |
| Launch shell theme | A blocking inline script applies the saved theme before first paint. | Theme choice read from preferences before `runApp` (sync after warm-up). |
| Warm return white flash | `ReturnCover` copies the window on pause and shows it until the WebView repaints. | Not needed: the Flutter surface keeps its last frame. Verify on device (R-15). |
| Splash on warm return (Android 12+) | Tracked per splash (`exitingSplash`) to avoid a stuck splash. | Flutter's embedding handles it; verify. |
| Lost renderer | `onRenderProcessGone` claimed; activity recreated. | Not applicable (no WebView). |
| `reportFullyDrawn` | When the first screen shows content. | Same, from the Home "painted" mark. |
| Pre-started process (Vivo) | Token renewal waits until visible (`whenForeground`). | Same rule in the session controller. |

## 3. System bars and edges

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| Bars | Transparent for the app's life; the page paints the strips under both bars (`html::before/after`) in the same frame as the DOM change. Only native calls: icon brightness, window colour, persisted colours, insets. | Edge-to-edge (`SystemUiMode.edgeToEdge`), transparent bars; each screen wraps itself in `AnnotatedRegion<SystemUiOverlayStyle>` for icon brightness. Content naturally paints under the bars. |
| Imagery under a bar | `useSystemBars({ status: 'transparent', canvas: true, … })`. | The screen draws under the bar and sets light/dark icons. |
| Strip held during gestures | Held while pull-to-refresh or the Home chrome is moving. | The header (with its status-bar background) is one widget that moves as a unit. |
| Insets | `--status-bar-inset`, `--navigation-bar-inset`, safe-area PostCSS rewrite. | `MediaQuery.paddingOf` / `viewPaddingOf`. |

## 4. Keyboard

The IME slides **over** the page; the WebView is never resized. One
`meetifyy:ime` event per transition carries height, duration and start time;
docked UI lifts by transform on the IME's curve; forms get scroll room;
`KEYBOARD_OVERLAYS_PAGE` is true only in the Android app.

Flutter: `Scaffold(resizeToAvoidBottomInset: false)` everywhere; docked UI
reads `MediaQuery.viewInsetsOf(context).bottom`, which Flutter's Android
embedding updates every frame of the IME animation (WindowInsetsAnimation) on
Android 11+, so the lift follows the keyboard exactly without a custom plugin.
Forms use scroll padding plus `Scrollable.ensureVisible` for the focused field.
On Android 10 and below the inset jumps (same as the platform there).

## 5. Back

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| Back button/gesture | `@capacitor/app` listener: close the top overlay (sheet, menu, drawer, viewer) → else close a marked page with its effect → else navigate back → at a root tab, leave the app (moved to background). | Navigator-managed overlays (sheets/dialogs/menus are routes) + `PopScope`; GoRouter for pages; root behaviour copied. `android:enableOnBackInvokedCallback="true"`. Predictive back preview: see Q-03. |
| Link press guard | Prevents long-press link previews/callouts. | Not applicable. |

## 6. Push notifications

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| Library | `@capacitor/push-notifications` (FCM) + `PushSupportPlugin` (status, open settings) | `firebase_messaging` + `flutter_local_notifications` (channel creation only) + `app_settings`/intent for notification settings |
| Channels | `messages` (high), `social`, `activity`, `community`, created at startup; default channel `social` in the manifest | Same IDs, names and importance (permanent contract). |
| Icon/colour | `ic_stat_notify` (traced Meetifyy mark), `#2563EB`, also manifest defaults | Same resource name and colour. |
| Permission | Asked only from Settings → Notifications or the opt-in card; after two denials shows "Open settings". | Same. |
| Foreground | No system banner; the open app updates over the socket. | Same (no foreground display). |
| Tap | Cold start holds the tap; `DeepLinkNavigator` routes it once the router mounts, through auth guards. | `getInitialMessage` / `onMessageOpenedApp` → intent parser → router after auth decided. |
| Token lifecycle | Register on enable/launch, `PUT /api/push/devices`; unregister on sign-out. | Same; also on token refresh. |
| Build without Firebase config | Push reported unavailable; Settings says so. | Same. |

## 7. Deep links and sharing

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| App Links | `https://<site host>` with `/post/`, `/profile/`, `/communities/`, `/crew/`, `/inbox/`, `/messages/`, `/g/` (host per build type via `appLinkHost`) | Same intent filters (manifest placeholder), `app_links` package; links routed after auth. Verification (assetlinks.json) is a server/owner task, as today. |
| Share out | ShareSheet: in-app targets (send to chat), copy link, system share, Instagram Story | Same sheet; `share_plus` for the system share; `Clipboard`. |
| Instagram Story | `InstagramStoriesPlugin.java`: renders the story image (`shared/lib/share/story/renderer.js`, canvas) and fires Instagram's intent with `source_application` = Facebook App ID | Port the plugin to Kotlin behind a method channel; render the story image with Flutter's `PictureRecorder`. |
| Link-out | Legal pages and "Browse all help" open the website in the browser | `url_launcher` (external application). |

## 8. Device capabilities

| Capability | Capacitor app | Flutter app |
|---|---|---|
| Secure storage | `@aparajita/capacitor-secure-storage` (AES-GCM, Keystore key; file `WSSecureStorageSharedPreferences.xml`) | `flutter_secure_storage` (custom cipher with Keystore). One-time import of the old credentials on first launch after the update (Q-02). |
| Key-value storage | `localStorage` (session-scoped keys cleared on exit) | `shared_preferences` (`SharedPreferencesWithCache`) with the same session-scoped key list. |
| Message store / outbox | IndexedDB (`idbMessages.js`, `outbox.js`) | Drift (SQLite). |
| Camera (live selfie) | `getUserMedia` inside the WebView | `camera` package (front camera preview + capture). |
| Microphone (voice notes) | `MediaRecorder` (webm/opus) | `record` (AAC-LC, m4a). |
| Location (Instant Match) | `navigator.geolocation` | `geolocator`. |
| Photo/video picking | `<input type=file>` → Android picker | `image_picker` (Android Photo Picker). |
| Network status | `@capacitor/network` | `connectivity_plus` + request failures. |
| App info | `platform/capacitor/appInfo.js` | `package_info_plus`. |
| Media fullscreen | `MediaFullscreenPlugin` (immersive mode, portrait) | `SystemChrome.setEnabledSystemUIMode(immersiveSticky)` in the viewer. |
| Native image fetch | `nativeImageFetch.js` (bypass WebView limits) | Not needed. |
| Theme reveal | `ThemeRevealPlugin` (native screenshot + growing hole) | Pure Flutter (capture the last frame, clip a growing circle). |
| Page transitions | `PageTransitionPlugin`, `SlidePageEffect`, `CentrePageEffect` (picture-based) | Pure Flutter route transitions. |

## 9. Lifecycle

| Behaviour | Capacitor app | Flutter app |
|---|---|---|
| Resume refetch | `refetchOnWindowFocus` on, except infinite lists (pull-to-refresh + socket instead) | Same policy in the query toolkit. |
| Background socket | Disconnect after 30 s hidden; reconnect and re-sync on return | Same timer in `realtime_service.dart`. |
| Version + legal checks | At cold start and on resume | Same (with a throttle; the web's "every resume" is noted as an open perf item). |
| Offline launch | Cached account and saved feed shown; actions guarded | Same. |

## 10. Known Capacitor bugs (do not carry over)

- **K-01** A system font-size change while the app is open recreates the activity
  (`fontScale` is not in `configChanges`), and the opening screen then stays
  **black** forever: `AppOpenScreen` sits at `opacity: 0` waiting for a
  splash-exit signal that a recreated activity never sends. Found 2026-11-18 on
  the I2208 at font scale 1.3 (screenshots in the session; recovered with a
  force-stop of the signed-out app). Flutter handles font-scale changes as a
  `MediaQuery` update without recreating the activity.
- Others are recorded in `docs/MOBILE_APP.md` §6 (open items) and
  [RISKS_AND_ISSUES.md](../RISKS_AND_ISSUES.md).
