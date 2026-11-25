# Roadmap and workflow

## 1. Recommendation

**Build a thin foundation first, then go screen by screen, with a review gate at
the end of every phase and a sign-off on every screen.**

The owner's starting idea (screen by screen, each reviewed when done,
placeholders for anything not ready) is right about *how work should be
reviewed*: small, visible, one screen at a time. It is incomplete about *what
has to exist before the first screen can be judged*. Three facts from the
inventory decide it:

1. **The same pieces sit under every screen.** The header, bottom nav, page
   transitions, `DragSheet` (34 users), `Avatar` (50), `Skeleton` (30),
   `ConfirmModal` (20), `Menu` and `GlassPill` (16 each), the API transport with
   its refresh rules, the session, the theme and the keyboard behaviour. Built
   inside the first screen that needs them, they get shaped by that one screen
   and then rebuilt or forked by the next. That is the rework the owner wants to
   avoid.
2. **"Feel" is mostly cross-cutting.** Transitions, back behaviour, the system
   bars, the keyboard slide, sheet physics, press feedback and text rendering are
   what make the app feel like the Capacitor app. None of them belongs to a single
   screen, and a screen cannot pass its parity check until they are right.
3. **Pure foundation-first has its own failure:** weeks of infrastructure with
   nothing for the owner to look at, and abstractions designed in the abstract.

So the foundation is kept **thin and visible**: Phase 1 ends with a real app on
the phone (opening screen, login, the shell, transitions, theme switch) that the
owner can judge, and Phase 2 ends with every shared component on a device-side
Component Lab next to its web original. After that, screens are built one at a
time in dependency order, exactly as the owner proposed, each with its own
reference capture, parity check and sign-off. Components used by only one screen
are built with that screen, never ahead of it.

## 2. Phases

Each phase ends at a **gate**: the owner reviews on the device, and the next
phase starts only when the owner says so. Sizes are relative effort (S, M, L, XL),
not dates.

| Phase | Scope | Exit criteria (gate) | Size |
|---|---|---|---|
| **P0 Toolchain and skeleton** | Install the pinned Flutter SDK (`~/.local/flutter`, using the existing Android SDK and JDK); fontTools for the font tool; create the workspace, the app (flavours, development id D-032) and the three package skeletons; lints, import checker, `.gitignore`, config examples; Android manifest (permissions, portrait, App Links, FCM defaults), launcher icons, splash colours, notification icon; font and icon generators (shell icons first); token checker. Spike **S1**. | A profile build runs on the I2208 **beside** the Capacitor DEV APP; analyzer clean; tools produce fonts/icons; docs updated. | M |
| **P1 Core platform and walking skeleton** | `meetifyy_api` transport + auth + version endpoints (tested); session (credential store, local-first boot, refresh, reset); spike **S2** and `meetifyy_realtime` core; tokens, theme, typography, `MeetifyyIcon`, `Pressable`, page background; router, guards, shell (header, drawer, bottom nav, FAB slot), slide/centre transitions, back handling, `PlaceholderScreen` on every route; edge-to-edge bars, keyboard lift, splash + first-frame gate, start-up marks, lifecycle, connectivity, version gate (wall + nudge), theme controller + reveal. **Screens built for real:** App opening screen, Login. | **G1:** owner signs in on the Flutter app and judges the opening screen, login (incl. keyboard), shell, drawer, icons, transitions, theme switch, bars in both themes; cold-start numbers vs the Capacitor perf build. | L |
| **P2 Design system and shared components** | Every `meetifyy_ui` component with goldens (DragSheet physics, dialogs, menus, toasts, pull-to-refresh, collapsing header, tabs, inputs incl. OTP, states, skeleton, avatar frame, glass pill); query toolkit (paged lists, entity cache, optimistic updates, snapshots); shared domain widgets used across features (user avatar, badges, follow button, rich text + mention input, network image after spike **S3**, image viewer, share sheet shell, report/block/unfollow/confirm, user list sheet, gate host + gates, sign-out cover, offline notice, notification island shell, emoji picker); dev **Component Lab**. | **G2:** owner reviews the Component Lab on the device beside web references (light/dark, text scale 1.0/1.3/2.0). | L |
| **P3 Auth** | Sign-up (6 steps, finishing, resume, avatar picker + cropper), forgot password, profile completion, verification sheet content. | **G3:** a new account can be created on the dev API end to end; screens signed off. | L |
| **P4 Home and posts** | Home feed (snapshot, paging, pull-to-refresh, chrome auto-hide, communities strip), composer (expand motion, mentions, polls, media upload pipeline incl. video posters), post card (media grid, polls, link previews), post detail + comments + reply dock, saved, share/report/delete, viewed tracking; video pool after spike **S5**; video viewer. | **G4** | XL |
| **P5 Profile and social graph** | Profile (own/other, private), cover editor, followers/following sheets, follow requests, share profile. | **G5** | M |
| **P6 Messages** | Conversation list, DM and group chat (bubbles, swipe-to-reply, context menu, reactions, reply/forward/unsend, attachments, voice record/play), typing/read state, outbox + Drift store + catch-up, details/gallery/group admin, invite links `/g/`, new message; realtime sync for messaging; spike **S4**. Two sub-gates: **G6a** list + DM chat, **G6b** groups, details, voice. | **G6a, G6b** | XL |
| **P7 Notifications, search, push, links** | Notifications (tabs, grouping, invitations, follow requests), notification island wiring, push (permission, registration, channels, tap routing), App Links, global search + results. | **G7:** push from a second account arrives and routes correctly in foreground/background/killed. | L |
| **P8 Communities** | List (Yours/Explore), search, detail, create, admin, members, moderation, share. | **G8** | L |
| **P9 Campus** | Hub, affiliation flow, directory, campus communities, events (+ form), confessions. | **G9** | L |
| **P10 Crew and Instant Match** | Find your crew, activity detail (+ discussion, RSVP, invites, lifecycle), create activity, crew search; Instant Match sheet, searching, popup, match chat. | **G10** | XL |
| **P11 Settings** | All panels, devices, blocked contacts, verification camera, help hub + support request, delete account, clear cached data, push settings. | **G11** | L |
| **P12 Hardening and release** | Instagram Stories channel; Capacitor credential import (Q-02); accessibility pass (TalkBack, 2.0 text); performance pass (start-up, frames, memory, APK size; spike **S6**); Sentry release + symbols; obfuscation/R8; playtest AAB; cutover plan (ids, signing, version nudge); full regression on device. | **Release candidate approved by the owner.** | L |

### Order and dependencies

```
P0 ─► P1 ─► P2 ─► P3
                └─► P4 ─► P5 ─► P6 ─► P7 ─► P8 ─► P9 ─► P10 ─► P11 ─► P12
```

- Home (P4) comes first among the main screens because it is the most-seen
  screen and it builds the post card, media grid, composer and upload pipeline
  that Profile, Communities, Saved and Search reuse.
- Messages (P6) follows Profile because chats embed user, post, community and
  activity previews.
- Notifications and push (P7) come after the screens they route into exist;
  until then, intents route to placeholders.
- Communities, Campus and Crew reuse the feed, profile and messaging pieces.
- Settings is last because most panels reuse earlier components (avatar picker,
  cropper, reauth, OTP, academic selection). Its order can move up if the owner
  prefers.

## 3. The per-screen loop

1. **Read** the web sources listed in [04-structure.md](04-structure.md) for the
   screen, and list its states (loading, empty, error, offline, populated, long
   content, permission/eligibility) in PROGRESS.md.
2. **Capture the reference**: screenshots of each state on the Capacitor DEV APP
   in light and dark, and a screen recording of its motion (§5).
3. **Build** data → application → presentation, using only design-system tokens
   and components; tests alongside.
4. **Verify**: analyzer and import check clean; unit/widget tests; goldens where
   it adds a component; side-by-side screenshots per state and theme; motion
   frames; text scale 1.3 and 2.0; profile-mode frame stats for scrolling screens.
5. **Document**: PROGRESS.md (done, evidence, any deviation), DECISIONS.md if
   something was decided.
6. **Review**: show the owner the side-by-side images and the screen on the phone;
   fix what they find; mark it done only after their sign-off.

## 4. Placeholders

Any route or entry point whose screen is not built yet opens a
`PlaceholderScreen` (design-system component) showing the screen's name, the
feature that is missing and the phase that delivers it. Navigation, back
behaviour and transitions still work around it. Every placeholder in use is
listed in PROGRESS.md and removed in the phase that replaces it. No placeholder
ships in a release build (a test enforces it at P12).

## 5. How parity is verified

| What | How |
|---|---|
| Reference screens | The Capacitor DEV APP on the I2208, signed in by the owner: `adb exec-out screencap` per state, both themes, saved under the git-ignored `mobile/.parity/<screen>/<state>-capacitor-{light,dark}.png`. |
| States the dev data cannot show | The web dev build in Chrome at the phone's exact viewport (393 × 873 CSS px, DPR 2.75: the same Chromium engine as the WebView) against `tool/parity/mock_api` fixtures; or the Capacitor live APK against the same mock (this replaces the installed DEV APP, so only with the owner's permission). |
| The Flutter side | The dev flavour on the I2208 against the dev API, or against the mock API through `adb reverse` (debug builds only allow plain HTTP to localhost). |
| Comparison | `tool/parity/compare.py` aligns the pair and produces side-by-side and difference images per state; differences beyond anti-aliasing are fixed or recorded with a reason. |
| Motion | `adb shell screenrecord --size 720x1604` of the same gesture on both apps, `ffmpeg` to frames, compare positions/opacity per frame (target: within one frame at 60 Hz). |
| Responsiveness | Goldens at 320/360/393/412/600 dp × text scale 1.0/1.3/2.0; on the device at a larger font size (changing the phone's font setting only with the owner's OK; restored afterwards). |
| Performance | Profile/release builds only; `am start -W` cold starts (interleaved runs, same data) and `tool/perf/frame_stats.py`; compared with the Capacitor perf build's published numbers (`docs/MOBILE_APP.md` §6). |

## 6. Working constraints on this machine

- **Every `flutter test`, analyzer run and build goes through `tool/capped.sh`**
  (a memory cap per command, default 1800 MB): an uncapped runaway test made
  the kernel kill the whole terminal twice on 2026-11-25 (R-22). Agents too.

- ~7 GB RAM: one heavy job at a time (Gradle build, `build_runner`, full test
  suites, the analyzer on the whole workspace); no full suites while a build
  runs; scratch databases on disk, not in `/tmp` (tmpfs).
- The Capacitor DEV APP stays installed and signed in for reference captures.
  Never `am force-stop` it within ~3 s of a launch (refresh-token replay signs it
  out).
- No Mac: iOS is kept compiling in principle but is not run (R-07).

## 7. Review cadence

- **Per screen:** sign-off after the side-by-side review.
- **Per phase:** a gate review on the device, with PROGRESS.md summarising what is
  done, what deviates and what is next.
- **Decisions the owner must make** are collected in RISKS_AND_ISSUES.md (Q-xx)
  and asked at the gate where they become blocking, not before.
