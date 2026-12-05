# Instant start-up: measurements

Numbers for the instant-startup work (the design and findings are in
`instant-startup-report.md`). Every row below was taken on the vivo I2208,
signed in, against the real dev API, with the installed dev release
(`app.meetifyy.dev`, 2.0.1+5 plus Shorebird patch 3). Nothing was reinstalled.

## Tools

- `tool/perf/startup_matrix.sh <package> [runs] [cold warm trim offline]`
  - Read-only: it never installs, clears data or signs in or out.
  - Takes `am start -W` TotalTime for every launch.
  - Records cold and offline launches on screen.
  - Always turns airplane mode back off, even when interrupted.
  - Recordings go to `/var/tmp/meetifyy-perf/<time>-<package>/`.
- `tool/perf/settle.py <video>` reads a recording and reports:
  - `first_change_ms`: the first frame that differs from the first one;
  - `settled_ms`: the last frame that still changes, which is when the screen stopped moving;
  - every change over the threshold, so a late pop-in shows up as its own spike.

  Use `--threshold 0.4` to catch small changes such as one row of the
  communities box. The recording starts 0.8 s before the launch, so subtract
  800 ms from its times.
- `tool/parity/web_reference/mock_server.mjs --latency <ms> --jitter <ms> --fail-rate <0..1>`:
  a slow or flaky network on demand, for a debug build that uses the mock API.

## Baseline (before), 2026-12-05

| | TotalTime (ms) | Home painted | Screen settled |
|---|---|---|---|
| cold, online (3 runs) | 789 / 695 / 800 | ~0.65 s after launch | **~4.6 s**: "Your communities" is a skeleton until then |
| warm resume (3) | 155 / 231 / 130 | already there | — |
| after `trim-memory RUNNING_CRITICAL` (3) | 119 / 150 / 135 | already there | — |
| cold, airplane mode (2) | 928 / 767 | ~0.8 s | never: the communities box stays empty or skeleton |

Read from `cold-1.mp4` (times measured from the recording start):

| time | what is on screen |
|---|---|
| 0.75 s | the native splash logo appears |
| 1.45 s | Home: composer, feed from the snapshot, communities **skeleton** |
| 5.4 s | the real communities replace the skeleton, a visible pop-in |

So the feed is already instant. The one visible wait on a cold start is the
communities box: about 4 s online, and forever offline.

## User state that does not survive a cold start offline

Audited from `lib/`, without changing any code.

| state | stored on the phone? | offline cold start shows |
|---|---|---|
| session, own profile (incl. verification, college, introduction) | yes, SessionVault (Keystore) | correct |
| theme | yes | correct |
| feed (20 posts) | yes, query snapshot | correct |
| messages, outbox, drafts | yes, file stores | correct |
| push opt-in dismissed, welcome and profile-completion flags, deletions | yes, LocalFlags | correct |
| **My communities** | no | missing on Home |
| **Settings** (privacy, contact, notification preferences) | no, `SettingsController` is network-only | Settings cannot load |
| **Campus hub, affiliation, campus communities** | no | "You're offline" |
| **Crew** (discover, my activities, saved) | no | "Something went wrong": an error, not the offline state |
| **Unread notifications badge** | no | 0 until the network answers, then it jumps |
| Notifications list, Saved posts, Confessions | no | empty or offline |
| Own profile *page* (posts grid) | the header is, from the session profile; the grid is not | "You're offline" |

Not measured yet:
- a resume after more than 10 minutes in the background (run `warm` by hand after leaving the app);
- switching accounts;
- an expired session;
- a cold start from a push.

## After

(Filled in once the instant-startup build exists, using the same commands.)
