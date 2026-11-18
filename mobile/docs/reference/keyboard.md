# Keyboard motion (reference)

Source: `frontend/android/.../SystemUiPlugin.java` (one `meetifyy:ime` event
per IME transition, at its start), `frontend/src/shared/hooks/useKeyboardInset.js`
(the page's transition, with a head start), `shared/utils/keyboardSheetRise.js`
(sheets that make room by layout slide with the keyboard).

Flutter: `app/android/.../KeyboardChannel.kt`, `app/lib/core/system_ui/keyboard_motion.dart`
(`KeyboardMotion`, `KeyboardMotionHost`), `packages/meetifyy_ui/lib/src/motion/keyboard_inset.dart`
(`KeyboardInset`, `KeyboardLift`), read by `DragSheet` (D-066).

## What the keyboard does on the I2208

Reported by Android for every IME animation in both directions
(Component Lab readout, 2026-11-18): **285 ms**, interpolator
`cubic-bezier(0.2, 0, 0, 1)` (samples at 1/16, 1/8, 1/4, 3/8, 1/2, 3/4, 7/8:
0.049 0.255 0.606 0.778 0.878 0.975 0.994). The recorded keyboard edge
follows the same curve opening and closing. Height 902 px (328 logical),
navigation bar included.

## Why Flutter's own inset is not used

Screen recording (540 × 1200, frame timestamps from the container) of the
Component Lab's text-field sheet with the sheet on `MediaQuery.viewInsets`:
the sheet jumps ahead of the keyboard in the first frame, then trails it by
1–2 frames so the keyboard covers the sheet's bottom edge, both ways (R-16).

## Tuning the prediction

Each frame's keyboard position is computed as
`curve((frameVsyncTime − startedAt − lag) / duration)`; `startedAt` is
`System.nanoTime()` in `onStart`, the clock of Flutter's frame times (the first
frame after a start comes 31 ms after it, a sane value). The offset between
the sheet and the keyboard is measured per recorded frame by inverting the
curve for both (the sheet's position mapped to the keyboard inset it stands
on; frames where the keyboard is below the navigation bar are excluded, as
the sheet's own padding takes over there).

| Lag | Opening: sheet ahead (mean, range) | Closing (frames 3 on) |
|---|---|---|
| −16 ms (a lead) | +48.6 ms, constant | +45.5 ms, constant |
| 16 ms | +9.6 ms | |
| 24 ms | +8.6 ms (+6…+12) | |
| **31 ms** | **+0.5 ms (−1…+2), 11 frames** | **−1…−2 ms** |
| 39 ms | −7.6 ms | |
| 47 ms | −26.4 ms | |

Chosen: **31 ms** (`KeyboardMotion.defaultLag`). Remaining: the first two
frames of a closing trail by about one frame (−14…−17 ms) before catching up;
the opening is in step from its first frame. The Component Lab can change the
lag on a device ("Keyboard lag") to re-measure another phone.
