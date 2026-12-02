# Live reload on the phone

Change the code and see it on the phone in about a second, with no build and
no install. This is Flutter's **hot reload**: a debug build of the app stays
connected to this machine, and each reload sends only the changed code into
the running app, keeping the screen you are on and its state.

`tool/live.sh` runs it. It works from a terminal and from agents (no keyboard
needed: reload and restart are commands of their own).

## One-time setup

1. **The phone** (the I2208): Developer options on, **USB debugging** on, and
   plugged in. `~/.local/android/sdk/platform-tools/adb devices` lists it as
   `device` (accept the "Allow USB debugging?" prompt on the phone once).
2. **The config**: `mobile/app/config/dev.json` (the development API) exists.
   It is git-ignored; if it is missing, copy `config/dev.example.json` and
   fill it in. For the offline mock API, `config/mock.json` the same way.
3. Nothing else: the Flutter SDK and Android tools on this machine are already
   set up (`~/.local/flutter`, `~/.local/android`).

Optional, no cable: Android 11+ **Wireless debugging** (Developer options →
Wireless debugging → Pair device with pairing code), then
`adb pair <ip>:<port>` and `adb connect <ip>:<port>`.

By default `tool/live.sh` targets **all** connected devices (builds the debug
APK once, installs and attaches to each device on consecutive forwarded VM
service ports starting at `VM_PORT=8181`, and reloads/restarts all of them
together). Set `DEVICE=<serial>` (or comma/space-separated serials) to target a
subset.

## Daily use

```sh
cd mobile

tool/live.sh start          # against the development API (dev.json)
tool/live.sh start mock     # against the mock API on this machine (see below)

# edit code in mobile/app/lib or mobile/packages/*/lib, then:
tool/live.sh reload         # hot reload: about a second, the app keeps its state
tool/live.sh restart        # hot restart: a few seconds, the app starts over

tool/live.sh status         # is a session running?
tool/live.sh logs           # follow the app's output (debugPrint, errors)
tool/live.sh stop           # end the session
```

The first `start` builds and installs the debug app (one to two minutes).
Later starts are faster; `reload` and `restart` never build or install.

From a terminal you can also run the tool by hand and press keys in it:

```sh
cd mobile/app
~/.local/flutter/bin/flutter run --debug --flavor dev --dart-define-from-file=config/dev.json
# r = hot reload, R = hot restart, q = quit
```

### For agents

Start once with `tool/live.sh start`, then after every edit run
`tool/live.sh reload` (or `restart`, below). Each prints the tool's own
confirmation (`Reloaded 3 of 1450 libraries in 412ms`) or the compile error,
so an agent knows the change is on the phone. The session lives in the
background and survives the agent's shell ending; `tool/live.sh stop` ends it.
One session at a time: a second `start` refuses while one is running.

## What reload covers, and what needs more

| Change | What to do |
|---|---|
| Widget code, layout, styles, colours, text, most logic in `lib/` | `reload` |
| `main()`, app start-up, providers' initial state, `static`/global values, enum or class shape changes reload rejects | `restart` |
| A new asset or font, `pubspec.yaml`, a new package | `stop`, then `start` |
| Kotlin under `android/` (channels, `MainActivity`), the manifest, Gradle | `stop`, then `start` (a full build) |
| `config/*.json` values | `stop`, then `start` |

If a reload reports an error, fix the code and reload again; the app keeps
running the last good version meanwhile.

## The mock API (no backend, no account)

For screens that need data you do not have, or work offline:

```sh
node mobile/tool/parity/web_reference/mock_server.mjs   # in its own terminal, port 4000
cd mobile && tool/live.sh start mock                     # adb reverse tcp:4000 is done for you
```

Sign in with any address and password; the mock answers every screen with
fixtures (`tool/parity/web_reference/mock_api.mjs`).

## Things to know

- **Debug is slower than the real app.** A debug build runs uncompiled code, so
  animations and scrolling stutter in it. Judge look and behaviour live; judge
  speed only in a profile build (below). Never record performance numbers from
  a live session.
- **It replaces the installed Flutter DEV app** (same app id,
  `app.meetifyy.dev`, the DEV APP, D-110). Your sign-in and data stay. After `stop` the
  debug app still opens on its own, just slower. To put the fast build back:

  ```sh
  cd mobile/app
  ~/.local/flutter/bin/flutter build apk --profile --flavor dev --target-platform android-arm64 \
    --dart-define-from-file=config/dev.json
  ~/.local/android/sdk/platform-tools/adb install -r build/app/outputs/flutter-apk/app-dev-profile.apk
  ```

- **The Capacitor DEV app is untouched**; both apps live side by side.
- **Memory**: a live session keeps the Flutter tool and Gradle running (about
  1.5 GB). On this 7 GB machine, stop it before running the full test suite or
  another build.
- Nothing here is committed or sent anywhere: the session's log and process ids
  are in `$XDG_RUNTIME_DIR/meetifyy-live/` (or `/tmp/meetifyy-live/`).
