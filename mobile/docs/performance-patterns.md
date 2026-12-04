# Slow patterns found in more than two places

Each was measured on a phone, not guessed. The audit checks every screen and
shared component against this list; new code should not bring one back.

| # | Pattern | Why it is slow | Use instead | Found in |
|---|---|---|---|---|
| 1 | Reading the keyboard's height in a page's `build` (`KeyboardInset.of`, `viewInsetsOf`, `MediaQuery.of`) | The page and its whole list rebuild on every frame the keyboard moves | `KeyboardPadding`, `KeyboardWatcher` | Search, community search, Crew search, Messages, New message, chat, chat input, Settings, activity, Instant Match, event form, college email, confession composer, handle setup |
| 2 | Pages rebuilt by every navigation | go_router hands out a new widget for every page on the stack | `MeetifyyPage.keep` | Every page |
| 3 | `ClipRRect` around a picture | A stencil pass per picture on OpenGL phones | `RoundedImage` | Avatars, community avatars, post media |
| 4 | A live page gradient | Computed for every pixel of every frame | `PageGradient.paintOf` | Home, Notifications, drawer (still live) |
| 5 | A wrapper put around a page (or list) only while it animates | The subtree leaves the tree and comes back, and everything in it rebuilds | Always keep the wrapper, idle | Every page beneath another (`delegatedTransition`) |
| 6 | An endless animation (shimmer, spinner, pulse) without its own layer, or with its own clock each | The page around it is painted again on every frame, once per clock | `RepaintBoundary` around the moving part; the skeletons' shared clock | Skeleton, spinner, avatar placeholder, typing dots |
| 7 | Animating a font's weight or size | Inter is a variable font: every step is a new version, laid out from scratch | Cross-fade two fixed labels; animate colour only | Bottom bar labels |
| 8 | A page painted as one block | One small change paints everything again | A `RepaintBoundary` per section | Campus, skeleton lists, comments |
| 9 | A timer that redraws while nothing shows it | The phone draws a frame every second at rest | Tick only while visible | Instant Match chat |
| 10 | An animation that starts before its slow first frame | It jumps ahead by that frame | Start once the content is drawn, or `SteadySimulation`; for a route, the `SteadyRoute` mixin | Post composer, theme switch, every page, sheet, menu and viewer |
| 11 | Back and menu buttons inside the loaded content | They wait for the server | One header kept across loading, error and loaded (`CoverHeaderBar`) | Profile, community, activity, event, community about |
| 12 | A page that gets shorter than its scroll position | Its scroll listeners never hear of the correction, so a folded cover stays folded | `SettlingScrollPhysics`, the default for pages | Every scrolling page |
| 13 | A picture tile made at the screen's density and stretched with `drawImageNine` unscaled | Its corners come out 2–3 times too big (a circle inside every menu) | `GlassPainter._drawNine` | Menus, pills |
| 14 | A page with saved content builds every row of its first screen at once | One frame of 50–80 ms before anything can move | `StagedList`, part of every page's scroll behaviour: rows over a few frames | Notifications, Saved, Directory, Confessions, Events |
| 15 | `ImageFiltered` blur over a page that scrolls | Impeller keeps no finished picture: the blur is made again every frame (15–29 ms) | `BlurredImage`: blurred once, small, then stretched | Activity page, new activity |
