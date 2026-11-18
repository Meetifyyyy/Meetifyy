# Menu (reference)

Source: `frontend/src/shared/components/ui/Menu/{Menu.jsx, Menu.module.css, useMenuPosition.js}`.
Flutter: `packages/meetifyy_ui/lib/src/components/menu/popover_menu.dart` (D-067).

## Measured in the shipped app

Rig capture (`--native --signed-in --insets 32,42.18 --scenario own-post`,
Home → the own post's "Post options"), I2208 393 × 876 at DPR 2.75, both
themes, 2026-11-18. CSS px.

| Element | Box | Notes |
|---|---|---|
| Trigger (Post options) | 335.52, 260.5, 32.97 × 32.97 | |
| Menu (`sm`) | 216.48, 299.47, 140 × 94 | padding 4, border 1, radius 18; light: `#FFF` with a white sheen to 38 %, border `rgba(41,37,36,0.09)`, insets `0 1 0 white .95`, `0 0 0 1 white .45`, `0 0 14 rgba(41,37,36,.07)`, `0 -1 0 rgba(41,37,36,.05)`, `--shadow-lg`; dark: `--color-bg-alt`, sheen `.07` to 40 %, border `white .08`, insets `.14 / .04 / 0 0 16 black .45 / 0 -1 0 black .35` |
| Rows | 221.48, 304.47 and 346.47, 130 × 42 | padding 7.2 / 10.4, radius 14, Inter 15 medium, line-height 19.5; icon 18 at +10.4, label at +37.19 (gap 8.8); danger `#EF4444` |

Placement checks out by hand against useMenuPosition: anchor point
(right − 6, bottom) = (362.49, 293.47); the menu does not fit to the right,
so x = 362.49 − 6 − 140 = 216.49; y = 293.47 + 6; it grows from its
top-right corner.

## Flutter against it

- `test/components/popover_menu_test.dart` (10): placement 216.48 / 299.47 /
  origin (140, 0) within the capture's rounding; rows 42; icon 231.88 /
  316.47; label 258.67; flip above near the bottom; 8 px from the edges; a
  press elsewhere closes it and reaches the control underneath (the test
  fails if the outside listener absorbs); the trigger toggles; Back; a
  disabled row does nothing; text scale 1.3 and 2.0 in dark.
- On the I2208 (profile, Component Lab "Post options"), aligned with the
  capture and compared inside the menu: mean difference 1.6 levels (dark) and
  1.5 (light), 96–97 % of pixels within 4 levels, the rest text antialiasing;
  the 1 px lit top edge peaks at 247 against Chrome's 255 (Chrome snaps the
  hairline to device pixels). Press-through seen on the device: a tap beside
  the open menu closed it and opened the row underneath.

## Motion

Open: 320 ms, scale (0.95, 0.78) → 1 on the web's sampled spring (ζ 0.82,
31 samples, a 1.1 % overshoot), opacity over the first 120 ms ease-out, from
the computed origin. Close: 140 ms `cubic-bezier(0.4, 0, 1, 1)` to (0.95,
0.8) and transparent, the rows gone in the first 90 ms; presses go through
while it closes. Painted as an opacity and a transform layer over a cached
picture, so a frame of the motion re-composites only.
