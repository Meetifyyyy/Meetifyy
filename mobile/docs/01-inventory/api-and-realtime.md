# API and realtime integrations

What the app calls, from `frontend/src/core/api/endpoints.js` (963 lines) plus
direct `/api/` calls found by searching the frontend. Contracts for each route
are in `docs/BACKEND_AND_API.md` §10. The Flutter client's endpoint classes
(`packages/meetifyy_api/lib/src/endpoints/`) mirror these modules one-to-one, so
a reviewer can compare them side by side.

---

## 1. Transport behaviour (what every request does)

| Behaviour | Detail | Source |
|---|---|---|
| Base URL | The configured API origin; no runtime probing in the app (the website's same-origin failover proxy does not apply). | `platform/capacitor/apiOrigin.js` |
| Native identity | `Origin: https://localhost` (implicit in the WebView; explicit in Flutter). | `auth.controller.ts` |
| Auth headers | `Authorization: Bearer <access>`, `x-session-id: <sessionId>`. No CSRF header (native path). | `core/api/transport.js` ~550–620 |
| Access token reuse | Stored with its expiry; used at launch only with > 2 min left; otherwise refresh first. | `platform/capacitor/sessionSource.js` |
| Refresh | `POST /api/auth/session/refresh` `{ refreshToken }`, optionally `includeProfile: true` at launch (the next `GET /api/auth/session` is answered from it once, within 15 s, while the refresh token is unchanged). Single flight; deadline; recovery credentials never rotate. On 401 → sign out locally. | `core/api/transport.js` ~285–420, ~531 |
| Retry after refresh | A request that got 401 is retried once with the renewed token/session id. | `transport.js` ~839–870 |
| ETag | Last ETag per URL; `If-None-Match`; 304 → stored body. | `core/api/etagCache.js`, `transport.js` ~580, ~807 |
| Idempotency | `Idempotency-Key` on creates when `VITE_IDEMPOTENCY_KEYS` is on. | `shared/lib/idempotencyKey.js`, `transport.js` ~621 |
| Timeouts | Per call where set (e.g. delete post 12 s); signup has a deadline because it waits on the mail provider. | endpoints, `AuthContext.jsx` |
| Error codes | Reported through `onApiErrorCode` → gates (legal, suspension, deletion, verification, reauth). React Query never retries a 4xx. | `transport.js`, `shared/api/apiClient.js` |
| Public paths | Routes callable without a session (`PUBLIC_PATHS`, `BEARER_PATHS`, `SAFE_METHODS`). | `core/api/paths.js` |
| Media URLs | Public vs private keys, thumbnail variants, private media signed in bulk. | `core/api/media.js` |

## 2. Auth and account flows

| Flow | Calls (in order) |
|---|---|
| Log in | `POST /api/auth/login` `{ identifier, password, timezone }` → body `{ accessToken, refreshToken, expiresIn, sessionId?, user, … }` → store tokens (awaited) → signed in. |
| Launch (local-first) | Saved account + stored refresh token → show that account at once → when foreground, refresh (`includeProfile`) → `GET /api/auth/session` answered from it. A refusal tears everything down; offline keeps the cached account. |
| Sign up | `GET /api/auth/check-username`, `GET /api/auth/check-email` (live) → `POST /api/auth/signup` → (resend: `POST /api/auth/signup/resend`) → Supabase GoTrue `POST {SUPABASE_URL}/auth/v1/verify` `{ type: 'signup', email, token }` with the anon key → `POST /api/auth/sync` (profile first) → `POST /api/auth/session/adopt` `{ refreshToken }` with `{ bearer: <supabase access token> }` → `PATCH /api/users/me` (gender, avatar…) with the same bearer → `POST /api/auth/events/welcome`. |
| Forgot password | `POST /api/auth/request-password-reset` (always `{ sent: true }`); the reset itself happens on the website. |
| Change password | `POST /api/auth/change-password` (then `POST /api/auth/events/password-changed`); other sessions are revoked server-side. |
| Reauthenticate | `GET /api/account/reauth` (methods) → `POST /api/account/reauth/password` or `POST /api/account/reauth/code` + `POST /api/account/reauth/code/verify` → `reauthToken` used by email/college/deletion calls. |
| Email change | `GET /api/account/email`, `POST /api/account/email/otp`, `POST /api/account/email/verify`. |
| College affiliation | `GET /api/campus/affiliation`, `POST /api/campus/affiliation/otp`, `POST /api/campus/affiliation/verify`, `DELETE /api/campus/affiliation`, `GET /api/academics/colleges`, `GET /api/academics/catalog`, `POST /api/auth/request-college`. |
| Account deletion / recovery | `POST /api/account/delete/request-otp`, `POST /api/account/delete/confirm`, `GET /api/account/deletion-status`, `POST /api/account/recover/request-otp`, `POST /api/account/recover/confirm`. |
| Sessions (Devices) | `GET /api/auth/sessions`, `DELETE /api/auth/sessions/:id`, `POST /api/auth/sessions/revoke-all { scope: 'others' }`. |
| Log out | `POST /api/auth/session/logout { refreshToken }` → unregister push device → clear local state. |
| Verification (selfie/ID) | `GET /api/verification/status`, `POST /api/verification/live-request`, `POST /api/verification/capture`. |
| Suspension | `GET /api/suspension/status`, `POST /api/suspension/appeal`. |
| Legal consent | `GET /api/legal/documents`, `GET /api/legal/documents/:type`, `…/versions`, `…/versions/:n`, `GET /api/legal/consent`, `POST /api/legal/consent { versionIds }`, `GET /api/legal/consent/history`. |
| Version gate | `GET /api/app/version` (public, fail-open). |
| Profile prompt | `POST /api/users/me/profile-prompt/later`. |

## 3. Endpoints by module

| Module | Endpoints |
|---|---|
| **Posts** | `GET /api/posts/feed?limit&cursor&communityId`, `GET /api/posts/user/:username`, `POST /api/posts`, `GET /api/posts/:id`, `DELETE /api/posts/:id`, `POST /api/posts/:id/like`, `POST /api/posts/:id/unlike`, `POST /api/posts/:id/vote`, `POST|DELETE /api/posts/:id/bookmark`, `GET /api/posts/bookmarks`, `GET /api/posts/:id/comments`, `POST /api/posts/:id/comments`, `POST /api/posts/comments/:id/like`, `…/unlike`, `DELETE /api/posts/comments/:id` |
| **Share / previews** | `GET /api/share/post/:id` (public post), `GET /api/share/post/:id/story.jpg` (story image), `GET /api/link-preview?url` |
| **Communities** | `GET /api/communities` (+ `search`, `visibility`, `limit`, `offset`), `GET /api/communities/mine`, `GET /api/communities/recommendations`, `GET /api/communities/campus`, `GET /api/communities/:id`, `POST /api/communities`, `PATCH /api/communities/:id`, `DELETE /api/communities/:id`, `POST …/:id/join`, `POST …/:id/leave`, `DELETE …/:id/members/:memberId`, `PATCH …/:id/members/:memberId/role`, `POST …/:id/transfer-ownership`, `GET /api/communities/moderator-permissions`, `GET …/:id/moderator-notice`, `POST …/:id/moderator-notice/ack`, `GET …/:id/requests`, `POST …/:id/requests/:requestId/accept|decline` |
| **Activities (Crew)** | `GET /api/activities?limit&cursor&scope`, `GET /api/activities/discover`, `GET /api/activities/me`, `GET /api/activities/:id`, `POST /api/activities`, `POST …/:id/join|leave|decline|cancel`, `GET|POST …/:id/discussion`, `POST …/:id/invite`, `GET /api/activities/invitations/me`, `POST /api/activities/invitations/:id/accept|decline`, `GET …/:id/invitations/status`, `DELETE …/:id/invitations/:userId`, `GET …/:id/attendees`, `PATCH …/:id/visibility`, `POST|DELETE …/:id/bookmark`, `GET /api/activities/bookmarks`, `GET /api/activities/bookmarks/ids` |
| **Users** | `GET /api/users/connections`, `GET /api/users`, `GET /api/users/campus`, `GET /api/users/directory`, `GET /api/users/mention-search`, `GET /api/users/online-friends`, `GET /api/users/recommendations`, `GET /api/users/:username`, `GET /api/users/id/:id`, `GET /api/users/:username/followers|following`, `POST /api/users/:username/follow|unfollow`, `PATCH /api/users/me`, `GET|PATCH /api/users/me/settings`, `POST|DELETE /api/users/block/:id`, `GET /api/settings/blocked-contacts`, `GET /api/blocks/:id` |
| **Follow requests** | `GET /api/follow-requests`, `POST /api/follow-requests/:userId/accept|decline` |
| **Messages (unified)** | `GET /api/messages`, `GET /api/messages/unread-summary`, `GET /api/messages/:id` (history: `deviceId`, `before`, `limit`), `GET /api/messages/:id/media`, `POST /api/messages/:id/messages`, `POST /api/messages` (start), `POST /api/messages/:messageId/react`, `POST …/:id/read`, `PATCH …/:id/mute|pin|settings|permissions|group`, `POST …/:id/clear|leave|end|join|request`, `DELETE …/:id/conversations`, `POST|DELETE …/:id/members[/:userId]`, `POST …/:id/owner`, `POST|DELETE …/:id/admins[/:userId]`, `POST …/:id/requests/:userId/accept|decline`, `DELETE /api/messages/msg/:id`, `DELETE …/msg/:id/for-me`, `POST …/msg/:id/forward` |
| **DM** | `GET /api/dm`, `GET /api/dm/lookup/:userId`, `GET /api/dm/eligibility/:userId`, `POST /api/dm`, `POST /api/dm/invite`, `GET /api/dm/:id`, `POST /api/dm/:id/messages`, `POST …/:id/read|clear`, `PATCH …/:id/mute|pin`, `DELETE /api/dm/:id`, `DELETE /api/dm/msg/:id[/for-me]`, `POST /api/dm/msg/:id/forward`, `POST /api/dm/:messageId/react` |
| **Group chats** | `GET /api/group-chats`, `GET …/:id/details`, `POST /api/group-chats`, `GET …/:id` (history), `POST …/:id/messages`, `POST …/:id/read|clear|leave|end|join`, `PATCH …/:id/mute|pin|info|settings|permissions`, `DELETE …/:id`, `POST|DELETE …/:id/members[/:userId]`, `POST …/:id/owner`, `POST|DELETE …/:id/admins[/:userId]`, `POST …/:id/requests/:userId/accept|decline`, `GET …/:id/invite`, `GET /api/group-invites/:code`, `POST …/:id/invite-links`, `POST …/:id/invite-links/reset`, `GET …/:id/join-requests/activity`, `DELETE /api/group-chats/msg/:id[/for-me]`, `POST …/msg/:id/forward`, `POST /api/group-chats/:messageId/react` |
| **Instant Match** | `GET /api/instant-match/state` (+ socket, §5) |
| **Media** | `POST /api/media/presigned-url`, `PUT <uploadUrl>` (R2 signed, or `/api/media/direct-upload?key=` pass-through), `POST /api/media/confirm { key }`, `POST /api/media/discard { key }`, `POST /api/media/upload` (multipart fallback), `POST /api/media/signed-urls` (bulk sign private keys), `GET /api/media/defaults/*` |
| **Campus events** | `GET /api/campus-events?scope&limit&cursor&campusId`, `GET /api/campus-events/mine`, `GET /api/campus-events/:id`, `POST /api/campus-events`, `PATCH …/:id`, `POST …/:id/publish`, `DELETE …/:id` |
| **Confessions** | `GET /api/confessions/me`, `GET /api/confessions/handle-availability?handle`, `POST /api/confessions/profile`, `GET /api/confessions`, `POST /api/confessions`, `GET /api/confessions/:id`, `PUT|DELETE /api/confessions/:id/reaction`, `POST /api/confessions/sync { after, ids }`, `DELETE /api/confessions/:id` |
| **Notifications** | `GET /api/notifications?limit&cursor&type`, `GET /api/notifications/unread-count`, `PATCH /api/notifications/:id/read`, `PATCH /api/notifications/read-all`, `DELETE /api/notifications/:id` |
| **Push** | `GET /api/push/config`, `PUT /api/push/devices`, `POST /api/push/devices/unregister { token }`, `GET|PATCH /api/push/preferences` |
| **Search** | `GET /api/trending/hashtags`, `GET /api/search?q&limit&type&cursor`, `GET /api/search/suggestions`, `GET|POST /api/search/recent`, `DELETE /api/search/recent?term`, `DELETE /api/search/recent/clear` |
| **Reports** | `POST /api/reports { targetType, targetId, reason, description, metadata }` |
| **Support** | `GET /api/support/meta`, `GET /api/support/help`, `GET /api/support/help/search?q`, `GET /api/support/requests/mine`, `GET /api/support/requests/mine/:ticket`, `POST /api/support/requests/mine`, `POST /api/support/requests` |
| **App** | `GET /api/app/version`, `POST /api/app-events`, `GET /health` |

## 4. Upload pipeline

From `shared/utils/mediaPipeline.js` (834 lines), per kind limits in
`shared/constants/mediaLimits.js` (messages 15 MB / 5 MB, posts 25 MB / 5 MB,
voice 15 MB and 5 minutes):

1. Pick (images/video; camera for the selfie flow).
2. Prepare on device: compress/resize images (browser-image-compression in the
   web; `flutter_image_compress` in Flutter), capture a video poster frame and
   thumbnail, generate a placeholder.
3. `POST /api/media/presigned-url { folder, contentType, size, … }` → `{ uploadUrl, publicUrl, key, mediaId, headers }`.
4. `PUT uploadUrl` with exactly the signed headers (R2 verifies the signed
   `Content-Length`); a relative `uploadUrl` is the API pass-through.
5. Upload variants (thumbnails) the same way.
6. `POST /api/media/confirm { key }`.
7. On cancel or failure: `POST /api/media/discard { key }` for stored keys.
8. Private media (chat, voice, verification) is read through
   `POST /api/media/signed-urls` (bulk) and cached until expiry; the image cache
   key must be the stable object key, not the signed URL.

## 5. Realtime (Socket.IO v4)

Connection: `shared/stores/useGlobalSocketStore.js`. Path `/socket.io`;
`auth: { token, deviceId, sessionId }` read fresh on every (re)connect;
`transports: ['polling', 'websocket']`, `upgrade: true`, `timeout: 8000`,
`reconnectionAttempts: 15`, delay 1 s → 10 s; after giving up, revive once on the
next resume or `online`; on `session:revoked` make one authenticated request and
let its 401 sign out. In the app, the socket disconnects after **30 s** in the
background and reconnects and re-syncs on return (`mobile/backgroundSocket.js`).

| Direction | Events |
|---|---|
| Client → server | `conversation:join_rooms`, `conversation:mark_seen`, `message:send`, `message:delivered`, `messages:seen`, `typing:start`, `typing:stop`, `presence:heartbeat`, `post:join`, `post:leave`, `community:join_room`, `community:leave_room`, `activity:join`, `activity:leave`, `confessions:join`, `confessions:leave` |
| Server → client | `message:new`, `message:updated`, `message:delivered`, `message:catchup`, `messages:seen`, `conversation:updated`, `conversation:read`, `conversation:seen`, `conversation:prefs`, `typing:start`, `typing:stop`, `presence:update`, `notification:new`, `notification:updated`, `notification:count`, `notifications:unread_count`, `invitation:new`, `invitation:updated`, `group:member_added`, `group:member_removed`, `group:role_changed`, `group:join_requests`, `group:join_request_decided`, `activity_discussion:new`, `activity:access_denied`, `activity:access_revoked`, `community:moderator_promoted`, `user:blocked`, `user:unblocked`, `user:verification_changed`, `user:campus_changed`, `session:revoked`, `domainEvent` (generic domain events: likes, comments, follows… patched into caches) |
| Instant Match (acked requests) | `queue:join`, `queue:cancel`, `queue:list`, `queue:sync`, `match:request`, `match:respond`, `instant_match:chat_state`, `instant_match:leave` |
| Instant Match (server → client) | `queue:changed`, `queue:stats`, `match:found`, `match:waiting`, `match:accepted`, `match:declined`, `match:partner_accepted`, `search:resumed`, `instant_match:chat_ended`, `message:new` |

What the client does with them is in `shared/components/SocketManager.jsx`,
`shared/hooks/useGlobalSocketSync.js`, `features/messages/shared/hooks/useChatManager.js`,
`features/messages/shared/utils/messageSync.js`, `instant-match/context/InstantMatchContext.jsx`
and `instant-match/utils/matchSocketClient.js`. The Flutter port keeps one
handler per event in `core/realtime/realtime_sync.dart` and the feature
controllers, with tests replaying recorded payloads.

## 6. Third-party endpoints

| Service | Use | Notes |
|---|---|---|
| Supabase GoTrue | `POST /auth/v1/verify` (signup OTP) | Public anon key, a public value by design. The app uses nothing else from Supabase. |
| Cloudflare R2 | Signed `PUT` uploads; public media reads | Through URLs the API returns. |
| Firebase Cloud Messaging | Push token, delivery | `google-services.json` per build type (git-ignored). |
| Instagram | Share to Story intent | Needs `VITE_FACEBOOK_APP_ID` equivalent; empty = option hidden. |
| Sentry | Errors/crashes | DSN per environment (Q-04). |
