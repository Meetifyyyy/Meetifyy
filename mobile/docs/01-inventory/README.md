# Inventory of the Capacitor app

Everything the installed app has, collected on 2026-11-18 from the code
(`frontend/src`, 721 source files / ~204k lines including CSS;
`frontend/android`, 15 Java classes) and from the reference build on the I2208.

The Capacitor app is the website's `App` (same routes and screens) built into a
WebView, with a small mobile layer (`frontend/src/mobile/`,
`frontend/src/platform/capacitor/`, the native plugins). So the inventory is the
website's signed-in experience **at phone width**, plus the mobile-only parts.
Website-only parts (landing page, PWA, legal pages, desktop layout, cookie
analytics) are excluded and listed as such.

| File | Contents |
|---|---|
| [screens.md](screens.md) | Every route, screen, sub-view and state, with its web source |
| [components.md](components.md) | Every reusable component, overlay, sheet, modal and gate, with its Flutter home |
| [interactions-and-motion.md](interactions-and-motion.md) | Gestures, animations and transitions, with their numbers or the file that holds them |
| [api-and-realtime.md](api-and-realtime.md) | REST endpoints by module, auth flows, upload pipeline, socket events |
| [native-and-platform.md](native-and-platform.md) | Android behaviour: launch, bars, keyboard, back, push, deep links, permissions, lifecycle |

How complete it is: every route in `App.jsx`, every file under `features/`,
`shared/`, `layout/`, `mobile/`, `platform/` and every endpoint in
`core/api/endpoints.js` (plus direct `/api/` calls found by search) is
accounted for. Exact sizes, colours, copy and menu items are **not** duplicated
here. They are read from the listed source file when that screen is built, so
the source stays the single specification.
