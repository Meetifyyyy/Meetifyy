# Home header, drawer and chrome — measured reference

Measured 2026-11-18 from the shipped Capacitor bundle running offline in
headless Chrome with the native shim and the mock API
(`tool/parity/web_reference`, 393 × 876, DPR 2.75, status 30, navigation 48).

## Header (Home only; other pages use PageHeader)

- Box: top = status inset, 56 tall, 12 px side padding; z above the feed.
- Background: the page gradient fixed to the screen (light: radial
  `#FFFFFF 0 / #F0F5FC 45 % / #D1E3F8 100 %` over the whole viewport; dark:
  black). At the header's centre the pixel is `rgb(221, 234, 249)`.
- Status strip: one colour, the gradient at (centre, inset):
  light `rgb(217, 232, 249)`, dark black.
- Menu circle (12, 39), search (297.81, 39), bell (343, 39): 38 px glass
  circles, 7.2 px apart on the right; icons 22 px (menu-square stroke 1.5,
  magnifier and bell 1.75), black / white. Press: scale 0.94.
- Wordmark: 138.19 × 15 at (127.41, 50.5), centred; dark mode uses the dark
  artwork (letters `#F4F3F8`, Ys keep the gradient).
- Bell dot: 12 px `#EF4444` with a 2 px ring in `--color-bg-white`
  (white / `#202020`), 3 px above and 4 px right of the icon.
- Glass circle pixels (CSS px from the corner): light (19,3) 250, (19,6) 253,
  (19,34) 250, (4,19) 251, (34,19) 251, border (19,0.6) 239; dark 44, 45, 34,
  35, 35, 58.

## Auto-hide (useAutoHideChrome.js)

Header and strip move up together by `56 + inset`; the nav down by its height
+ 24; the Instant Match dock by `56 + 78 + inset` with a fade on its own
0.28 s `cubic(0.22, 1, 0.36, 1)`. Shared transition 0.26 s
`cubic(0.22, 0.9, 0.3, 1)`.

## Drawer

- Panel `min(300, 84 %)` wide (1 px right border `--color-border-light`),
  radius 0 22 22 0, `--color-surface-screen` (white / black), shadow
  `0 12 32 rgba(15,23,42,.08), 0 2 6 rgba(15,23,42,.04)` (dark `.6`, `.4`
  black), top padding = status inset. Scrim `rgba(15,23,42,.4)` / `rgba(0,0,0,.58)`,
  no blur. Open 0.34 s `cubic(0.2, 0, 0, 1)`; close 0.25 s `cubic(0.4, 0, 1, 1)`,
  the scrim linear.
- Header row 56: wordmark 16 tall at (20, 50) (pure white in dark mode);
  close 44 × 44 at (247, 36), X 18 stroke 2.
- Content padding 4 12 16, gap 16. Profile card at y 90: `--color-bg-soft`,
  radius 12, padding 12 + 1 border; avatar 48 at (25, 103); name 15/600/18,
  −0.3 px, at (85, 109.2); @username 13/400/15.6 `--color-text-light`;
  counts 14 below: number 15/600/18 at (33, 169), label 12/400/14.4.
- Communities box at y 235.39: bg-soft, radius 16, padding 8 + 1; header
  padding 12 8, "COMMUNITIES" 14.4/600 at y 256.39, chevron 16 turning −180°
  in 0.25 s; list grows 0.25 s ease-out, fades 0.2 s; rows 28 px icon, 12 gap,
  13.6/600; empty text 12.8 `--color-text-muted`; explore link primary,
  border-top, padding 12 8 8.
- Footer at y 755: border-top, padding 8 12 (12 + navigation inset);
  Settings 52 tall at (12, 764), 227 wide, cog 22 + 14 gap + 15/500;
  theme toggle 40 at (247, 770), 1 px `--color-border`, icon 20.
