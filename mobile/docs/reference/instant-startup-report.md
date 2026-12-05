# Instant start-up, persistent caching and offline: report

Work of 2026-12-05. Measurements taken by the lead are in
`instant-startup-measurements.md` (same folder); the numbers here that come
from my own runs say so. Nothing is claimed that was not measured: "not
measured" means exactly that.

## What was already there (inventory, before any change)

| Piece | Where | Verdict |
|---|---|---|
| Session, profile, theme, version read natively while the engine starts | `core/session/session_vault.dart`, `SessionVault.kt` | Already at the floor: no network on the critical path |
| First frame held until the first screen has its essentials | `core/lifecycle/first_frame_gate.dart` | Fine |
| Home feed snapshot (10 page posts + 15 viewed, 7 days, user-scoped, atomic) | `core/query/query_snapshots.dart` | Works; nothing fetched ahead, pictures only cached once viewed |
| Pictures on disk by media key (LRU, 200 MB) | `core/media/media_disk_cache.dart` | Works offline for what was drawn once |
| Messages, outbox, drafts, flags | `core/storage/*` | Fine |
| Query layer (retry, policies, entity cache) | `core/query/*` | Memory only |
| Cached verification state | `core/session/verification_state.dart` | Already show-then-revalidate; never authorises |

Not there: any persisted copy of a GET answer (so Campus, Crew, own Profile,
Notifications, communities were empty offline and skeletons online), any
prefetch of the next feed page, any picture warm-up, any ETag store (the
architecture doc mentions one; it was never built).

## Baseline (before)

Phone: vivo I2208, profile/release builds. The lead's runs on the installed
dev release against the real dev API (see the measurements file): cold start
695-800 ms, Home painted at ~0.65 s, but the "Your communities" box is a
skeleton until ~4.6 s after launch, and offline it never fills. Cold start in
airplane mode: Home and Messages show; Campus, Crew, own Profile say offline
or "Something went wrong".

## Batches

### 1. One account-scoped store of GET answers, communities painted at the first frame

What: `ResponseVault` (interface in `meetifyy_api`) + `FileResponseVault` (app,
`core/storage/response_vault.dart`). `ApiClient.send` keeps the last good answer
of the GET requests listed in `core/network/offline_reads.dart` and serves it
only when the request failed with no answer at all (offline, no signal,
timeout). `ApiClient.kept` reads it from memory for a first paint;
bootstrap loads the account's joined communities before the first frame.

Rules held by tests (`response_vault_test.dart` in the api package and the
app; `kept_communities_test.dart`):
- an answer is owned by the account that asked; another account never reads
  it and the file is removed; an answer that lands after a switch is kept for
  the account that asked, never the new one;
- a server error, 401 or 403 is never replaced by a kept answer;
- deleted content is pruned from a kept answer exactly as from a fresh one
  (`GoneContent.prune`);
- corrupt, older-format or colliding files read as "nothing kept" and are
  deleted; writes are temp file + rename; a wipe drops writes still queued;
- bounded: entries over 384 KB are not kept, folder trimmed to 80 % of 160
  files / 8 MB, nothing older than 14 days is served;
- wiped on sign-out, an ended session and Settings > Clear cached data.

Never kept: auth/session/settings/devices/legal, chats (own store), the feed
(own snapshot), confessions, Instant Match, searches and later pages.

#### Batch 1, measured (lead's runs, perf APKs against the mock API at 600 ms latency; see `instant-startup-measurements.md`)

| | base | batch 1 |
|---|---|---|
| Home "Your communities" on a cold start | skeleton, real names about 0.3 s later | real names on the first frame, no skeleton, nothing moves |
| `am start -W` TotalTime | 1034-1358 ms | 1034-1358 ms (unchanged: the change is not on the critical path) |
| Offline cold start, Home communities box | empty | shows the last list |

The mock's own avatar decode makes the icons arrive 0.5-1 s after paint in
both builds; that is a mock effect, not measured on the real network.

### 2. Feed: one page fetched ahead, pictures warmed on disk, saved copy filtered (committed, NOT measured on the phone)

What: `home_feed_controller.dart` fetches the page after the one on screen once
the app is idle, so the end of the list finds it already there (no spinner)
and then fetches the next one; the saved copy now holds both pages (20 posts),
so a launch with no connection can scroll past the first screen. New
`feed_warm_up.dart` puts each post's first-picture thumbnail and its author's
avatar on disk, two at a time, never the full-size original and never a video;
`MediaLoader.warm`, `MediaDiskCache.contains`. The saved feed copy is filtered
through the deleted-content set on restore (CLAUDE.md 5c: it was not).
Tests: `test/features/feed/feed_ahead_test.dart` (8; the gone-content rule was
mutation-checked). Analyzer, import checks, `test/core`, `test/app`,
`test/features/feed`, `test/features/communities` and the api package tests green.
Not measured: bandwidth cost of the extra page (about one more feed page of JSON
per launch or refresh plus about 20 thumbnails), and the effect on scroll time.
Measure before shipping.

### 3. Offline states: Crew, own Profile, Campus hub, saved-copy signal (committed, tested, NOT on the phone)

- Crew (f37311bc): a first load that failed with no connection and nothing
  saved showed the red "Something went wrong" box. `loadFailedState`
  (`shared/errors/load_failed_state.dart`) now gives the offline state for a
  connection failure and keeps the error box with Try Again for a server or
  decoding failure. Used by the three Crew lists; other lists can adopt it.
- Own Profile (ea1b5d9e): own page, no connection, no kept answer: the header is
  built from the profile saved at sign-in (not written to the shared profile
  cache); somebody else's profile is never filled in this way. Posts still come
  from the kept answer when there is one.
- Campus hub (980b3a71): the hub asks for `/api/communities/campus?offset=0`, and
  `offset` was on the "later page" list, so offline it had nothing and showed
  `OfflineScreen`. `offset=0` and `page=1` now count as the first page. The
  suggested-people list (`/api/users/campus`) is still never kept, so offline the
  hub shows communities, events and activities only.
- Saved-copy signal (980b3a71): `ApiClient(onAnswer:)` reports for each kept
  request whether the server or the saved copy answered; `savedCopiesProvider`
  holds the paths currently on a saved copy (cleared on sign-out). The Campus hub
  uses it to refresh by itself when the connection returns. No visible label was
  added: where it would sit and how it would read is a design call.
- Tests: `load_failed_state_test` (2), two own/other Profile tests,
  `saved_copies_test`, an `onAnswer` test, the `offset` cases, and an end-to-end
  Campus hub test (online, offline from the saved copy, reconnect replaces it).
  Gotcha: a widget test must not await a Dio request or write real files in the
  test body (it deadlocks under fake async); pump instead, and use an in-memory
  vault.

### 4. Offline sweep: one offline message, retries that do not blink (owner, 2026-12-05)

Rules now in code:
- Every refused action says one thing, the centred "You're offline", through
  `OfflineGuard.refuseOffline()` (`core/network/offline_guard.dart`); nothing is
  sent, nothing optimistic happens, the draft or input stays. `check_code` refuses
  `notice(offlineMessage)` anywhere else. `refuseIfLost(error)` does the same for a
  submit that failed with no answer (Report, Confession, Event forms).
- A failure toast within 3 s of a change request that got no answer is turned into that
  same notice (`AppToasts`, fed by `ApiClient(onConnectionFailure:)`), so no screen's
  own "Couldn't ..." appears for a missing network.
- `NetworkFailure.message` is always "You're offline"; the platform text (host names,
  socket errors) is only in `detail`, for logs. No raw exception text can reach a screen.
- A list or page that failed with nothing saved uses `LoadFailed`
  (`shared/errors/load_failed_state.dart`): offline state for a connection failure
  (Try Again only when the device thinks it is online), "Something went wrong" for a
  server or decoding failure. Try Again turns into a spinner in place for at least
  0.6 s. The controller keeps its error while it retries, so the page never goes
  failure -> skeleton -> failure. `RetryPill` does the same for the pill-style pages.
- Pickers that start an upload (post media, event poster, support attachment, avatar,
  cover, group picture, crew cover) refuse offline before opening.

Table (before -> after). "Flicker" is content/failure -> skeleton or full spinner -> failure.

| Surface | Offline shows | Try Again does | Flicker |
|---|---|---|---|
| Home feed | saved copy; no copy: offline state | refresh in place, spinner on the button | y -> n |
| Saved posts | saved copy / offline state | same | y -> n |
| Notifications (All, Invitations) | offline state, or failure | same | y -> n |
| Follow requests | offline state / failure | same | y -> n |
| Conversations, Chat, Chat media | saved conversations and messages; else offline state | same | y -> n |
| Post detail | saved copy (GET kept), else offline state | same | y -> n |
| Shared (public) post | offline state | same (`skipLoadingOnReload`) | y -> n |
| Activity detail | saved copy now tried offline too, else offline state | same | y -> n |
| Crew: All, College, 1-on-1, Mine | offline state / failure | same | y -> n |
| Confessions (profile gate, feed) | offline state INSIDE the usual header | same | y -> n (page shape fixed) |
| Own profile | header from saved profile | n/a | n |
| Other profile | offline state / failure | refresh keeps the failure | n |
| Community page | saved community; Posts area: offline state, never an error | same | y -> n |
| Join requests (admin sheet) | offline state / failure | same | y -> n |
| Communities (mine, explore) | saved copy / offline state | `RetryPill` spinner | y -> n |
| Community search, Global search | offline state / failure card | `RetryPill` spinner | y -> n |
| College picker | offline icon + text | button reads "Retrying...", list kept | y -> n |
| Campus events | saved copy; a failure with nothing saved: offline state | same | y -> n |
| Campus hub, affiliation gate | saved copy; offline screen when nothing saved | none (reloads by itself) | n |
| Settings root | offline state above Log Out; categories and footer not built (no hidden animation) | n/a | n |
| Post, comment, like, follow, join, save, vote, delete, report, edit, upload picks | centred "You're offline", input kept | n/a | n |
| Messages | outbox, "Sending..." | automatic | n |

Not fixed or to check on the phone: see the final hand-off list (Settings sub-pages, Instant Match,
sign-in and sign-up forms, Instagram story panel, academic options retry, load-more footers,
message-level "Tap to retry").

## Left to do

Done and verified: batch 1 (unit tests, on the phone by the lead). Done and
tested but not on the phone: batches 2 and 3.

Next steps, in order:
1. Build a profile APK with batches 2 and 3 and run the lead's `startup_matrix.sh`
   plus a scroll-to-end check against the mock (latency on): confirm no request
   and no spinner at the end of page 1, check bytes fetched on a cold start, and
   look at Crew, own Profile and Campus offline (the mock's profile reply does not
   match the parser, so own Profile needs the dev build or a fixed mock reply).
2. Unread notifications badge starts at 0 and jumps: keep the last count
   (`/api/notifications/unread-count` is deliberately not in the vault; keep it
   in its own small value instead) and show it at once. Waits for the owner.
3. Settings (privacy, contact, notification preferences) are network-only: add
   `/api/users/me/settings` to the kept answers (account state the server
   decides on, so display only) or a read-only snapshot. Waits for the owner.
4. Low-memory and account-switch device runs (lead's rig has `trim-memory`); the
   switch is covered by tests only.

Open questions for the owner: whether Settings and the notifications badge may
be shown from a saved copy; whether the extra feed page per launch is acceptable
on mobile data (a Wi-Fi-only rule is easy to add); a stale-but-showing
indicator.

Ruled out / not done: a Drift database (the file stores measure fine at these
sizes), an ETag store, caching the feed through the vault, any native or
Android change, any backend change (none was needed).

How to resume:
- Perf APKs (profile, mock API, id `app.meetifyy.perf`, same debug key, so
  `adb install -r` keeps the sign-in): `perf-base.apk` (HEAD without batch 1)
  and `perf-b1.apk` are in the agent scratchpad and will be lost; rebuild with
  `ORG_GRADLE_PROJECT_meetifyy.devApplicationId=app.meetifyy.perf` and
  `ORG_GRADLE_PROJECT_meetifyy.devAppLabel=PERF` set in the environment around
  `tool/capped.sh 3600 -- flutter build apk --profile --flavor dev --target-platform android-arm64 --dart-define-from-file=config/mock.json --dart-define=MEETIFYY_MOCK_API=true --dart-define=MEETIFYY_PERF=true`.
  The build needs `src/dev/google-services.json` to hold a second client entry
  for `app.meetifyy.perf` (copy the first client, change its `package_name`;
  the file is git-ignored; restore the original afterwards).
- Mock: `node tool/parity/web_reference/mock_server.mjs --port 4000 --latency 600`
  and `adb reverse tcp:4000 tcp:4000`. For offline, stop the mock and enable
  airplane mode (`adb reverse` still reaches localhost in airplane mode).
- Measuring: `tool/perf/startup_matrix.sh <package> 3 cold offline`, `tool/perf/settle.py`.
  Only one Gradle build at a time; `./gradlew --stop` after; never `pkill -f`.
