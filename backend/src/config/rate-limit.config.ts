import { IS_PRODUCTION, APP_ENV, int, oneOf, str } from './env';

/**
 * Rate-limit policy — the single source of truth for every limit in the app.
 *
 * Values live here as literals, deliberately NOT as environment variables. A
 * limit that can be weakened by an env var is a limit that gets weakened during
 * an incident, and it makes "the same limits in every environment" impossible
 * to enforce. The environment supplies infrastructure only: which Redis, which
 * key prefix, which hashing secret, how many proxies sit in front of us.
 *
 * Changing a number here is a reviewed commit. Bump POLICY_VERSION when you do,
 * so a shift in the 429 metrics can be attributed to a specific revision.
 */

/**
 * Bumped whenever anything changes how a limit BEHAVES — a policy value here,
 * or the way an identifier is resolved. Emitted on every decision and printed
 * in the startup banner, so a shift in the 429 metrics can be attributed to a
 * specific revision, and so a deploy can be confirmed from the logs alone.
 *
 * v6: client addresses now have the port stripped before they become a key.
 *     Azure appends `address:port` to X-Forwarded-For and the port changes per
 *     TCP connection, so every connection previously got its own bucket.
 * v7: production trust-proxy hop count corrected from 1 to 2 (measured).
 * v8: signup, confirmation-code resend, password-reset requests and
 *     current-password verification moved behind this backend and given
 *     budgets. All four previously went from the browser straight to Supabase
 *     and were governed only by its shared per-project ceilings.
 * v9: account-dimension identifiers now resolve through `normalizeEmail`, the
 *     same function the services use. They were trimmed and lowercased only,
 *     so an address varying by invisible characters or Unicode width keyed a
 *     fresh bucket while still delivering to the same real inbox — an escape
 *     hatch from every per-account budget. Buckets re-key once on deploy.
 * v10: route-level budgets for creating posts, comments and communities and
 *     for requesting media presigned URLs; support attachment uploads moved off
 *     the 5/hour support-request budget onto their own.
 * v11: anonymous confessions — handle checks, profile creation, posting
 *     (per 10 minutes and per day) and relating.
 * v12: confessions feed sync (what is new, and fresh totals for what is
 *     already on screen), asked when the page is reopened.
 * v13: inviting people to an activity got a per-host budget; it had none.
 * v14: link previews got a per-user budget; the route makes the server fetch a
 *     caller-chosen URL and had only the global tier.
 * v15: session refresh is counted per presented refresh token, with a per-IP
 *     backstop sized for a shared campus address, and no longer also counts
 *     against the anonymous per-IP global tier. Both keyed on the IP alone, so
 *     a campus of devices renewing on the hour limited and blocked itself.
 *     OTP send/verify and the account re-auth/email-verify/delete-confirm
 *     routes gained per-user budgets, and the OTP limiter fails closed.
 * v16: Instant Match chat-state reads and queue cancels got per-user budgets
 *     (E-7, IM-20); both were unlimited, and chat-state is a database read.
 * v17: the public help search got a per-IP budget (E-12, ID-36); it scanned
 *     article bodies for any caller with only the global tier. The admin
 *     per-account sign-in budget keeps its numbers but is now spent only by a
 *     failed attempt (E-11, ADM-4).
 */
export const POLICY_VERSION = 17;

export type RateLimitAlgorithm = 'fixed-window' | 'token-bucket';

/** Which dimension a policy counts against. */
export type RateLimitDimension =
  | 'user' // authenticated user id — unforgeable, from a verified JWT
  | 'ip' // client address, after trust-proxy resolution and IPv6 /64 collapse
  | 'account' // a submitted email address, normalised and hashed
  | 'credential' // an opaque secret the caller presents (a refresh token), keyed-hashed
  | 'resource'; // a server-resolved id (conversation, target user, …)

export interface RateLimitPolicy {
  /** Requests allowed inside `duration`. */
  readonly points: number;
  /** Window length, seconds. */
  readonly duration: number;
  /** Extra penalty after the budget is spent, seconds. Omit for none. */
  readonly blockDuration?: number;
  /** Which identifier this policy counts. */
  readonly dimension: RateLimitDimension;
  /**
   * What happens when Redis cannot answer.
   *
   *  'closed' — fall back to a per-instance in-memory limiter and keep
   *             enforcing. Used where an unmetered endpoint during an outage is
   *             exactly what an attacker is waiting for.
   *  'open'   — allow the request. Used for reads, where degrading the product
   *             to guard against a hypothetical is the wrong trade.
   *
   * Either way the fallback is counted and logged; nothing fails silently.
   */
  readonly onRedisFailure: 'open' | 'closed';
  /**
   * Suppress RateLimit-Remaining / RateLimit-Policy headers and return a coarse
   * Retry-After. Set on anything that could confirm an account exists or tell a
   * prober how close to the wall they are.
   */
  readonly sensitive?: boolean;
  /** Human-readable message returned on rejection. */
  readonly message: string;
}

/**
 * Global tiers.
 *
 * `global.user` and `global.ip` are mutually exclusive by design: once a
 * request carries a verified JWT the user tier governs and the IP tier is
 * skipped entirely. Applying both would key thousands of students behind one
 * campus NAT gateway — or one carrier CGNAT — into a single bucket and take the
 * whole campus down during registration week.
 */
export const RATE_LIMIT_POLICIES = {
  /**
   * 300/min per authenticated user.
   *
   * Raised from the previous 100/min as part of fixing the identifier: that 100
   * never actually applied per user (see RateLimitService), so this is the
   * first time a real per-user ceiling exists. An engaged session opening the
   * feed, notifications and a conversation with focus-refetch peaks around
   * 40-60 rpm; 300 leaves roughly 5x headroom, which also covers the apiClient
   * failover path where traffic against the surviving backend briefly doubles.
   */
  'global.user': {
    points: 300,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'You are making requests too quickly. Please slow down.',
  },

  /**
   * 120/min per IP, unauthenticated traffic only. Anonymous callers reach only
   * the public help centre, the academics catalog and media reads; 120 covers a
   * first page load with assets, and anything sustained above it is a scraper.
   */
  'global.ip': {
    points: 120,
    duration: 60,
    dimension: 'ip',
    onRedisFailure: 'open',
    message: 'You are making requests too quickly. Please slow down.',
  },

  /**
   * Short-window companion to global.ip, so a ten-second flood is caught
   * without waiting out a full minute-long window.
   */
  /**
   * Sized for a SHARED address, because that is the normal case here.
   *
   * 25 in ten seconds was sized for one browser, and not even for that: a
   * single page load fans out to the feed, communities, notifications, presence
   * and instant-match at once, and React's development double-invoke doubles
   * it. It rejected ordinary boots on a developer's own machine — including the
   * session probe, which presented as being signed out.
   *
   * On a campus network the whole institution shares one NAT address, so this
   * bucket is not "a user", it is "everyone at the college at once". The limit
   * exists to stop a runaway client, and 100 still does that while leaving room
   * for a hall of residence opening the app between lectures.
   */
  'global.ip.burst': {
    points: 100,
    duration: 10,
    dimension: 'ip',
    onRedisFailure: 'open',
    message: 'You are making requests too quickly. Please slow down.',
  },

  /**
   * Login brute-force / credential-stuffing budget, per client IP.
   *
   * Value unchanged from the previous LoginRateLimitGuard — what changed is
   * that the IP it keys on can no longer be chosen by the caller.
   */
  'auth.login.ip': {
    points: 10,
    duration: 300,
    blockDuration: 300,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      'Too many login attempts. Please wait a few minutes and try again.',
  },

  /**
   * Account-existence probes: username/email availability and the reset-email
   * lookup. Value unchanged; identifier fixed.
   */
  'auth.probe.ip': {
    points: 20,
    duration: 60,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again shortly.',
  },

  /**
   * The second login dimension: per targeted account.
   *
   * The IP budget above stops one host hammering many accounts (password
   * spraying). It does nothing about the opposite shape — a botnet spread over
   * thousands of addresses, each making a couple of attempts against ONE
   * account — because no single IP ever reaches its limit. OWASP's guidance is
   * to limit by IP, by account, or ideally both; this is the other half.
   *
   * Only FAILED attempts spend a point (see AuthController.login), so a user
   * on a flaky connection can never be locked out of their own account by
   * their own successful logins.
   */
  'auth.login.account': {
    points: 6,
    duration: 900,
    blockDuration: 900,
    dimension: 'account',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      'Too many login attempts. Please wait a few minutes and try again.',
  },

  /**
   * The daily companion to auth.probe.ip, and the control that actually closes
   * account enumeration.
   *
   * 20/minute is the right shape for a signup form checking availability as
   * someone types, but sustained it is ~28,800 probes a day — an attacker with
   * patience walks the entire user table inside the per-minute limit without
   * ever tripping it. A day-scale ceiling is what makes that not work.
   */
  'auth.probe.daily': {
    points: 200,
    duration: 86_400,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * Current-password verification, from the change-password screen.
   *
   * This is a password oracle for an already-authenticated caller, so it needs
   * a brute-force budget of its own. It previously had none at all: the check
   * ran as `supabase.auth.signInWithPassword` straight from the browser, which
   * never touched this backend, so `auth.login.account` — the budget that
   * exists precisely to bound guesses against one account — was not spent and
   * an attacker holding a stolen session could work through a password list
   * through the settings panel without ever tripping a limit here.
   *
   * Keyed on the authenticated user rather than a submitted address: the route
   * sits behind JwtGuard and verifies the password of the caller's own account,
   * so there is no address in the body to key on and nothing to enumerate.
   *
   * Tighter than the login budget (6/15min) because the legitimate shape is
   * narrower — someone changing their password types it once, maybe twice.
   */
  'auth.verifypassword.user': {
    points: 5,
    duration: 900,
    blockDuration: 900,
    dimension: 'user',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      'Too many incorrect password attempts. Please wait a few minutes and try again.',
  },

  /**
   * Password-reset emails, per targeted account.
   *
   * The reset request used to go from the browser straight to Supabase, so the
   * only thing standing between one script and an unbounded stream of reset
   * mail to a chosen address was Supabase's own per-project ceiling — which is
   * shared platform-wide, so exhausting it stops every other user receiving a
   * reset link too. Proxying the request through this backend is what makes a
   * per-account budget possible at all.
   *
   * Keyed on the submitted address, normalised and hashed like every other
   * account-dimension policy. Deliberately spent whether or not an account
   * exists: charging only real accounts would turn the remaining budget into
   * the enumeration oracle the `sensitive` flag exists to prevent.
   */
  'auth.passwordreset.account': {
    points: 3,
    duration: 3600,
    dimension: 'account',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      "You've requested several reset links recently. Please wait a while before requesting another.",
  },

  /**
   * Signup attempts and confirmation-code resends, per client IP.
   *
   * `supabase.auth.signUp` and `auth.resend` were both called directly from the
   * browser, so neither passed through any limit of ours. Both send mail, and
   * both draw on the same shared Supabase mail budget as the OTP routes above —
   * one abuser could stop every other student receiving a confirmation code
   * during registration week.
   *
   * Sized for the real flow rather than for a single account: a student may
   * legitimately restart signup a few times (wrong address, abandoned tab) and
   * ask for a resend once or twice inside it.
   */
  'auth.signup.ip': {
    points: 10,
    duration: 3600,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many signup attempts. Please try again later.',
  },

  /**
   * The per-address companion to auth.signup.ip.
   *
   * The IP budget bounds one host; this bounds how much mail a chosen address
   * can be made to receive, which is the shape an IP limit alone does not stop
   * when the attacker has more than one address to send from.
   */
  'auth.signup.account': {
    points: 5,
    duration: 3600,
    dimension: 'account',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      "You've tried signing up with this address several times. Please wait a while before trying again.",
  },

  /**
   * Account-deletion and recovery OTPs, per account.
   *
   * Keyed on the authenticated user rather than a submitted address, because
   * both routes sit behind JwtGuard and carry no email in the body — the code
   * always goes to the address already on the account.
   *
   * These send email. Without a limit the endpoint is an email bomb pointed at
   * any address, and it drains a budget that is shared platform-wide: because
   * auth is proxied through this backend, Supabase's 30-OTP-per-hour project
   * ceiling applies to everyone at once, so one abuser can stop every other
   * user receiving a code.
   */
  'auth.otp.user': {
    points: 5,
    duration: 900,
    dimension: 'user',
    onRedisFailure: 'closed',
    sensitive: true,
    message:
      "You've requested several codes recently. Please wait a few minutes before requesting another.",
  },

  /**
   * Minimum spacing between OTP requests for one account.
   *
   * Mirrors Supabase's own 60-second per-user floor, so an impatient user gets
   * our clear message with a countdown instead of an opaque upstream 429.
   */
  'auth.otp.cooldown': {
    points: 1,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Please wait a moment before requesting another code.',
  },

  /**
   * Live verification captures per user. Each one is decoded and re-encoded
   * server side and stored in the private bucket, so this bounds both the CPU
   * and the storage one account can spend. 20 an hour covers several retakes
   * of a blurry ID; nobody honest needs more.
   */
  'verification.capture.user': {
    points: 20,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many photos taken. Please wait a while and try again.',
  },

  /** OTP requests per address, to catch account rotation from one host. */
  'auth.otp.ip': {
    points: 20,
    duration: 86_400,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many code requests. Please try again later.',
  },

  /**
   * Code verification per signed-in user, across every OTP-backed route
   * (re-authentication, personal-email verify, account-deletion confirm).
   *
   * Each code already burns after five wrong guesses and `UserOtpService`
   * counts verifications per IP, but neither bounds one account cycling through
   * fresh codes from many addresses. A person can legitimately request up to
   * five codes in 15 minutes (`auth.otp.user`) and make five attempts at each,
   * so 30 leaves a mistyper room and still caps a guesser. No block period: the
   * window is short and the user is already authenticated.
   */
  'auth.otp.verify.user': {
    points: 30,
    duration: 900,
    dimension: 'user',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * The authenticated endpoints that trigger transactional email (welcome,
   * new-login notice, password-changed notice). Each fires once per real
   * lifecycle event, so 3/hour is generous and still caps the amplifier.
   */
  'auth.emailtrigger.user': {
    points: 6,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Too many requests. Please try again shortly.',
  },

  /**
   * Setting a new password from an emailed link (`POST
   * /api/auth/password-reset`): bounds one host presenting many tokens.
   */
  'auth.passwordreset.finalize.ip': {
    points: 20,
    duration: 3600,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * Unauthenticated write into the admin college-request queue. Nothing but the
   * global tier stood in front of this, so filling the admin console with
   * garbage cost an attacker almost nothing.
   */
  'auth.collegerequest.ip': {
    points: 5,
    duration: 86_400,
    dimension: 'ip',
    onRedisFailure: 'closed',
    message:
      "You've already submitted a campus request recently. We'll be in touch.",
  },
  'auth.collegerequest.email': {
    points: 3,
    duration: 86_400,
    dimension: 'account',
    onRedisFailure: 'closed',
    message:
      "You've already submitted a campus request recently. We'll be in touch.",
  },

  /**
   * Admin sign-in. Stricter than user login and blocked for longer: these
   * credentials are the highest-value target in the system, the console is
   * public-facing, and there is no legitimate reason for an admin to make many
   * failed attempts in a row.
   */
  'admin.login.ip': {
    points: 8,
    duration: 300,
    blockDuration: 1800,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },
  'admin.login.account': {
    points: 5,
    duration: 900,
    blockDuration: 1800,
    dimension: 'account',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * Admin refresh. The only admin auth route that carried no limit, which left
   * the refresh cookie as a free oracle: a stolen or guessed token could be
   * replayed indefinitely, and a revoked session could be probed until it was
   * reinstated. Looser than sign-in because a legitimate console session
   * refreshes on a timer and several tabs refresh independently.
   */
  /**
   * User session refresh. Bounded for the same reason the admin one is: the
   * refresh cookie must not be a free oracle for probing whether a stolen or
   * revoked token still works. Generous, because every open tab refreshes.
   */
  /**
   * Handing the server custody of a browser-minted Supabase session.
   *
   * Reached once, at the end of signup, by a caller who has already proved a
   * verified access token to JwtGuard — so this is not a guessing surface. The
   * budget is here because the route writes a session row and a device entry,
   * and nothing that creates rows should be callable in a loop.
   */
  'auth.session.adopt': {
    points: 10,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * "Later" on the Complete-your-profile prompt. One tiny idempotent write; a
   * person taps it once per sign-in, so 10/hour is far above real use.
   */
  'users.profilePromptLater': {
    points: 10,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * Progress through the product introduction: a handful of tiny idempotent
   * writes, once per account and version. Fails open, because a refusal here
   * stands between a person and the whole app.
   */
  'users.introduction': {
    points: 120,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many attempts. Please try again in a moment.',
  },

  /**
   * Registering or removing a push device (PUT /api/push/devices and
   * devices/unregister). A client registers on sign-in, on app start and when
   * the platform rotates its token, so a person uses a handful an hour; the
   * budget stops a loop from churning PushDevice rows.
   */
  'push.register': {
    points: 30,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Too many notification setting changes. Please try again later.',
  },

  /** Push preference toggles: one write per tap. */
  'push.preferences': {
    points: 60,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many notification setting changes. Please try again later.',
  },

  /**
   * Session refresh, per presented refresh token.
   *
   * This used to count per IP (60 / 5 min, 15-minute block). A refresh carries
   * an EXPIRED access token by definition, so the caller is anonymous to every
   * other tier, and a campus NAT with a couple of thousand devices renewing on
   * the hour sent ~170 refreshes per 5 minutes from one address: the whole
   * campus was limited and then blocked for fifteen minutes. The token is the
   * identity here. It is hashed with the server secret before it becomes a Redis
   * key, so the raw credential never reaches Redis.
   *
   * A legitimate client presents each token once (a rotation retires it) and
   * perhaps a few more times on a retry after a provider timeout, so 20 per
   * 5 minutes is far above real use and still stops a loop replaying one token.
   * The block is short because the caller is a signed-in person, not a guesser.
   *
   * A caller can invent a fresh token per request to get a fresh bucket, which
   * is why `auth.session.refresh.ip` exists as the backstop.
   *
   * OPEN, unlike every other auth policy here, and deliberately.
   *
   * This endpoint had no callers when it was written, so failing closed cost
   * nothing. It has them now — every open tab renews through it as its access
   * cookie expires — which turned a Redis outage into an application-wide
   * sign-out: the limiter refuses, nobody can renew, and sessions drop one by
   * one as their tokens age out.
   *
   * Failing open gives up a bound on replaying this route. That bound was
   * worth little: the caller must already hold a valid refresh token, so it is
   * not an oracle for guessing anything, and a replayed token is caught by
   * rotation's own replay detection, which burns the family. Trading a weak
   * limit for not signing everybody out when a cache blips is the right way
   * round.
   */
  'auth.session.refresh': {
    points: 20,
    duration: 300,
    blockDuration: 300,
    dimension: 'credential',
    onRedisFailure: 'open',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  /**
   * The per-address backstop for session refresh, sized for a shared address.
   *
   * 2,000 devices renewing on a one-hour access-token lifetime is about 170
   * refreshes per 5 minutes from one campus gateway, and a term-start surge or
   * a restart that expires every token at once is several times that, so this
   * sits an order of magnitude above steady state. It exists only to bound a
   * caller minting a new made-up token per request, and a rejected one costs a
   * single indexed lookup. No block period: a penalty on a shared address
   * punishes everybody behind it.
   */
  'auth.session.refresh.ip': {
    points: 3000,
    duration: 300,
    dimension: 'ip',
    onRedisFailure: 'open',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  'admin.refresh.ip': {
    points: 30,
    duration: 300,
    blockDuration: 900,
    dimension: 'ip',
    onRedisFailure: 'closed',
    sensitive: true,
    message: 'Too many attempts. Please try again later.',
  },

  // ── Messaging ──────────────────────────────────────────────────────────────
  //
  // Keyed on the OPERATION, never on the path. `/api/messages/:id/messages`,
  // `/api/dm/:id/messages` and `/api/group-chats/:id/messages` are three routes
  // onto one action, and the socket `message:send` event is a fourth. A limit
  // attached to a URL is bypassed by rotating between them; a limit keyed on
  // the sender and the conversation is the same budget from all four.

  /**
   * 60/min is a message a second, sustained — comfortably past what a person
   * types and still far below what a script needs to be useful. Raised from an
   * initial 45 to leave room for the fastest real users before any production
   * data existed to argue otherwise.
   *
   * ASSUMPTION: not yet validated against production traffic. Watch the 429
   * rate on this policy; rejections spread across many distinct users mean it
   * is too tight, rejections concentrated on a few mean it is working.
   */
  'msg.send.user': {
    points: 60,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You're sending messages very quickly. Give it a moment.",
  },

  /**
   * The dimension a per-user limit cannot provide: flooding ONE conversation.
   *
   * A per-user budget of 60/min lets an abuser put all 60 into a single
   * person's chat. This caps what any one conversation can receive from one
   * sender, which is the shape harassment actually takes.
   *
   * The most likely of all these numbers to need tuning: a lively group chat
   * with several people talking at once is the realistic false-positive case,
   * which is why it sits at 40 rather than the 25 first proposed.
   *
   * Enforced in the service layer, after the participant check, so a rejection
   * can never confirm that a conversation exists.
   */
  'msg.send.conversation': {
    points: 40,
    duration: 60,
    dimension: 'resource',
    onRedisFailure: 'closed',
    message: "You're sending messages very quickly. Give it a moment.",
  },

  /** Forwarding is the cheapest spam fan-out primitive in the product. */
  'msg.forward.user': {
    points: 30,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You're forwarding messages very quickly. Give it a moment.",
  },

  /**
   * Opening conversations with people you have no thread with is the
   * unsolicited-contact vector. Existing conversations are unaffected.
   */
  'msg.startconv.user': {
    points: 25,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message:
      "You've started a lot of new conversations recently. Try again later.",
  },

  /** Group creation fans out invitations and notifications to many people. */
  'msg.creategroup.user': {
    points: 8,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've created several groups recently. Try again later.",
  },

  /**
   * New group invite links. Charged only when a link is actually created: a
   * member who already has a link with a day or more left is handed that one
   * back, so opening the invite sheet repeatedly costs nothing.
   */
  'msg.invitelink.user': {
    points: 20,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've made several invite links recently. Try again later.",
  },

  // ── Realtime ───────────────────────────────────────────────────────────────

  /**
   * New socket connections per address.
   *
   * The reconnect-storm control. A deploy or a network blip disconnects every
   * client at once and they all come back together, each firing the expensive
   * rejoin queries below. 20/min per address absorbs a normal reconnect while
   * bounding a client stuck in a tight loop.
   */
  'socket.connect.ip': {
    points: 40,
    duration: 60,
    dimension: 'ip',
    onRedisFailure: 'closed',
    message: 'Reconnecting too frequently. Please wait a moment.',
  },

  /**
   * New socket connections per USER — the precise half of the pair above.
   *
   * `socket.connect.ip` has to stay loose because a campus NAT gateway puts
   * thousands of students behind one address, so it can only ever be a coarse
   * anti-flood backstop. This tier has no such problem: it is keyed on the
   * verified account, so it can be tight without any risk of one person's
   * reconnect loop affecting anybody else.
   *
   * 10/min is already generous for a real client. Socket.IO reconnects with
   * backoff from 1s to a 10s ceiling, so even a client fighting a flaky network
   * settles well under this; anything sustained above it is a broken or hostile
   * client, and refusing it protects the user's own battery as much as our
   * server.
   *
   * Applied AFTER the token is verified — see handleConnection for why the IP
   * tier must stay in front of that.
   */
  'socket.connect.user': {
    points: 10,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Reconnecting too frequently. Please wait a moment.',
  },

  /**
   * `message:catchup` and `conversation:join_rooms` — the two database-heavy
   * events that fire on every reconnect, and so the main storm amplifier.
   */
  'socket.catchup.user': {
    points: 10,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Syncing too frequently. Please wait a moment.',
  },

  /** Room joins each carry an authorization check. */
  'socket.roomjoin.user': {
    points: 60,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Too many room changes. Please wait a moment.',
  },

  // ── Instant Match ──────────────────────────────────────────────────────────
  //
  // Values carried over unchanged from InstantMatchRateLimiter; what changes is
  // that they are now shared across replicas instead of counted in one
  // process's memory, where the effective limit was silently multiplied by the
  // replica count and reset on every deploy.

  'im.join.user': {
    points: 10,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Slow down a moment before searching again.',
  },

  /**
   * The hourly quota the per-minute limit cannot provide: 10/min sustained is
   * 600 queue joins an hour, which is account-farming volume, not use.
   */
  'im.join.hourly.user': {
    points: 40,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've searched for a lot of matches recently. Try again later.",
  },

  /** Account-rotation defence: a farm of throwaway accounts behind one host. */
  'im.join.ip': {
    points: 25,
    duration: 3600,
    dimension: 'ip',
    onRedisFailure: 'closed',
    message: 'Too many match requests from this network. Try again later.',
  },

  'im.respond.user': {
    points: 30,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Slow down a moment.',
  },

  /** The Instant Match chat's own state: read on mount, every reconnect,
   *  every return to the app and when a countdown ends. Was unlimited, and
   *  each read is a database query; generous enough for a flapping phone. */
  'im.chatstate.user': {
    points: 30,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Slow down a moment.',
  },

  /** Cancelling a search. Was unlimited; each cancel rewrites the queue. */
  'im.cancel.user': {
    points: 20,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Slow down a moment.',
  },

  /** Direct match requests from the roster: each one interrupts a stranger's
   *  search with a card to answer, so the budget is deliberately small. */
  'im.request.user': {
    points: 6,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've sent a lot of requests. Give them a moment to answer.",
  },

  /** Was entirely unlimited — a state read a stuck client can spin on. */
  'im.queuesync.user': {
    points: 20,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: 'Slow down a moment.',
  },

  /**
   * The "who is searching right now" list. Its own budget rather than sharing
   * `im.queuesync.user`: this one is re-read whenever the queue moves, which
   * on a busy evening is far more often than a state resync, and the two
   * throttling each other would show a stale roster to somebody who had done
   * nothing wrong. The client coalesces bursts before they get here.
   */
  'im.queuelist.user': {
    points: 40,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Slow down a moment.',
  },

  /** Unauthenticated support intake, per IP. Value unchanged. */
  /**
   * Public help-centre search. Unauthenticated, and each call scans article
   * bodies; a person searching never comes near this.
   */
  'help.search.ip': {
    points: 30,
    duration: 60,
    dimension: 'ip',
    onRedisFailure: 'open',
    message: 'Too many searches. Please wait a moment and try again.',
  },
  'support.request.ip': {
    points: 5,
    duration: 3600,
    dimension: 'ip',
    onRedisFailure: 'closed',
    message:
      "You've sent several support requests recently. Please wait a little while before sending another.",
  },

  /**
   * Support intake, per submitted address. The confirmation email goes to
   * whatever address the form carries, so without this the endpoint is a mail
   * amplifier pointed at an inbox the sender does not control. Value unchanged.
   */
  'support.request.email': {
    points: 3,
    duration: 3600,
    dimension: 'account',
    onRedisFailure: 'closed',
    message:
      "You've sent several support requests recently. Please wait a little while before sending another.",
  },

  /**
   * Content creation, per user. Each route had no budget of its own, so a
   * single verified account could create content at line speed. The numbers
   * are well above anything a person does by hand.
   */
  'content.post.create': {
    points: 15,
    duration: 600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: "You're posting too quickly. Please wait a few minutes.",
  },
  'content.comment.create': {
    points: 60,
    duration: 600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: "You're commenting too quickly. Please wait a few minutes.",
  },
  'community.create': {
    points: 5,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've created several communities recently. Try again later.",
  },

  /**
   * Activity invitations, one point per request. Each request can name up to
   * MAX_INVITEES_PER_REQUEST people and every one of them gets a notification,
   * so this is the bound on unsolicited pings a host can send: 30 requests an
   * hour is about three thousand at the cap, and a person inviting friends to
   * their own plans sends one or two. Closed on a Redis outage, like the other
   * fan-out routes: an unmetered notification route is what a spammer waits for.
   *
   * ASSUMPTION: not yet validated against production traffic.
   */
  'activity.invite.user': {
    points: 30,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'closed',
    message: "You've sent a lot of invitations recently. Try again later.",
  },

  /**
   * Link previews, 60/min per user. Each call makes this server fetch a URL the
   * caller chose, holding a socket for up to the preview deadline, so the
   * global 300/min tier is far too loose for it. Real use is one request per
   * link pasted into a composer or shown in a chat, a few a minute at most; 60
   * leaves room for a thread of links opening at once. Open on a Redis outage:
   * the fetcher has its own socket and time caps, and breaking link cards for
   * everyone because Redis blinked is the worse trade.
   *
   * ASSUMPTION: not yet validated against production traffic.
   */
  'link-preview.user': {
    points: 60,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many link previews requested. Please slow down.',
  },

  /**
   * Presigned upload URLs. Generous: a post can carry many images, each with
   * thumbnails and variants, and every one asks for its own URL. This bounds
   * runaway use of storage without getting in the way of a real upload.
   */
  'media.presigned': {
    points: 120,
    duration: 300,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many uploads at once. Please wait a moment.',
  },

  /**
   * Support attachment uploads, per IP. Its own budget: they used to share
   * `support.request.ip` (5/hour), so uploading the five allowed files used up
   * the quota and the ticket itself was then refused.
   */
  'support.attachment.ip': {
    points: 30,
    duration: 3600,
    dimension: 'ip',
    onRedisFailure: 'closed',
    message:
      "You've uploaded several files recently. Please wait a little while before adding more.",
  },

  /** Confession handle availability checks, typed as the user types. */
  'confession.handle.check': {
    points: 60,
    duration: 60,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many handle checks. Please wait a moment.',
  },
  /** Creating the (once-only) confession profile; failures count too. */
  'confession.profile.create': {
    points: 10,
    duration: 3600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many attempts. Please try again later.',
  },
  /** Posting confessions: a short burst budget and a daily ceiling. */
  'confession.create': {
    points: 5,
    duration: 600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: "You're confessing too quickly. Please wait a few minutes.",
  },
  'confession.create.daily': {
    points: 20,
    duration: 86400,
    dimension: 'user',
    onRedisFailure: 'open',
    message: "You've reached today's confession limit. Try again tomorrow.",
  },
  'confession.relate': {
    points: 120,
    duration: 600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many reactions. Please wait a few minutes.',
  },
  /** The feed's catch-up on reopening: generous, the client throttles it. */
  'confession.sync': {
    points: 60,
    duration: 600,
    dimension: 'user',
    onRedisFailure: 'open',
    message: 'Too many refreshes. Please wait a moment.',
  },
} as const satisfies Record<string, RateLimitPolicy>;

export type RateLimitPolicyName = keyof typeof RATE_LIMIT_POLICIES;

/**
 * How many reverse proxies sit between the internet and Express.
 *
 * MUST match the real deployment. Too low and clients resolve to an
 * infrastructure address; too high and the caller's own X-Forwarded-For entry
 * becomes the key, which is the spoofing hole this work exists to close.
 *
 * MEASURED against production on 2026-09-05. Do not change without repeating
 * the measurement — reasoning about this was wrong twice.
 *
 * At that time `api.meetifyy.app` was DNS-only, so Cloudflare was not in the
 * request path. Azure Container Apps was, and it adds TWO entries to
 * X-Forwarded-For, not one: the client, then its own internal envoy hop. Those
 * envoy addresses rotate per TCP connection.
 *
 * RE-MEASURED on 2026-11-12 with `api` proxied through Cloudflare: 2 is still
 * right (requests key on the real client, a forged header does not move the
 * bucket). The same test found the direct Azure hostname honouring a forged
 * header, so the origin now accepts Cloudflare's addresses only.
 *
 * With hops=1 Express took the rightmost entry — the rotating envoy address —
 * so 60 requests from ONE machine produced 16 different buckets and every
 * per-IP limit was roughly 16x weaker than configured. It was not spoofable,
 * which is why an earlier forged-header test wrongly appeared to pass: the
 * header was indeed ignored, but the value resolved to was infrastructure, not
 * the caller.
 *
 * With hops=2, verified against production:
 *   - 60 requests over 60 separate connections collapse to ONE bucket that
 *     counts down monotonically and enforces at the limit;
 *   - a forged X-Forwarded-For, including a multi-entry one, does not move the
 *     bucket, because the attacker's entries sit further left and are never
 *     reached.
 *
 * The Vercel `/_api/*` failover rewrite adds a third hop, so traffic arriving
 * that way resolves to Vercel's egress address and shares one bucket. That is a
 * stable, unspoofable wrong value, it only applies while the direct API is
 * unreachable, and authenticated users are unaffected because they are counted
 * per user. Revisit if that path ever carries normal traffic.
 *
 * 0 locally, where Express talks to the client directly.
 */
const trustProxyHops = int('TRUST_PROXY_HOPS', {
  default: IS_PRODUCTION ? '2' : '0',
  min: 0,
  max: 10,
});

/**
 * Enforce everywhere, in every environment — that is the whole point.
 *
 * 'shadow' evaluates every policy and records the decision without rejecting
 * anything. It exists for the rollout described in the audit (measure real
 * percentiles before enforcing) and for debugging, and it is refused outright
 * in production so it cannot become an accidental bypass.
 */
const configuredMode = oneOf(
  'RATE_LIMIT_MODE',
  ['enforce', 'shadow'] as const,
  {
    default: 'enforce',
  },
);

export const rateLimitConfigValues = {
  policies: RATE_LIMIT_POLICIES,
  policyVersion: POLICY_VERSION,

  mode: IS_PRODUCTION ? ('enforce' as const) : configuredMode,

  trustProxyHops,

  /**
   * Key namespace, so environments sharing one Redis cannot consume each
   * other's budgets. Mirrors the REDIS_QUEUE_PREFIX convention that already
   * protects the BullMQ queues.
   */
  keyPrefix: str('RATE_LIMIT_KEY_PREFIX', { default: `rl:${APP_ENV}` }),

  /**
   * Secret for hashing personal identifiers (IP addresses, email addresses)
   * before they become Redis keys or log fields. Falls back to the Supabase JWT
   * secret, then the service-role key (required in every deployed environment),
   * so an unconfigured environment still hashes with a private key. It must
   * never end in a literal committed to the repository: anyone could then
   * precompute the hash of a known address. Only a bare local run with none of
   * these set ends up with an empty key.
   */
  hashSecret:
    str('RATE_LIMIT_HASH_SECRET') ||
    str('SUPABASE_JWT_SECRET') ||
    str('SUPABASE_SERVICE_ROLE_KEY'),
};

export type RateLimitConfig = typeof rateLimitConfigValues;
