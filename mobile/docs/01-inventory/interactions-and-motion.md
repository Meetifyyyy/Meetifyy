# Interactions and motion

The "feel" of the app. Each entry names the motion, its numbers where they are
short enough to quote, and the file that holds the full specification. The
codebase has ~220 `@keyframes` across its CSS modules and a handful of
framer-motion components (the notification island, the FAQ accordion). Every
duration and curve is copied from source into the design system's motion tokens
(`packages/meetifyy_ui/lib/src/tokens/motion.dart`) when the component is built.

In Flutter none of these need the screenshot tricks the WebView needed (native
picture effects, held windows, CSS variables written per event). They become
ordinary route transitions, `AnimationController`s and physics simulations on
the raster thread.

---

## 1. Navigation

| Motion | Spec | Source |
|---|---|---|
| **Slide** page open (default) | New page slides in from the right over the current one; the page beneath drifts left by **0.3** of the width and dims (black **0.14** light / **0.32** dark); a **16 px** shadow on the leading edge (alpha **0.12** / **0.32**); corners settle from radius **20**. Open **380 ms**, close **340 ms**, `cubic-bezier(0.3, 0.6, 0.2, 1)`. Close = the same motion reversed. | `shared/lib/navigation/slideTransition.js`, `android/.../SlidePageEffect.java`, `PageEffect.java` |
| **Centre** page open (posts) | The page being left grows and dissolves to reveal the new page (open); the page being closed shrinks and dissolves (close). **300 ms** each; open `cubic-bezier(0.3, 0, 0.4, 1)`, close `cubic-bezier(0.4, 0, 0.6, 1)`; the covered page is fully faded by **0.85** of the motion; scale limits in `CentrePageEffect.java` (max 2, min closing 0.5). | `shared/lib/navigation/centreTransition.js`, `CentrePageEffect.java` |
| Back from a marked entry | Plays the same effect it opened with, whether from the page's back button or Android back. A back pressed mid-motion folds into the running motion. | `shared/lib/navigation/pageTransition.js`, `mobile/nativeBackButton.js` |
| Tab switch (bottom nav) | Instant swap (no slide); scroll positions restored per tab. | `layout/BottomNav.jsx`, `feed/utils/feedScrollMemory.js` |
| Slide pages inside a chat | Details, gallery, group settings slide over the chat. | `messages/shared/hooks/useSlidePage.js` |
| Drawer | Slides from the left with a scrim; scroll locks one slide later. | `layout/Header.module.css` (`.mobileDrawer`), `Header.jsx` |

## 2. Chrome

| Motion | Spec | Source |
|---|---|---|
| Home chrome auto-hide | Scrolling down slides the header **and** the status-bar strip up together; the bottom nav hides with its own strip. `transform 0.26s cubic-bezier(0.22, 0.9, 0.3, 1)`. They come back on scroll up. The strip never fades on a delay. | `shared/hooks/useAutoHideChrome.js`, `mobile/mobile.css` (~line 146–170) |
| Collapsing cover headers | Profile and Community covers collapse into a compact header, driven by the scroll offset (scroll timelines stall flings in the WebView; in Flutter a scroll listener / `SliverPersistentHeader`). | `shared/hooks/useCollapsingHeader.js` |
| Header scroll edge | An edge appears under the header once content scrolls beneath it. | `ui/HeaderScrollEdge` |
| Theme switch | A circle of the new theme grows out of the toggle, **800 ms linear**, until it covers the screen. Pressing again mid-switch **reverses** from where it is. Status/navigation icons switch as the circle reaches them. A 50 ms press gap before the reveal starts. | `shared/theme/themeTransition.js`, `platform/capacitor/themeReveal.js`, `ThemeRevealPlugin.java` |

## 3. Sheets, dialogs, menus

| Motion | Spec | Source |
|---|---|---|
| DragSheet open/close | Slide up with `--ds-ease-in: cubic-bezier(0.32, 0.72, 0, 1)`, out with `--ds-ease-out: cubic-bezier(0.4, 0, 1, 1)`; backdrop fade. Durations in the module. | `shared/components/DragSheet/DragSheet.jsx`, `.module.css` |
| DragSheet drag-to-dismiss | Follows the finger 1:1; release past **¼ of its height** or with a downward flick closes; otherwise springs back. The release spring is seeded with the finger's smoothed velocity (stiffness **500**, critically damped by default, 240 Hz integration step). Pulled upward it rubber-bands, with a "skirt" in the sheet's colour keeping it attached to the bottom edge. Grabbing a sheet mid-spring continues from where it is. Reduced motion: no spring. | `DragSheet.jsx` (`useSheetDrag`), `shared/lib/gestureSpring.js` |
| Sheet keyboard rise | A sheet that makes room for the keyboard slides with the IME on the IME's own curve (FLIP measured around the inset change). Every keyboard surface does this. | `shared/utils/keyboardSheetRise.js` |
| Back closes overlays first | Android back closes the top sheet/menu/drawer/viewer before navigating. | `shared/components/OverlayHistoryBridge.jsx`, `shared/hooks/useOverlayBack.js` |
| Menu (popover) | Anchored, positioned to stay on screen; scale/fade in (4 keyframes). | `ui/Menu/Menu.jsx`, `useMenuPosition.js`, `Menu.module.css` |
| Confirm dialog | Fade/scale in, backdrop. | `modals/ConfirmModal.jsx` |
| Toasts | sonner enter/exit and stacking. | `mobile/main.jsx` (Toaster config) |
| Notification island | Dynamic-island style banner that expands from the top, framer-motion springs, swipe to dismiss, tap to open. | `shared/notifications/island/NotificationIsland.jsx`, `islandStore.js` |

## 4. Lists and content

| Motion | Spec | Source |
|---|---|---|
| Pull to refresh | The app's own: a surface slides down from the top edge with an indicator; the status-bar strip is held while it is on screen. Thresholds and easing in the hook. | `platform/capacitor/pull-to-refresh/usePullToRefresh.js`, `PullToRefresh.jsx`, `.module.css` (3 keyframes) |
| Composer expand | The collapsed "What's on your mind?" card expands into the full composer with a FLIP animation, compositor-only (no clip repaint, no layer churn); collapses back. | `feed/components/composer/useExpandFlip.js`, `PostComposer.module.css` |
| Skeleton shimmer/pulse | Shared skeleton animation. | `skeletons/Skeleton.jsx`, `styles/global.css` |
| Image reveal | Images fade in over their placeholder once decoded. | `shared/utils/imageReveal.js` |
| Like / reactions | Like pop and count change (Post: 4 keyframes); confession reactions with rolling counts. | `feed/components/post/Post.module.css`, `confessions/components/RollingCount.jsx`, `ConfessionReactions.module.css` |
| Confessions deck | Swipeable card deck: drag, rotate, fling to next; spring back below threshold. | `confessions/hooks/useSwipeDeck.js`, `Confessions.module.css` (10 keyframes) |
| Tab swipe | Horizontal swipe between tab panes with the indicator following. | `communities/hooks/useTabSwipe.js` |
| Profile arrival reveal | Header content reveals when the profile arrives. | `profile/components/ArrivalReveal.jsx` |
| Ambient tint | Page tint derived from an image's colour (covers). | `shared/hooks/useAmbientTint.js`, `shared/utils/ambientColor.js` |
| Video autoplay | Exactly one feed video plays at a time, chosen by visibility priority; posters until playing. | `shared/utils/feedVideoRegistry.js`, `playbackPriority.js` |
| Smooth height | Content height animates when it changes (expanders, step sheets). | `shared/hooks/useSmoothHeight.js`, `instant-match/hooks/useAnimatedHeight.js` |

## 5. Messaging

| Motion | Spec | Source |
|---|---|---|
| Swipe to reply | The bubble follows the finger 1:1 up to a limit, then stretches; a reply arrow fades in; release past the threshold sets the reply. | `MessageBubble.jsx` (line ~47, `paintSwipe`) |
| Long-press menu | Bubble lifts, menu with reactions and actions appears. | `MessageContextMenu.jsx` |
| History load | Older messages prepend without moving what is on screen (scroll anchoring). | `messages/shared/utils/scrollAnchor.js`, `ChatMessageList.jsx` (8 keyframes) |
| Jump to message | Scrolls to and highlights a message (reply tap, search). | `messages/shared/utils/messageHighlight.js` |
| Typing indicator | Animated dots. | `useTypingIndicator.js`, `ChatMessageList.module.css` |
| Send states | Pending → sent → delivered → seen; failed with retry (outbox). | `outbox.js`, `sendFailure.js` |
| Voice note | Tap to record, live waveform while recording, delete or send; playback with a scrubbable waveform and progress. | `useVoiceRecorder.js`, `LiveWaveform.jsx`, `VoiceMessagePlayer.jsx`, `ChatInputAreaStyles.module.css` |
| Input bar keyboard lift | The input bar rises with the keyboard by transform on the IME's curve. | `ChatInputArea.jsx`, `useKeyboardInset.js` |

## 6. Media viewer

| Motion | Spec | Source |
|---|---|---|
| Open/close | From the tapped thumbnail into full screen and back. | `MediaViewer/viewerMotion.js`, `MediaViewer.module.css` (9 keyframes) |
| Zoom/pan | Pinch zoom, double-tap zoom, pan within bounds, momentum. | `MediaViewer/ImageViewer.jsx` |
| Dismiss | Swipe down to dismiss with the background fading by distance. | `MediaViewer.jsx` |
| Paging | Horizontal swipe between items. | `MediaViewer.jsx` |
| Video | Custom controls, scrubbing, fullscreen; **portrait only**, including fullscreen (decision 2026-11-04). | `VideoViewer.jsx`, `platform/capacitor/mediaFullscreen.js`, `MediaFullscreenPlugin.java` |

## 7. Auth, onboarding, Instant Match

| Motion | Spec | Source |
|---|---|---|
| Opening screen entrance | Logo stage and content enter after the splash exit; photo carousel auto-advance with dots. | `mobile/openScreenMotion.js`, `AppOpenScreen.module.css` |
| Auth steps | Step transitions, field focus, errors, progress (21 keyframes). | `auth/shared/ui/authKit.module.css`, `signup/components/AnimatedStep.jsx` |
| Instant Match sheet | Steps enter from the side of travel (forward/back), animated sheet height, searching animation, match popup with countdown, art animations. | `InstantMatchSheet.jsx`, `instant-match/styles/*.css` (art 10, sheet 8, popup 7 keyframes) |

## 8. Keyboard

The keyboard **slides over** the page; the page never resizes for it. Docked UI
(chat input, reply dock, sheet footers) lifts by a transform that runs on the
IME's own duration and curve (`--kb-easing: cubic-bezier(0.2, 0, 0, 1)` default,
replaced by the IME's real curve per transition), starting in step with the
keyboard. Full-screen forms (login, signup) get extra scroll room instead of
re-centring, and the focused field is scrolled into view a frame later.
Sources: `shared/hooks/useKeyboardInset.js`, `useKeyboardRoom.js`,
`shared/utils/keyboardFocus.js`, `keyboardSheetRise.js`,
`android/.../SystemUiPlugin.java`. In Flutter, `MediaQuery.viewInsets` already
follows the IME animation frame by frame on Android 11+, so docked UI reads the
inset directly (see [03-architecture.md](../03-architecture.md) §9).

## 9. Press feedback and reduced motion

Buttons and tappable rows use `:active` feedback (scale/opacity/background) from
`styles/global.css` and their modules; there is no ripple. Reduced motion
(`prefers-reduced-motion`) removes springs and non-essential motion; the Flutter
app reads `MediaQuery.disableAnimations` / accessibility features for the same.
