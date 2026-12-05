# Offline sweep on dev patch 5 (development 9ad1ea3c), I2208, airplane mode
| surface | action | result |
|---|---|---|
| Post detail | like | OK: centred "You're offline" toast |
| Post detail | Save | OK: centred toast |
| Post detail | send reply | BAD: no feedback at all; the text stays, nothing says it was not sent |
| Report sheet | Submit Report | BAD: raw Dio text in red, "The connection errored: Failed host lookup: 'dev-api.meetifyy.app' ..." (leaks the host, not friendly) |
| Composer | Publish post | OK: centred toast, text kept |
| Composer | Attach image | OK: the gallery picker opens (local) |
| Messages | list, open a chat | OK: saved copy, including the photo |
| Chat | send a message | OK (outbox): bubble shows "Sending..."; check it is delivered on reconnect |
| Campus, own Profile, Notifications | open | OK: saved copy (Campus "You may know" is empty: suggested people are not kept) |
| Crew | open | "No activities yet": check online whether it is really empty |
| Settings | open | BAD: only "Log Out", the whole list is missing, and no offline state (Settings is network-only; waiting on the owner's decision) |
| Settings | page | uiautomator cannot reach idle on it: probably an endless invisible loader |
| Search | type | OK: "You're offline, connect to the internet to search" |
| Notifications | Follow | OK: centred toast |
| Someone else's profile (not visited) | open | OK: offline state |
| Confessions | open | BAD: bare black page, no header, 'Couldn't open Confessions.' |
| Confessions | Try again | BAD: flicker (error page -> header + 3 skeleton cards in one frame -> error); tf_strip.png |
| Campus Events | open | OK (corrected): 'No upcoming events yet' is also what it shows online, so offline was a correct saved copy |
| Campus Communities | open | OK: saved copy |
| Community page (Hello) | open | BAD: 'Something went wrong / Could not load posts / Try Again' under the header |
| Community page | Try Again | OK: no flicker (page holds still), but no visible feedback that it tried |
| Crew | Create, Instant Match | OK: centred toast |
| Community page | open | BAD (owner): shows 'Something went wrong' AND 'You're offline' together |
| Own post | Delete (confirmed) | OK: centred toast, the post stays (toast comes only after the confirmation sheet) |
| Profile share sheet | open | OK: saved chats listed |
| Home | pull to refresh | OK: ring, feed stays, springs back (~0.6 s), no flicker |
| Chat | after reconnecting | OK: the queued "offline msg" was delivered (Sent) |
| Crew "All" | online | also "No activities yet": the offline view was a correct saved copy |
