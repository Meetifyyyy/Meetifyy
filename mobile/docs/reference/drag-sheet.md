# DragSheet and ConfirmModal (reference)

Source: `frontend/src/shared/components/DragSheet/DragSheet.jsx` (the sheet,
its drag gesture `useSheetDrag`), `DragSheet.module.css`, `global.css`
(`.sheet-handle`, `.action-btn`), `shared/lib/gestureSpring.js`,
`shared/components/modals/ConfirmModal.{jsx,module.css}`.

Flutter: `packages/meetifyy_ui/lib/src/components/sheet/` (`drag_sheet.dart`,
`sheet_drag_gesture.dart`, `confirm_sheet.dart`) and
`components/buttons/action_button.dart` (D-063).

## Measured in the shipped app

Rig capture (`tool/parity/web_reference`, `--native --signed-in --insets
32,42.18 --scenario own-post`, Home → the own post's menu → "Delete post"),
I2208 393 × 876 CSS px at DPR 2.75, both themes, 2026-11-18. CSS px, top-left.

| Element | Box | Notes |
|---|---|---|
| Backdrop | 0, 0, 393 × 876 | `rgba(0, 0, 0, 0.55)` both themes, `backdrop-filter: blur(3px)`; covers the status bar |
| Sheet | 0, 578.42, 393 × 297.58 | padding `28 20 62.18` (bottom = 20 + navigation bar 42.18), radius `20 20 0 0`, `--color-bg-white`, `--shadow-lg` |
| Handle strip | 20, 594.42, 353 × 22 | sheet top + 16 (padding 28 − 12); the bar 40 × 4 at +2, radius 2, `--sheet-handle-color` |
| Icon disc | 172.5, 624.42, 48 × 48 | strip + 22 + 8; `rgba(239, 68, 68, 0.12)` (dark 0.18), icon 24 |
| Title | 20, 688.42, 353 × 27 | disc + 16; Inter 20 / 27, semibold |
| Description | 20, 723.42, 353 × 20.41 | title + 8; 14.08 px, line-height 1.45, `--color-text-muted` |
| Buttons | 20 and 202.5, 767.83, 170.5 × 46 | text + 24; gap 12; `.action-btn` 14.72 px semibold, radius 9999; Cancel `rgba(15, 23, 42, 0.06)`, Delete `#DC2626` with `0 4px 14px rgba(220, 38, 38, 0.26)` |

Chrome's `backdrop-filter: blur(3px)` over a black/white edge rises from 10 %
to 90 % over 8 px: a Gaussian sigma of 3.1, i.e. the CSS length is the sigma
(D-064).

## Flutter against it

- Widget test with the real Inter (`test/components/drag_sheet_test.dart`):
  handle 594.42, disc 624.42, title 688.42, text 723.42, buttons 767.83, all
  within 0.7 px (text lines round to whole pixels, R-02); buttons 46 tall,
  12 apart, equal widths, bottom at 876 − 20 − 42.18.
- On the I2208 (profile build, mock API, dark), the Component Lab's
  "Confirm, destructive" beside the dark capture: the handle row identical;
  disc, description and buttons one device pixel (0.36 px) apart, as the
  phone's screen is 2408 px tall against the capture's 2409; the title's
  glyphs 0.9 px lower in the same line box (engine text placement, R-02);
  text widths identical to the pixel.

## Behaviour (ported rule for rule)

| | Web | Flutter |
|---|---|---|
| Entrance | 380 ms, `cubic-bezier(0.32, 0.72, 0, 1)`: the sheet slides up its own height; the whole overlay, sheet included, fades in | Same: `FractionalTranslation` + opacity from the route's animation |
| Exit | 240 ms, `cubic-bezier(0.4, 0, 1, 1)`; the blur clears in the first 40 % (linear) | Same timing and curve; the blur fades by opacity over the first 40 % instead of by radius (D-063) |
| Centred dialog (wide screen or `centered`) | 440 px (ConfirmModal 350, max 90vw), pop in from scale 0.95 + 8 px, out to 0.97 + 4 px | Same; from 600 dp wide (D-036), the web switches at 769 px |
| Drag arms | from `[data-sheet-handle]`, or when nothing under the finger is scrolled and it is not a field | Same: the handle's `MetaData` or a `RenderEditable` in the hit-test path; scrolled scrollables from their scroll notifications |
| Drag starts / yields | down ≥ 6 px and more down than sideways; yields to sideways (> 6 px) or upward (< −4 px) first moves | Same thresholds, as a recognizer that claims the touch before a scrollable's 18 px slop |
| Release | velocity `v × 0.6 + instant × 0.4` px/ms; a finger still for > 80 ms is speed 0 | Same |
| Closes | past a quarter of its height, or faster than 0.5 px/ms; leaves at max(speed, 1.2 px/ms), stiffness 320, critically damped, done once wholly off screen (height + 24); no exit animation after | Same (`SpringSimulation`) |
| Snaps back | stiffness 520, damping ratio 0.86, at the finger's speed | Same |
| Pulled up | rubber band, at most 28 px, only while resting on the screen's bottom edge; a skirt in the sheet's colour fills the gap | Same; the skirt is the surface's colour painted 64 px below it |
| Dim during a drag | opacity = share of the sheet still on screen; blur gone at 40 % of the way down | Same |
| Back | closes; not dismissible: swallowed; `onBack` returning true keeps it open | Same, through the root navigator (`PopScope`) |
| Keyboard | stands on the keyboard (`--kb-inset`), shortened to fit, slides with it (keyboardSheetRise) | Stands on the keyboard and is shortened to fit. Following it frame by frame: **pending** (R-16) |
| Reduced motion | no entrance, exit or spring | Same |

## Performance on the I2208 (profile, 2026-11-18)

- Drag: raster p50 3–4 ms; open p50 7.5–8.5 ms; no frame over budget once
  the GPU has drawn a sheet recently.
- The first frame of an open after a few seconds without a sheet: 30–38 ms
  of raster, every time; the first open in a new process: 56 ms and up to six
  more frames of 18–27 ms. Without the blur these do not happen (diagnostic
  build, sheet fade and shadow ruled out): the blur's full-screen targets are
  allocated again after any frame that did not use them (R-03).
