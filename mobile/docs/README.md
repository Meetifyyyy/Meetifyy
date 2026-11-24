# Meetifyy Flutter app: documentation

The native Meetifyy app, rebuilt from scratch in Flutter to replace the
Capacitor app (`frontend/android/`, which runs the website in a WebView). The
website is **not** being rebuilt. The Flutter app must look, feel and behave
like the current Capacitor **dev** build, with no noticeable difference, while
using better Flutter-native technology where that changes nothing the user can
see.

**Status (2026-11-19):** P0 done, P1 built and awaiting the G1 review, P2
(design system and shared components) nearly done. See [PROGRESS.md](PROGRESS.md).

## Read in this order

| # | Document | What it answers |
|---|---|---|
| 0 | [00-guidelines.md](00-guidelines.md) | The standing rules, the backend compatibility contract, the definition of done |
| 1 | [01-inventory/](01-inventory/README.md) | Everything the Capacitor app has: screens, components, motion, API, native behaviour |
| 2 | [02-tech-stack.md](02-tech-stack.md) | Every package and technology choice, with the alternatives and why |
| 3 | [03-architecture.md](03-architecture.md) | Layers, packages, dependency rules, data flow, session/realtime/caching design |
| 4 | [04-structure.md](04-structure.md) | The complete planned file tree for `mobile/`, each file mapped to its web source |
| 5 | [05-design-system.md](05-design-system.md) | Tokens, typography, icons, theming, motion, responsive and text-scale rules |
| 6 | [06-roadmap-and-workflow.md](06-roadmap-and-workflow.md) | The recommended workflow, phases, review gates and parity verification method |

## Living trackers (updated after every meaningful step)

| Document | Purpose |
|---|---|
| [PROGRESS.md](PROGRESS.md) | What is done, in progress and pending, per phase; placeholders in use |
| [DECISIONS.md](DECISIONS.md) | Decision log (D-xxx): what was decided, why, and what it replaced |
| [RISKS_AND_ISSUES.md](RISKS_AND_ISSUES.md) | Risks (R-xx), open questions for the owner (Q-xx), known Capacitor bugs (K-xx) |

## Reference notes (one per built component or system)

[reference/](reference/): measured numbers and behaviour for what is built —
`drag-sheet.md`, `menu.md`, `toast.md`, `pull-to-refresh.md`, `keyboard.md`,
`home-chrome.md`, `login.md`, `auth-pages.md`, `update-gate.md`, `query.md`.

## Conventions used in these docs

- **Web source** means a file under `frontend/src/` (or `frontend/android/` for
  native code). It is the specification: sizes, colours, timings and copy are
  read from it, not guessed.
- **Reference build** means the Capacitor dev APK (`app.meetifyy.dev`) on the
  test phone (vivo/iQOO I2208, Android 14, 1080×2408 @ 440 dpi). When the code and
  the device disagree, the device wins and the difference is recorded.
- **1 CSS px = 1 Flutter logical pixel.** Both are device-independent pixels;
  on the I2208 the device pixel ratio is 2.75 in both, so the screen is 392.7
  logical px wide in the WebView and in Flutter. Sizes are copied across as-is.
- Spelling follows the repository's docs (British: colour, behaviour, centre).

- [live-reload.md](live-reload.md): see code changes on the phone in a second (hot reload), for people and agents.
