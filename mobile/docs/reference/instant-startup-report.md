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
