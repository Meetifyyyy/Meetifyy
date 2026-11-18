# Login — measured reference

Measured 2026-11-18 from the shipped Capacitor bundle with
`tool/parity/web_reference` (393 × 876, DPR 2.75), light and dark, with and
without system-bar insets (B = navigation inset, T = status inset, H = height).

## Layout (phone, ≤ 560 px)

- Page background: light `#FFFFFF`, dark `#1C1B22` (the auth palette, not the app's).
- Hero: auth_bg.webp, top 0, full width, height `min(0.33·H, 260)`, cover,
  position 18 % 35 %, masked by a 13-stop vertical gradient to transparent.
  Status icons light over it.
- Back button: 40 × 40 circle at (8, 13.6 + T); light `rgba(255,255,255,.78)`,
  dark `rgba(255,255,255,.12)`, backdrop blur 6 px; chevron 18 px in the text colour.
- Content box: from `16 + B` to `H − B − 16 − B`, 16 px side padding.
  A 104 px spacer at its top and the 104 px footer at its bottom; heading + form
  centred between them. (Checked: heading y = 266.8 with no insets, 242.8 with T 30, B 48.)

## Elements

| Element | Measured |
|---|---|
| Heading "Welcome back" | 24 px / 800 / line 28.32 / −0.6 px; light `#0F172A`, dark `#F4F3F8`; 3.2 px below it the sub |
| Sub "Let's pick up right where we left off." | 14.4 px / 400 / line 20.88; light `#3F3D56`, dark `#B6B3C4`; 28 px below the heading block |
| Form | gap 18 px |
| Fields | 52 px, radius 12, fill light `#F4F5F7` / dark `#35333F`, 1 px border light `#DCDEE4` / dark `rgba(255,255,255,.1)`, padding 16.8 px, text 16 px; labels visually hidden |
| Password field | masked text 17.6 px with 1.76 px tracking; right padding 42.4; eye button 32 × 32, 10.4 px from the right, icon 18 px light `#6B6885` / dark `#8C8899` |
| Log in | 52 px pill, `#5C47FA` both themes, 15.36 px / 700 / +0.0768 px white, arrow 18 px after an 8 px gap; disabled at opacity 0.5 |
| Forgot password? | full-width 52 px text button, 14.72 px / 500; light `#0F172A`, dark `#FFFFFF` |
| Footer | gap 9.6; "Don't have an account?" 14.08 px light `#3F3D56` / dark `#B6B3C4`; "Create account" 48 px pill, 15.36 px / 600, light fill `#F4F5F7` text `#0F172A`, dark fill `#ECEBF2` text `#15141B` |
| Error alert | floats at the bottom: x 8, width H-16, radius 16, padding 13.6/15.2/14.4/13.6, 14.08 px / 500, light fill `#F7F7F9`, dark `#151419`; shadow `0 1 2 rgba(15,23,42,.06), 0 18 40 −16 rgba(15,23,42,.35)` (dark `rgba(0,0,0,.3)`, `rgba(0,0,0,.7)`); auto-hides after 4 s |

## Behaviour (LoginPage.jsx)

- Username lower-cased as typed unless it contains "@"; trimmed on submit.
- Empty username → "Please enter your username or email." on that field;
  empty password → "Please enter your password." on that field.
- Server/network errors → the alert "Couldn't log in" with the message
  (network: "We couldn't reach Meetifyy. Check your connection and try again.";
  otherwise the server's message or "Invalid username or password.").
- Typing clears the error. Button disabled until both fields have text.
- Loading: "Logging in..." with a spinner.
- Back goes to `/`; "Forgot password?" → `/forgot-password`; "Create account" → `/signup`.
