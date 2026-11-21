# Auth pages without the header image (forgot password, sign-up)

Measured from the rig captures of the shipped bundle (`capture.mjs --native
--mock`, I2208: 393 × 876, status 32, navigation 42.18). Log in, with its
header image, is in [login.md](login.md).

## Layout (`AuthPage`, `app/lib/features/auth/widgets/auth_page.dart`)

| Part | Shipped app | Flutter |
|---|---|---|
| Surface | `#FFFFFF` / dark `#1C1B22`, edge to edge | same (`AuthPalette.page`) |
| Header row | `padding: 45.6px 14px 4px` (13.6 + status inset); back 40 px at x = 8 (`margin-left: -6px`) | `Positioned` at 13.6 + status inset, left 8, right 14 |
| Signup progress | from x = 61.6 (13.6 after the back button) to 14 from the right: a 6 px track (`--auth-field`), brand → `#7965FB` fill as `scaleX(current/total)`, 0.35 s `cubic-bezier(.2,.8,.2,1)`; the count 12.8 px 600 muted, 12 px after | `AuthProgressBar` |
| Content | centred in `H − navigation inset`, `padding: 90px 16px` | `Padding(90, 16, 90 + nav)` + `Center` |
| Heading | 24 px 800, line 28.32, −0.6 px; 3.2 px gap; 14.4 px muted, line 20.88; 28 px under | `AuthHeading` |
| Field block | 52 px input, 5.6 px gap, a 20.8 px message line kept even when empty | `AuthField(reserveMessage: true)` (Log in turns it off) |
| Primary button | 12 px under the field block (form gap 4 + margin 8); lifted by `0 10px 22px -12px rgba(92,71,250,.5)` when enabled; 0.5 opacity when disabled | `AuthButton(raised: true)` |
| Footer | 20 px under the form: muted 14.08 px + 4.8 px + brand link 500 | `AuthFootLink` |
| Status (sent) | padding 16 / 4; 52 px tile (135° gradient success .16 → .05) popping in (`kitPop` 0.4 s); 6.4 px gaps; title 20 px 800 −0.02em; description 13.6 px line 19.72 muted, bold spans in the text colour; actions 12.8 px under | `AuthStatus` |
| Ghost button | 52 px pill, `#FFFFFF` + 1 px `#E7E3FB` / dark `#1C1B22` + `#33303F`, 15.36 px 700 | `AuthGhostButton` |

Positions in the tests are those of the capture to within 1 px (the field,
button and back button exactly). A pixel diff of the whole screen (light and
dark, default, error, format, sent) shows only text drawn 0.7–1.45 px lower
than Chrome draws it (R-02, half-leading flooring).

## Motion

| What | Shipped app | Flutter |
|---|---|---|
| Opening an auth page | content in from 20 px right, 0.22 s `cubic-bezier(.2,.8,.2,1)`, opacity riding along (`kitSlideFromRight`) | `AuthSwap` |
| Returning to one (the page above closed) | the page re-mounts: in from 20 px left | `AuthSwap` replays from the left only when the route above closed without its own slide reverse animation; animated `PageEffect.slide` pops glide smoothly via `SlideUnder` without a second post-pop jump |
| Form → sent screen | content swaps in place; on phones the panel's height transition is off, so it re-centres at once | same |
| Keyboard open / close | keyboard overlays the page; primary action revealed above keyboard | `AuthShell` and `AuthPage` keep the header (`AuthBackButton` + `AuthProgressBar`) pinned at `13.6 + status inset` and interpolate body spacers/padding from `KeyboardInset.of(context)` in a single pass (no `IntrinsicHeight`); tapping an already-focused field re-invokes `EditableTextState.requestKeyboard()` (D-087) |
| Route push / pop (`AppOpenScreen` ↔ `LoginScreen` / `SignupScreen` / `ForgotPasswordScreen`) | native Capacitor slide transition (`380 ms` open, `340 ms` close) | `MeetifyyPage(effect: PageEffect.slide)` bound to `TransitionRoute.controller` with `HeroController` Frame-0 offstage probe disabled and invariant `GlobalKey` + `RepaintBoundary` layers (D-088); measured on I2208 in profile mode at `p50 = 16.7 ms, max = 17.0–17.3 ms, 0 janky frames, 0 stalls` |
| Reduced motion | none | none |
