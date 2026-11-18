# Web reference capture

Measures a screen as the Capacitor app draws it, without the phone: serves the
**exact bundle the app ships** (`frontend/android/app/src/main/assets/public`)
and loads a route in headless Chrome emulating the I2208 (393 × 876 CSS px,
DPR 2.75, touch, mobile). Writes a screenshot and every visible element's box
and computed style, so Flutter layouts are built from measured numbers rather
than a reading of the CSS cascade.

```sh
node mobile/tool/parity/web_reference/serve.mjs frontend/android/app/src/main/assets/public 5179 &
google-chrome --headless=new --remote-debugging-port=9333 --remote-debugging-address=127.0.0.1 \
  --user-data-dir=<scratch>/chrome-profile --no-first-run --disable-gpu about:blank &
node mobile/tool/parity/web_reference/capture.mjs http://127.0.0.1:5179/login <out>/login-light light
node mobile/tool/parity/web_reference/capture.mjs http://127.0.0.1:5179/login <out>/login-dark dark body 30,48
```

The optional last argument sets `--status-bar-inset,--navigation-bar-inset`
(px), which the app sets from the real system bars; headless Chrome has none.
Signed-in screens need the mock API (see the UI verification harness notes).
Captures are reference material only: write them outside the repository.
Limits: Chromium on the desktop, not the Android WebView (text rasterisation and
`env(safe-area-inset-*)` differ); the device rig remains the final check.
