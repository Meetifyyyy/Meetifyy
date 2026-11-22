# Home, posts, composer, post detail and saved — measured reference

Measured 2026-11-22 from the shipped Capacitor bundle (`frontend/android/app/src/main/assets/public`) running offline in headless Chrome (`tool/parity/web_reference/capture.mjs`, 393 × 876 CSS px, DPR 2.75, insets 30 / 48).

## 1. Home feed (`/home`)

- **Column (`Feed.module.css`):** starts at `x = 8`, width `377` (`393 - 16`), `top = 86` (`30` status inset + `56` header), vertical gap `8 px` (`0.5rem`), bottom padding `40 px` (`2.5rem`) plus bottom nav clearance (`52 + navInset`).
- **97 % scale (`zoom: 0.97`):** `.postComposerWrapper`, `.card` (`HomeCommunities`), `.post`, and `.treeRoot` (`CommentNode`) all apply `zoom: 0.97` on the web; effective dimensions below reflect the measured screen pixels (`0.97 × CSS value`).
- **Verification banner (`VerificationGate`):** shown above the composer when `!currentUser.isVerified` (`"Verify your account to create posts."`, tappable card opening `VerificationSheet`, D-086).

## 2. Post Composer (`PostComposer.jsx`)

- **Collapsed card:** `rect = [8, 86, 377, 71.83]`, radius `24` (`23.28` effective), padding `16 × 0.97 = 15.52`, background `--color-bg-white` (`#FFFFFF` light / `#202020` dark) with top 22 px white sheen (`rgba(255,255,255,0.9 → 0)` light, `0.045 → 0` dark), `1 px` border (`rgba(41,37,36,0.06)` light / `rgba(255,255,255,0.07)` dark), top inset rim (`rgba(255,255,255,0.95)` light / `0.08` dark).
- **Top row:** avatar `38.8 × 38.8` (`40 × 0.97`) at `(24.52, 102.52)`, gap `13.2` (`0.85rem × 0.97`), input at `x = 76.5`, placeholder `"What's on your mind?"` (or `"Ask a question?"` when poll active) at `15.52 px / w450 / lh 24.83 px`.
- **Expanded actions row (`y = 147.12`, height `38.78`):**
  - Left icon buttons (at phone width `≤ 380 px` inline container, labels hide and buttons are `36.86 × 32.97` circles): Image `(24.52, 151.96)`, Video `(63.69, 151.96)`, Poll `(102.86, 151.96)`, icon `18.42 px`; plus attachment counter `N/6` pill when media is attached.
  - Right controls: character progress ring (`22 × 22`, shown when `chars > 0`, numeric remaining/over count shown from `1800 / 2000` chars) and `"Post"` pill button (`minWidth: 62.08`, `height: 34.92`, radius `9999`, `--color-primary`, `13.58 px / w600`, white text, `0.45` opacity when disabled).
- **Poll editor (`PollEditor.jsx`):** 2 to 5 options, max `100` chars per option (counter shown when `≤ 30` chars left), `40.74 px` height inputs (`radius: 11.64`), dashed `"Add option"` button (`height: 38.8`), footer with problem/hint text (`"Add at least two options"` / `"Each option needs to be different"` / `"Up to 5 options · one vote each"`) and `"Remove poll"` button.

## 3. Your Communities strip (`HomeCommunities.jsx`)

- **With joined communities (`rect = [8, 165.83, 377, 127.58]`):**
  - Same glass card shell as composer (`radius: 23.28`, padding `10.1 top, 8.5 bottom`).
  - Header row: `"Your communities"` at `(24.52, 180.53)`, `13.19 px / w600`; `"See all"` at `(329, 176.91)`, `12.42 px / w600`, `--color-primary`.
  - Horizontal strip: up to 10 most-recently-active joined communities; each item `62.08 × 79.06` (`64 × 0.97` wide), padding `5.82`, gap `3.88`, `CommunityAvatar` `50.44 × 50.44` (`52 × 0.97`), 1-line ellipsis name `10.67 px / w500` (`--color-text-muted` light, `#FFFFFF` dark).
- **Empty prompt (`shown.isEmpty`):** tappable card (`padding: 13.2 × 15.52`) with `40 × 0.97` primary soft circle (`Users` icon `20`), `"Find your communities"` (`14.28 px / w600`), `"Join a few and their posts show up here."` (`12.73 px / w400`), and trailing `ChevronRight` (`18`).

## 4. Post Card (`Post.jsx`, `PostActions.jsx`, `MediaGrid.jsx`, `PollCard.jsx`)

- **Card container:** `x = 8` on Home (`width = 377`), `x = 12` on Saved (`width = 369`), flat in Post Detail (`padding: 16 × 13.6 × 12`, bottom hairline). On lists: `radius: 23.28`, `padding: 15.52`, `--color-bg-white`, `1 px` `--color-border-light`, bottom margin `4 px`.
- **Header (`height = 38.8`):**
  - Avatar `38.8 × 38.8` (`40 × 0.97`), gap `11.64`.
  - Display name `15.05 px / w600`, optional `CollegeRepresentativeBadge` (`17.45 × 17.45`).
  - Subtitle row (`marginTop: 1 px`): either community link (`12.42 px / w700`, `--color-primary`) or `@username` (`11.64 px / w500`, `--color-text-muted`), followed by `·` and `timeAgo` (`11.64 px / w500`).
  - Options button (`32.97 × 32.97` circle at right edge, 2-line menu icon `16.48 px`): opens `PopoverMenu` (`size: sm`) with `Save` / `Unsave`, `Delete post` (danger, when `canDelete || isOwnPost`), and `Report` (when `!isOwnPost`).
- **Body text:** `15.52 px / w450 / lh 24.83 px` (`16 px × 0.97`), normalized (`\n{3,} → \n\n`), truncated on list cards at `300` chars or `8` lines with inline `"See more"` / `"See less"` toggle; never truncated in Post Detail (`isDetailed: true`). Renders `@mentions`, `#hashtags` (`--color-primary`), and shortened clickable URLs (`urlLimit: 35` in list, `50` in detail).
- **MediaGrid:**
  - Single image/video: rounded `19.4 px` (`20 × 0.97`), aspect ratio clamped to `[0.6, 2.2]`, height clamped to `[100, 550]`.
  - Multi-item carousel (2–6 items): horizontal snap list, gap `5.82 px`, row height ratio `clamp(0.92 / widestAspect, 0.418, 1.2) × width`, each tile width `min(rowHeight × aspect, 0.92 × width)`, radius `19.4 px`.
- **LinkPreviewCard:** `1 px` `--color-border-light`, radius `11.64 px`, `--color-bg-main`, thumbnail `106.7 × 112.7` on the left, body padding `10.1 × 13.2`, uppercase site (`10.86 px / w600`), 2-line title (`13.66 px / w600`), 2-line description (`12.11 px / w400`).
- **PollCard:** choice rows (`minHeight: 42.68`, radius `11.64`, `1 px` border, `15.52` radio ring, `13.97 px / w500` label) before voting; result bars after voting (fill bar scaled by percentage share, check circle on viewer's choice, bold leader & viewer text, tabular percentage on right, footer `"18 votes · You voted"` or `"18 votes · Choose one to see results"` at `12.11 px`).
- **PostActions (`height = 40.73`, `marginTop = 7.76`):**
  - Left `GlassSurface` pill (`engageGroup`, height `40.73`): Like button (thumbs-up `17.45 px` + tabular count `13.19 px / w600`, primary blue when liked with pop scale keyframe) + Comment button (speech bubble `17.45 px` + count `13.19 px / w600`). Wrapped in `FadeEarly` for centre page transitions.
  - Right `GlassSurface` circle (`40.73 × 40.73`): Share forward-arrow button (`17.45 px`), opening `ShareSheet`. Wrapped in `FadeEarly`.

## 5. Post Detail (`/post/:id`) & Public Shared Post

- **Top bar:** `paddingTop: statusInset + 12`, `paddingHorizontal: 13.6`, `paddingBottom: 12`, bottom hairline; back button (`36 × 36`, `ChevronLeft` `20`), title `"Post"` (`19.2 px / w700`).
- **Detailed post:** full unclipped text, media/poll/link preview, exact timestamp row (`"2:16 AM · Nov 22, 2026"`, `12.8 px`, `--color-text-muted`, `paddingBottom: 12`), action row, bottom hairline.
- **Comments (`CommentNode.jsx`):**
  - Two-level flattened Instagram-style threads (`zoom: 0.97`).
  - Avatar `38.8 × 38.8`, gap `7.76 px`; reply indent `46.56 px` (`48 × 0.97`).
  - Header line: display name (`14.55 px / w600`), optional rep badge, `@username` (`14.55 px / w400`, muted), `·`, `timeAgo` (`14.55 px / w400`, muted), trailing `MoreHorizontal` (`15.5 px`) opening comment options (`Delete`, `Report`).
  - Body: optional `@replyTo` prefix (`--color-primary`, `w500`), rich text (`15.52 px / w450 / lh 24.83 px`), truncated at `220` chars / `5` lines.
  - Actions row: Like button (`minWidth: 42.68`, thumbs-up `14.55 px` + count `12.42 px / w600`) and `"Reply"` button (`12.42 px / w600`).
  - Thread toggle: `"View N reply/replies"` / `"View N more replies"` (5 per tap) / `"Hide replies"` (`12.42 px / w600`, muted).
- **ReplyDock (`ReplyDock.jsx`):**
  - Docked to bottom, lifting with `KeyboardLift` (`KeyboardInset`); solid bottom strip (`--color-surface-screen`) with top hairline.
  - Optional `"Replying to @username"` bar with `×` clear button; character counter shown from `400 / 500` chars.
  - Pill bar (`minHeight: 48`, radius `24`, `padding: 4`, `--color-bg-soft`, `0.75 px` `--color-border`): user avatar `38 × 38`, `MentionInput` (`"Post your reply..."` or `"Reply to @username…"`), and animated `32 × 32` circular primary send button when text is non-empty.
- **Signed-out Public Post (`PublicPostPage.jsx`):**
  - Fetches `GET /api/share/post/:id` (public flag) and stores redirect intent `/post/:id`.
  - Card (`radius: 16`, `padding: 18`, `--color-bg-white`, `1 px` `--color-border`): 52 px avatar, author name (`17 px / w700`), `@username · in Community` (`15 px`, muted), body text (`17 px / lh 1.6`), gallery mosaic (1–3 images + `"+N more photos"` caption), video note (`"This post contains a video."`), read-only poll options list, share targets row, and sign-in CTA footer (`"Join Meetifyy"` primary → `/signup`, `"Sign in"` secondary → `/login`).

## 6. Saved (`/saved`)

- **Header:** sticky top bar (`padding: 9.6 × 12.8`, bottom hairline, bottom radius `16`), `36 × 36` rounded-12 soft back square (`ChevronLeft` `20`), `"Saved"` title in `Changa One` (`25.6 px / w400`), and right view-mode toggle pill (`List` compact vs `Grid` expanded, `32 × 30` buttons inside a `4 px` padded `--color-bg-soft` rounded-12 group).
- **Body:** `padding: 4 × 12 × 12`; displays bookmarked posts (`GET /api/posts/bookmarks`) in expanded (`PostCard` list, `gap: 24`) or compact (`36 px` avatar, display name, `@username`, 80-char text preview rows inside a bordered card) mode, plus empty state (`64 px` soft circle with `Bookmark` `32`, `"Nothing saved yet"`, `"Tap the bookmark icon on any activity or post to save it here"`).
