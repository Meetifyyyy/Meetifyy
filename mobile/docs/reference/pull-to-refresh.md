# Pull-to-refresh and spinners (reference)

Source: `frontend/src/platform/capacitor/pull-to-refresh/` (`usePullToRefresh.js`,
`PullToRefresh.jsx`, `PullToRefresh.module.css`), `shared/components/PullToRefresh.jsx`
(the website gets a passthrough), `styles/global.css` `.spinner`.

Flutter: `packages/meetifyy_ui/lib/src/components/feedback/pull_to_refresh.dart`
(`PullToRefresh`, `PullToRefreshController`, `RefreshRing`, `PullMetrics`),
`feedback/spinner.dart` (`MeetifyySpinner`), `sheet/sheet_drag_gesture.dart`
(`SheetDragRecognizer`, `SheetDragDetector`), and for screens
`app/lib/shared/widgets/app_pull_to_refresh.dart` (`AppPullToRefresh`: online
status and the offline notice). Tests: `test/components/pull_to_refresh_test.dart` (21),
`app/test/shared/widgets/app_pull_to_refresh_test.dart` (3).

## The gesture (as the web)

| | Value |
|---|---|
| Starts | a touch at the top of the screen's list (not on a list scrolled away from its top), moving 8 px, more down than sideways |
| Gives way | sideways first (8 px), or upward first (8 px) |
| Distance | rubber band `120 · (1 − e^(−finger / 108))`: never past 120 |
| Refreshes | released at 72 px or more (about 99 px of finger) |
| While refreshing | content rests 72 px down; held at least 0.45 s; a second pull is the list's own (its overscroll stretch), never a second refresh |
| Settles | 0.32 s `cubic-bezier(0.22, 1, 0.36, 1)` (content, gap, indicator); the indicator's opacity 0.2 s linear |
| Offline | no refresh; the centred "You're offline" notice (D-069), or nothing on a screen showing saved content (`quietOffline`, the web's `data-offline-quiet`) |
| Failed reload | settles like a good one; the screen reports its own error |
| From code | `PullToRefreshController.refresh([reload])` (the Home logo): same indicator; with the gesture off it only reloads |

`surface: PullSurface.sheet` paints the gap the pull opens in the page's own
colour (Messages, Profile); `canvas` (default) shows the app background.

## The indicator

44 px box, parked 54 px above the content and moved down with it; scale
`0.6 + 0.4 · min(1, d / 40)`, opacity `min(1, d / 26)`.

The ring (`RefreshRing`, 30 px on every screen (`PullMetrics.ringSize`, owner 2026-11-26; no round backing; the post view lifts it with `ringGap`), SVG viewBox 36): track r 15, 1.75 stroke in
`--color-border`; the arc in `#00C3FF → #2E7BFF (55 %) → #5C47FA`, round caps,
drawn from twelve o'clock as `progress` goes to 1 while the dial turns up to
270°. Armed (72 px): one pulse 1 → 1.14 → 1 over 0.34 s
`cubic-bezier(0.34, 1.4, 0.5, 1)`. Refreshing: spins every 0.9 s, the arc
breathes (dash offset 86 ↔ 30, 1.5 s ease-in-out). Reduced motion: no pulse
or spin, a still two-thirds arc while refreshing; the content still follows
the finger.

## Spinner (`.spinner`)

A 2 px ring in `rgba(127,127,127,.2)` with its top quarter in the primary
colour, one turn every 0.75 s linear (it keeps turning with reduced motion,
as on the web). Size by window: 32, 28 at ≤ 768, 26 at ≤ 480 (this phone),
22 at ≤ 360. In a button: 16 px, the label's colour on white at 35 %
(`MeetifyySpinner.button`).

## Measured on the I2208 (2026-11-19, Component Lab, on-screen frame readout)

| | Frames | Build p50 / max | Raster p50 / max | Over budget |
|---|---|---|---|---|
| Slow pull, refresh, settle | 145 | 1.3 / 14.6 ms | 5.0 / 14.4 ms | 0 |
| Quick flick (400 px in 0.14 s), refresh, settle | 101 | 1.4 / 8.8 ms | 2.9 / 4.9 ms | 0 |

Screen recordings: the content follows the finger, the ring draws itself,
spins at 72 px for the reload and everything springs back.

## Winning the touch from the list (D-074)

The pull and the list under it both want a downward drag. The list joins the
gesture arena first and wins when both decide on the same touch event; on
the phone a quick flick's first event is already past the list's 8 px slop
(tests default to 18 px, so this was invisible there and the pull simply did
nothing on the device). `SheetDragDetector` makes the recognizer hear the
pointer-down before its child, so it is first in the arena and decides first;
it also passes the platform's slop on (`RawGestureDetector` does not), and
claims at three quarters of it at most. DragSheet uses the same detector.

## Deliberate differences

- The armed pulse keeps the dial's rotation. On the web the pulse animation
  replaces the inline rotation for 0.34 s, so the ring's colours jump by 270°
  and back.
- Once the pull has the touch, moving back above the start ends the pull but
  does not hand the rest of that touch to the list (the web hands it back to
  the browser's scroll). The next touch scrolls.
