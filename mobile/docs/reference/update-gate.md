# Update gate: reference measurements

Measured in the shipped Capacitor bundle with `tool/parity/web_reference`
(393 × 876, DPR 2.75, navigation inset 48; the wall ignores the status inset on
the web, its top padding is `2rem`):

```
node capture.mjs --native --signed-in --insets 30,48 --scenario update-blocked  --url …/home --out …/update-blocked-light
node capture.mjs --native --signed-in --insets 30,48 --scenario update-outdated --url …/home --out …/update-outdated-light
```

The mock API answers `GET /api/app/version` with a minimum (and latest) of
`100.0.0` for `update-blocked`, a latest of `100.0.0` for `update-outdated`; the
shim reports the installed version as `99.0.0`.

## Wall ("Time to update")

| Element | Web (x, y, w, h) | Rule |
|---|---|---|
| Logo mark | 137.55, 254.36, 117.89, 117.89 | `clamp(76px, 30vw, 132px)` square |
| Title | 112.86, 388.25, 167.28, 29 | 24 px / 700, line 29, −0.01 em, `#111827` |
| Body | 33.88, 433.25, 325.25, 68.39 | 15.2 px, line 1.5, max 34 ch (325.25 = 34 × the "0" glyph), muted |
| Button | 108.67, 525.64, 175.64, 48 | min height 48, padding 0 24, radius 12, primary, 16 px / 600, as wide as its label |

Column gap 16, the button 8 more; padding `2rem 1.5rem calc(2rem + inset)`,
content centred. Light background `#FDFDFD`. In dark mode the web stays light
(K-02); the Flutter wall uses the dark screen colour, main and muted text
(D-054). With no store link the button is replaced by "Please update Meetifyy
from your app store."

Flutter: identical positions within 0.1 px except the body, which is 69 tall
(the text engine rounds each 22.8 px line to 23, R-02), moving the button down
0.6 px. `test/app/update_gate_test.dart`.

## Banner ("A new version of Meetifyy is available.")

| Element | Web (x, y, w, h) |
|---|---|
| Text, 14 px white, 2 lines | 26.39, 709.41, 214.52, 34 |
| Update, 36 tall, padding 0 13.6, radius 8, 14 px / 600 | 248.91, 708.41, 76.09, 36 |
| Dismiss "×", 20 px in a 40 px box | 333, 706.41, 40, 40 |

Box: left and right 12, bottom `inset + 4.5rem` (72 + 48), padding
`0.6rem 0.5rem 0.6rem 0.9rem`, `#111827` in both themes, radius 12, shadow
`0 6px 24px rgba(0,0,0,.18)`, gap 8. It sits above the bottom nav and the
Instant Match button. Dismissal lasts until the app is restarted.

Flutter: the same positions within 0.1 px.

## Behaviour

- Asked at launch, then on each return to the foreground at least 5 minutes
  after the last answer.
- Fails open: no answer, no installed version, or an unreadable rule never
  shows the wall (the web's tests, ported).
- "Update" opens the store link outside the app; only `https` and `market:`
  links are opened.
