# Web reference capture

Measures a screen as the Capacitor app draws it, without the phone: serves the
**exact bundle the app ships** (`frontend/android/app/src/main/assets/public`)
and loads a route in headless Chrome emulating the I2208 (393 × 876 CSS px,
DPR 2.75, touch, Android WebView user agent). Writes a screenshot and every
visible element's box and computed style, so Flutter layouts are built from
measured numbers rather than a reading of the CSS cascade (D-048).

```sh
# 1. the shipped bundle
node mobile/tool/parity/web_reference/serve.mjs frontend/android/app/src/main/assets/public 5179 &
# 2. an offline Chrome: every host except 127.0.0.1 fails to resolve, so no
#    request (API, websocket, images) can leave the machine
google-chrome --headless=new --remote-debugging-port=9333 --remote-debugging-address=127.0.0.1 \
  --user-data-dir=<scratch>/chrome-offline --no-first-run --disable-gpu --disable-web-security \
  --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE 127.0.0.1" about:blank &
# 3. a route
node mobile/tool/parity/web_reference/capture.mjs --url http://127.0.0.1:5179/login --out <out>/login-light
node mobile/tool/parity/web_reference/capture.mjs --url http://127.0.0.1:5179/home --out <out>/home-dark \
  --theme dark --insets 30,48 --native --signed-in --log-requests
```

- `--native` runs the bundle as inside the app: Capacitor's own
  `native-bridge.js` plus the plugin headers the device would inject
  (`plugin_headers.mjs` reads them from the plugins' Java sources), behind a
  fake `androidBridge` whose answers mimic the native plugins (`native_shim.mjs`).
- `--signed-in` seeds a throwaway session in the fake secure storage and answers
  the API from `mock_api.mjs` (invented people and posts, generated SVG images);
  `--log-requests` lists what the screen asked for, `(default)` marking calls the
  mock does not know yet (GET → `[]`, writes → `{}`).
- `--insets top,bottom` sets the system bar heights (CSS px).
- `--eval "<js>"` runs before measuring (open a drawer, scroll, tap).
- `CAPTURE_DEBUG=1` prints each CDP call, console output and exceptions.

Captures are reference material only: write them outside the repository.
Limits: Chromium on the desktop, not the Android WebView (text rasterisation and
`env(safe-area-inset-*)` differ), no real media or realtime; the device rig
remains the final check.
