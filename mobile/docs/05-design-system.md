# Design system

`packages/meetifyy_ui` reproduces the web's visual language exactly. Its single
source of truth is the web's own token files: `frontend/src/styles/variables.css`,
`typography.css`, `global.css` and the CSS modules. `tool/tokens/check_tokens.dart`
parses `variables.css` and fails if a Dart token drifts from it.

---

## 1. Units and conversions (CSS → Flutter)

| CSS | Flutter | Note |
|---|---|---|
| `1px` | `1.0` logical px | Same device-independent unit; DPR 2.75 on the I2208 in both. |
| `rem` | × 16 | The app never changes the root font size. |
| `line-height: 1.5` | `TextStyle(height: 1.5, leadingDistribution: TextLeadingDistribution.even)` | CSS splits the leading evenly above and below (half-leading); Flutter's default puts it by font metrics. `even` matches CSS. |
| `letter-spacing: -0.02em` | `letterSpacing: -0.02 * fontSize` | Flutter takes logical px. |
| `font-weight: 600` | `FontWeight.w600` on a static Inter SemiBold face | §3. |
| `box-shadow: 0 4px 12px rgba(…)` | `BoxShadow(offset: Offset(0, 4), blurRadius: r, color: …)` with `r = (12 / 2 − 0.5) / 0.57735` | CSS blur B is a Gaussian with σ = B/2; Flutter maps `blurRadius` to σ = 0.57735·r + 0.5. Without the conversion every shadow is ~15% too soft. A helper `cssShadow()` does it. |
| `radial-gradient(circle at center, …)` | `RadialGradient` whose radius is the **farthest-corner** distance divided by the shortest side | CSS `circle` defaults to farthest-corner; Flutter's radius is relative to the shortest side. A helper computes it from the box. |
| `linear-gradient(135deg, …)` | `LinearGradient` with begin/end from the CSS angle (0deg = to top, clockwise) | Helper `cssLinearGradient(angle)`. |
| `backdrop-filter: blur(16px)` | `BackdropFilter(ImageFilter.blur(sigmaX: 8, sigmaY: 8))` inside a `ClipRRect` | CSS blur radius = σ·2. Only where the web keeps it visible (performance). |
| `border-radius: 28%` (community icons) | `BorderRadius.circular(0.28 * size)` | Percentage of the box. |
| `opacity`, `transform` transitions | `FadeTransition`, `Transform`/`SlideTransition` driven by controllers | Composited, like the web's compositor-only motion. |
| `cubic-bezier(a, b, c, d)` | `Cubic(a, b, c, d)` | Exact. |
| `env(safe-area-inset-*)`, `--status-bar-inset` | `MediaQuery.paddingOf(context)` | |
| `:active` feedback | `Pressable` primitive | No Material ink ripple anywhere. |

## 2. Colour tokens

From `variables.css` (`:root`, `[data-theme="dark"]` and the phone-width dark rule):

| Token | Light | Dark | Use |
|---|---|---|---|
| `primary` / `primaryHover` | `#2563EB` / `#1D4ED8` | same | Actions, active states, links |
| `secondary` | `#7C3AED` | same | Accents |
| `highlight` | `#FF6B35` | same | |
| `success` / `danger` / `dangerHover` | `#10B981` / `#EF4444` / `#DC2626` | same | |
| `navSurface` (bottom nav, system bars) | `#FFFFFF` | `#000000` | One value for nav + bars |
| `bottomNavHeight` | 52 | 52 | + bottom inset = clearance |
| `bgMain` | `#F0F5FC` | `#121212` | |
| `bgWhite` (cards) | `#FFFFFF` | `#202020` | Cards stay raised in dark |
| `surfaceScreen` (full-screen surfaces) | = `bgWhite` | **`#000000`** on phones (≤ 768 px) | Settings, messages, chat, details panels |
| `bgSoft` / `bgAlt` | `#F1F5F9` | `#2A2A2A` | |
| `bgDark` | `#0F172A` | — | |
| `textMain` / `textMuted` / `textLight` / `textInverse` | `#0F172A` / `#334155` / `#475569` / `#FFFFFF` | `#FFFFFF` / `#B3B3B3` / `#8A8A8A` / `#121212` | Two-step muted ramp |
| `iconBase` (inactive icons) | `#000000` | `#FFFFFF` | Active/semantic icons set their own |
| `border` / `borderLight` / `borderDark` | `#E2E8F0` / `#F1F5F9` / `#CBD5E1` | `#404040` / `#333333` / `#4D4D4D` | |
| `sheetHandle` | `#94A3B8` | `#737373` | |
| `pageGradient` | radial `#FFFFFF` 0% → `#F0F5FC` 45% → `#D1E3F8` 100% | pure `#000000` (no gradient) | Page background |
| `activityCardGradient` | `#E2E8F0` → `#F1F5F9` | `#404247` → `#2B2D31` | |
| `emptyCoverGradient` | 135deg `#ECF1F6` → `#C8D3DB` | 135deg `#404650` → `#22262C` | Profile/community without a cover |
| `glass` / `glassBorder` | `rgba(255,255,255,0.75)` / `1px rgba(255,255,255,0.4)` | `rgba(32,32,32,0.75)` / `1px rgba(255,255,255,0.1)` | Blur 16 px |
| Brand (opening/auth) | `#5C47FA`, `#7965FB`, tint `#F0EEFF`, dark `#0A0F1D` | | Opening screen and auth screens |
| Notification accent | `#2563EB` | | Push icon tint (native resource) |

Component-level colours that live in CSS modules (e.g. a chat bubble's grey, the
FAB blue) are added as named tokens when their component is built, never as
literals in widgets.

## 3. Typography

**Fonts** (D-035, built 2026-11-18). The web loads three families as
unicode-range woff2 subsets from `frontend/public/fonts/`:

| Family | Build | Axes | Used for |
|---|---|---|---|
| Inter (normal + italic) | 4.001, git 66647c0bb | `opsz` 14–32, `wght` 100–900 | All UI text. Italic is used by comments, the chat input, reply previews, help text, moderator lists. |
| Changa | 3.003 | `wght` 200–800 | Instant Match body text. |
| Changa One (normal + italic) | 1.003 | none | Display text: the header wordmark area, page headers, Notifications headings, Instant Match. |

The important detail is **Inter's optical-size axis**. Browsers apply it
automatically (`font-optical-sizing: auto`): a 24 px heading is drawn at
`opsz` 24 and 14 px body text at `opsz` 14, with subtly different glyph shapes
and spacing. Static weight instances would lose that, so the app bundles the
variable fonts and every text style sets the axes explicitly:
`fontVariations: [FontVariation('wght', weight), FontVariation('opsz', fontSize.clamp(14, 32))]`
(plus `fontWeight` for semantics and fallback fonts). Spike S1 measures whether
Flutter 3.50 also maps `fontWeight` to `wght` by itself; the explicit axes are
used either way.

`tool/fonts/build_fonts.py` (fontTools + brotli, run in
`~/.local/venvs/meetifyy-tools`) takes the complete Google Fonts builds the web
subsets were cut from (same version strings), subsets them to exactly the web's
coverage (the CSS unicode ranges plus every code point the web files map),
keeps all OpenType features and both axes, then verifies **every glyph of all 19
web files** (outline and advance) at 15 instances (wght 400–800 × opsz 14/20/32).
Result 2026-11-18: all identical. Output, licences and a manifest of hashes:
`packages/meetifyy_ui/assets/fonts/` (Inter 726 KB + 747 KB italic, Changa
124 KB, Changa One 20 + 23 KB).

Weights above 600 are used only where the web uses them (auth headings, profile
names, display text); the text system itself tops out at 600.

**Semantic styles** (`typography.css`; colour per role):

| Style | Size / weight / line height | Tracking | Colour |
|---|---|---|---|
| `pageTitle` | 24 / 600 / 1.2 (32 at ≥ 1024 px, not used in the app) | −0.02 em | textMain |
| `sectionTitle` | 20 / 600 / 1.35 | 0 | textMain |
| `cardTitle` | 17 / 600 / 1.35 | 0 | textMain |
| `label` | 13 / 500 / 1.35, sentence case | 0 | textMuted |
| `body` | 14 / 400 / 1.6 | 0 | textMain |
| `secondary` | 13 / 400 / 1.5 | 0 | textMuted |
| `caption` | 12 / 400 / 1.5 | 0 | textLight |
| `button` | 14 / 600 | 0 | — |
| `nav` | 14 / 500 | 0 | — |
| Size scale | 11, 12, 13, 14, 15, 17, 20, 24, 32 | | |

Instant Match keeps its own display system (`--im-display` / `--im-body`: Changa
One / Changa) as a separate `ImTypography` extension.

Text rendering parity is checked per screen: line breaks, ellipsis and baseline
positions are compared in the side-by-side screenshots. Known engine differences
(Chromium vs Impeller shaping) are recorded in RISKS_AND_ISSUES.md (R-02) if
any are visible.

## 4. Shape, elevation, spacing

| Token | Value |
|---|---|
| Radii | sm 8, md 12, lg 16, xl 20, full 9999; community avatar 28 % of size; community card 22 |
| Shadows (light) | sm `0 1 3 rgba(15,23,42,.05)`; md `0 4 12 rgba(15,23,42,.06), 0 1 3 rgba(15,23,42,.03)`; lg `0 12 32 rgba(15,23,42,.08), 0 2 6 rgba(15,23,42,.04)`; premium `0 16 40 rgba(15,23,42,.06), 0 4 8 rgba(15,23,42,.03)` |
| Shadows (dark) | sm `0 1 3 rgba(0,0,0,.4)`; md `0 4 12 rgba(0,0,0,.5), 0 1 3 rgba(0,0,0,.3)`; lg `0 12 32 rgba(0,0,0,.6), 0 2 6 rgba(0,0,0,.4)`; premium `0 16 40 rgba(0,0,0,.6), 0 4 8 rgba(0,0,0,.4)` |
| Spacing | the values the CSS modules use (4, 6, 8, 10, 12, 14, 16, 20, 24, 32), named when first needed |
| Transitions | fast 150 ms ease, normal 200 ms ease, slow 300 ms ease (`ease` = `Cubic(0.25, 0.1, 0.25, 1)`) |

## 5. Icons and imagery

- **Icons** are generated from the exact SVG the web renders (D-043).
  `tool/icons/generate_icons.mjs` discovers every icon the website draws (all
  components exported by `shared/components/icons/index.jsx`, the central
  Hugeicons set; every Heroicon imported anywhere under `frontend/src`; the
  layout icons in `CampusIcon.jsx`, `CrewIcon.jsx`, `MessageIcon.jsx`), renders
  each with React's server renderer from the frontend's own `node_modules`, and
  writes path data to `meetifyy_icons.g.dart` plus `tool/icons/icons-manifest.json`
  (which icon came from where). 157 icons, all exact path data.
  - Each icon is rendered at two stroke widths: an element whose width follows
    the `strokeWidth` prop is marked `inheritsStrokeWidth`, so a call site can
    pass the bottom nav's tuned widths (Home 1.75, Campus 1.585, Messages 1.82,
    Crew 1.72) exactly as the web does.
  - Cut-out masks (the active Campus cap's gap around the board) become
    `cutouts`, painted with `BlendMode.dstOut` in one layer: the only icon that
    needs a layer.
  - The Campus tassel end (a filled + stroked circle whose radius shrinks as the
    stroke grows) is emitted as the disc it always is, radius 1.35.
  - Stylesheet rules that restyle icon parts (`CrewIcon.module.css`: eyes 2 px,
    knocked out in `--color-bg-white` when solid) are mirrored in
    `CSS_OVERRIDES`; the run fails if the quoted rule changes on the web.
  - Theme colours inside icons (`var(--color-bg-white)`) resolve per theme
    (`IconPaint.token`).
  - `--check` fails CI-style when the output is stale; any icon the painter
    cannot draw exactly fails the run.
  `MeetifyyIcon` paints with a colour (default `--color-icon-base`), size and
  optional stroke width; paths are parsed once and cached. Tests paint all 157.
- **Illustrations** (wordmark light/dark, Instant Match art, 3D-style campus/event
  icons, generated avatars) are SVGs compiled to `.vec` with `vector_graphics`.
  JSX-built illustrations (`Campus3DIcon.jsx`, `Event3DIcons.jsx`,
  `instant-match/components/art/*`) are exported to SVG once by rendering the
  component, then compiled.
- **Raster images** are copied as-is (`webp`/`png`) from `frontend/src/assets/images`
  and `frontend/public`.

## 6. Light, dark and the theme switch

- Three choices (light / dark / system), persisted; the resolved theme is applied
  before the first frame, as the web's inline boot script does.
- Every token has a light and a dark value; widgets never branch on brightness
  themselves.
- The switch animation (circle from the toggle, 800 ms linear, reversible) is
  part of the theme controller, so every screen gets it.
- **Consistency checks:** every screen's parity check runs in both themes; goldens
  include both; the system bars' icon brightness is part of the screen spec.

## 7. Responsive layout and text scaling

**Widths.** The phone layout (the web's `≤ 768 px` mobile layout) is the app's
layout at every phone width. It must hold from **320 dp** (small phones, large
"display size") upward: flexible rows, wrapping chips, ellipsis where the web
truncates, no fixed heights around text.

**Wide screens** (≥ 600 dp wide: tablets and unfolded foldables, which stay
portrait): an adaptive layout inspired by the website's wide layout but designed
for touch (D-036, owner's answer to Q-08). Planned shape, designed and reviewed
in P2 together with the shell:

| Width | Layout |
|---|---|
| < 600 dp | The phone layout, identical to the Capacitor app. |
| 600–839 dp | Bottom nav replaced by a navigation rail with the same five destinations; content column capped at a readable width; sheets become centred dialogs where the website uses dialogs. |
| ≥ 840 dp | Rail plus two panes where the website has them (Messages: list + chat; Settings: menu + panel; Notifications: list + detail), and the website's right-hand extras only where they help on touch. |

Breakpoints are content-driven tokens in `tokens/layout.dart`, and goldens include
600 and 840 dp widths.

**Display size** (Android "Display size") changes the device pixel ratio, so the
logical width shrinks or grows; the width rules above cover it.

**Font size.** The app honours the system font size through Flutter's
`TextScaler` (non-linear on Android 14+, so large text grows more slowly than
small text). Policy (`app/text_scale_policy.dart`):

- Body content scales up to the platform maximum (2.0); `MediaQuery.withClampedTextScaling(maxScaleFactor: 2.0)`
  at the root, never `TextScaler.linear`, so Android's curve is kept.
- Chrome with a fixed visual size (bottom-nav badges, count dots, the wordmark)
  is clamped lower (≤ 1.3) because it is iconographic, not reading text.
- Layouts are built so nothing overflows or hides an action at 2.0: rows wrap or
  stack, single-line labels ellipsize, buttons grow in height. Goldens run at
  1.0, 1.3 and 2.0.
- Parity is defined at the default font size (1.0). At larger sizes the Flutter
  app is expected to be **better** than the Capacitor app, which recreates its
  activity and goes black on a font-size change (K-01).

**Touch targets.** Visual sizes follow the web exactly; where a web control is
smaller than 48×48 dp, its hit area is extended invisibly (no visual change).

## 8. Motion tokens

All durations and curves in [01-inventory/interactions-and-motion.md](01-inventory/interactions-and-motion.md)
live in `tokens/motion.dart` under the same names as their web source (e.g.
`Motion.slideOpen = 380 ms, Cubic(0.3, 0.6, 0.2, 1)`). Reduced motion (system
"remove animations" / `MediaQuery.disableAnimations`) swaps springs and
non-essential motion for immediate changes, as `prefers-reduced-motion` does on
the web.

## 9. Component rules

- Components take plain values and callbacks; no providers, no models.
- Every component has: light and dark goldens at three text scales, a semantics
  label/role, a hit target ≥ 48 dp, and a reduced-motion path.
- New visual variants are added to the component, never re-implemented in a
  feature. A feature that needs a one-off look documents why in its file.
- The dev-flavour **Component Lab** (`features/dev_lab`) shows every component in
  every state for review on the device, next to the web equivalent rendered at
  the same width.
