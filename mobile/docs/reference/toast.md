# Toasts (reference)

Source: `frontend/src/shared/utils/toast.js` (`showToast`, the app-wide one),
`frontend/src/styles/global.css` `.custom-toast` (look, placement, motion),
`layout/BottomNav.jsx` (`data-bottom-nav-shown`),
`features/messages/shared/components/ChatInputArea.jsx` (`--toast-floor`).
`shared/components/ui/Toast.jsx` is a page-local component nothing in the app
shell uses.

Flutter: `packages/meetifyy_ui/lib/src/components/toast/toast.dart`
(`ToastController`, `ToastHost`, `ToastClearanceRegion`), `app/lib/core/feedback/toasts.dart`
(`toastsProvider`), hosted in `app/lib/app/meetifyy_app.dart` over the
navigator. Tests: `packages/meetifyy_ui/test/components/toast_test.dart` (21).

## Behaviour (as the web)

- One toast at a time. A new one replaces the one on screen at once (no exit)
  and enters from the start.
- The same text again within **1.5 s** of the last showing is ignored.
- Stays **2.5 s** by default (`duration`), then leaves; it is removed when its
  opacity transition ends.
- Types: plain (text only), success, error, warning, info (a 28 px tile with
  the type's glyph before the text). `showToast.promise` is not ported:
  nothing calls it.
- Read by screen readers as it appears (live region; the web's
  `role="alert"`).

## Positions (owner, 2026-11-19, D-069)

- **Every toast is at the bottom.**
- **Offline and copy confirmations are centred notices** (`ToastController.notice`):
  text only, as wide as the text, 2 s, like the web's "You're offline".
  Failures ("Could not copy") stay bottom error toasts.
- The web's `top` position is not offered (nothing used it).

## Measured (rig capture of the shipped bundle, I2208 metrics, 2026-11-19)

| | Shipped | Flutter |
|---|---|---|
| Bottom toast above the nav | 369 × 54 at (12, 715.83) | same (test) |
| Text after the tile | x 65, width 299, line 20.16 | x 65, width 299, line 20 (R-02) |
| Two lines, clamped | 66.31 tall | 66 (R-02) |
| Centred "You're offline", nav shown | 124.39 × 52, top 360 (52 px above the middle) | within 1 px (test) |

Card: `--color-bg-white` (dark `#262626`), 1 px `--color-border` (dark
`rgba(255,255,255,.08)`), radius 14, shadow `0 1px 2px` + `0 3px 8px`, padding
12/16 (12 on the tile side), min height 52, Inter 14.4 px / 500 / 1.4,
−0.005 em. Tile 28 px, radius 8, tinted per type and theme; glyph 16 px,
stroke 2.4 (the CSS data-URI paths).

Placement on phones: `bottom: max(safe-area + 12, toast-floor + 8)`, raised by
the bottom nav's height while it is on screen (animated with the nav's own
0.26 s slide when scrolling hides it). Large screens (> 768 px): 360 px wide,
24 px from the bottom-right corner, sliding in from the right.

Motion: opacity 0.32 s and transform 0.42 s, both
`cubic-bezier(0.22, 1, 0.36, 1)`; phones rise 24 px, centred notices grow
from 0.94. Reduced motion: opacity only, 0.2 s linear. Pointer: the card
takes presses while shown, none while leaving.

## Deliberate differences

- **Above the keyboard** (D-068). On the web the keyboard overlays the page
  and the toast stays under it, unseen. Here a bottom toast rises with the
  keyboard (by as much as a docked composer does), so it is always readable.
- Long text is ellipsised where the line runs out ("…then be cl…"); Chrome
  stopped a word earlier (R-02).

## Clearance

What the toast must clear is declared by the widget that puts it there,
with `ToastClearanceRegion`: the bottom nav (`bar: 52` while shown, 0 when
scrolled away) and a chat's composer (`floor:` its height). A region counts
only while its page is on screen (not covered by another full page; a sheet
over it keeps it).
