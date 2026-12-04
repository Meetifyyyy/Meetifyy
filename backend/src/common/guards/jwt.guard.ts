import {
  isOwnAccessToken,
  verifyAccessToken,
} from '../../auth/session/access-token';
import {
  CanActivate,
  ExecutionContext,
  ForbiddenException,
  Injectable,
  UnauthorizedException,
  Logger,
} from '@nestjs/common';
import { Reflector } from '@nestjs/core';
import * as jwt from 'jsonwebtoken';
import { createPublicKey, KeyObject, type JsonWebKey } from 'crypto';
import { SupabaseService } from '../../supabase/supabase.service';
import {
  USER_ACCESS_COOKIE,
  USER_CSRF_COOKIE,
  USER_SESSION_ID_COOKIE,
  USER_SESSION_ID_HEADER,
} from '../../auth/session/user-session-cookies';
import { constantTimeEquals } from '../utils/constant-time.util';
import { PrismaService } from '../../prisma/prisma.service';
import { ALLOW_SUSPENDED_KEY } from '../decorators/allow-suspended.decorator';
import { ALLOW_PENDING_DELETION_KEY } from '../decorators/allow-pending-deletion.decorator';
import { ALLOW_PENDING_LEGAL_ACK_KEY } from '../decorators/allow-pending-legal-ack.decorator';
import { ALLOW_BEARER_TOKEN_KEY } from '../decorators/allow-bearer-token.decorator';
import { LegalConsentService } from '../legal/legal-consent.service';
import { LEGAL_ACKNOWLEDGEMENT_REQUIRED_CODE } from '../legal/legal.constants';
import { config } from '../../config';
import { errorMessage } from '../utils/error.util';
import { LruCache } from '../utils/lru-cache.util';
import { isRecord } from '../utils/type-guards.util';
import { stringClaim } from '../utils/jwt-claims.util';
import type {
  AuthenticatedUser,
  GuardRequest,
} from '../types/authenticated-request';

interface CachedTokenUser {
  userPayload: AuthenticatedUser;
  expiresAt: number;
}

/** Shape the client keys its suspension screen off. */
export const SUSPENDED_ERROR_CODE = 'ACCOUNT_SUSPENDED';

/** Shape the client keys its full-screen deletion/recovery gate off. */
export const PENDING_DELETION_ERROR_CODE = 'ACCOUNT_PENDING_DELETION';
export const BANNED_ERROR_CODE = 'ACCOUNT_BANNED';
export const DELETED_ERROR_CODE = 'ACCOUNT_DELETED';

/** Shape the client keys its mandatory legal-acknowledgement flow off. */
export const LEGAL_ACK_ERROR_CODE = LEGAL_ACKNOWLEDGEMENT_REQUIRED_CODE;

/**
 * Authenticates requests bearing a Supabase-issued JWT.
 *
 * SECURITY: The token signature MUST be verified. A previous implementation
 * only base64-decoded the payload and trusted `sub`, which let anyone forge a
 * token for any user id — a full authentication bypass.
 *
 * Two validation modes, both cryptographically sound:
 *   1. Local (preferred): if SUPABASE_JWT_SECRET is configured, verify the HS256
 *      signature in-process with zero network calls (~0ms).
 *   2. Remote (fallback): otherwise call `supabase.auth.getUser(token)` — the
 *      same authoritative path the realtime gateway uses; Supabase verifies the
 *      signature/expiry server-side and returns `email_confirmed_at`.
 *
 * Supabase access-token JWTs do not carry `email_confirmed_at`, so in local mode
 * that field is absent from the payload — the sync security gate in
 * auth.service.ts resolves it via the admin API only on the new-account path.
 *
 * Verified results are cached in-memory per token (5-min TTL, bounded size), so
 * validation runs at most once per token per window and steady-state latency
 * stays effectively zero.
 */
/** On a 401: the session itself is over, whatever token came with it. */
export const SESSION_ENDED_CODE = 'SESSION_ENDED';

@Injectable()
export class JwtGuard implements CanActivate {
  private readonly logger = new Logger(JwtGuard.name);
  private static readonly tokenCache = new Map<string, CachedTokenUser>();
  /**
   * Users whose still-valid tokens must stop working at once (deleted accounts).
   *
   * Bounded, and entries expire: a token outlives the revocation only until its
   * own expiry, so after the longest an access token can live (a week is
   * Supabase's ceiling for the JWT expiry setting; this project issues an hour)
   * the entry has nothing left to block. The set used to only grow.
   */
  private static readonly REVOKED_USER_TTL_MS = 7 * 24 * 60 * 60 * 1000;
  private static readonly MAX_REVOKED_USERS = 100_000;
  private static readonly revokedUsers = new LruCache<string, true>(
    JwtGuard.MAX_REVOKED_USERS,
    JwtGuard.REVOKED_USER_TTL_MS,
  );
  private static readonly CACHE_TTL_MS = 5 * 60 * 1000;
  private static readonly MAX_CACHE_SIZE = 10000;
  /**
   * Account status is read per request, so it is cached briefly. The window is
   * short deliberately: a suspension should take effect in seconds, not at the
   * next login. `clearAccountStatus` drops it immediately when an admin acts.
   */
  private static readonly STATUS_TTL_MS = 15 * 1000;
  /** One entry per recently active user; expired ones are pruned at the cap. */
  private static readonly MAX_STATUS_CACHE_SIZE = 20_000;
  private static readonly accountStatusCache = new LruCache<string, string>(
    JwtGuard.MAX_STATUS_CACHE_SIZE,
    JwtGuard.STATUS_TTL_MS,
  );

  /** Invalidate a cached status so a suspend/unsuspend applies at once. */
  public static clearAccountStatus(userId: string): void {
    if (userId) JwtGuard.accountStatusCache.delete(userId);
  }

  /**
   * Instantly revokes all authentication tokens for a deleted/deactivated user.
   */
  public static revokeUser(userId: string): void {
    if (!userId) return;
    // Dead entries go first, so the cap never pushes out a live revocation
    // while expired ones are still held.
    if (JwtGuard.revokedUsers.size >= JwtGuard.MAX_REVOKED_USERS) {
      JwtGuard.revokedUsers.pruneExpired();
    }
    JwtGuard.revokedUsers.set(userId, true);
    for (const [token, cached] of JwtGuard.tokenCache.entries()) {
      if (cached.userPayload?.id === userId) {
        JwtGuard.tokenCache.delete(token);
      }
    }
  }

  /**
   * Session liveness, cached briefly.
   *
   * Reading the table on every request would put a query in front of all 194
   * authenticated endpoints. The cache is the entire cost of revocation: a
   * session revoked now keeps working for at most SESSION_STATE_TTL_MS. Fifteen
   * seconds is short enough to feel immediate to the person clicking "sign
   * out", and to the attacker holding the token, and long enough that the table
   * is not read on every request of every user.
   *
   * A lookup failure is cached as ACTIVE rather than revoked: a database blip
   * must not sign the whole application out. The session table is a revocation
   * list, and failing open on a revocation list is the conventional trade —
   * the alternative turns one slow query into a total outage.
   */
  /** Methods that cannot change state, so cannot be a CSRF target. */
  private static readonly SIGN_UP_HANDOVER_MS = 10 * 60 * 1000;
  private static readonly SAFE_METHODS = new Set(['GET', 'HEAD', 'OPTIONS']);

  private static readonly SESSION_STATE_TTL_MS = 15 * 1000;
  private static readonly sessionState = new Map<
    string,
    { active: boolean; userId: string | null; expiresAt: number }
  >();

  /** Drops a session from the cache so a revocation is felt immediately. */
  public static forgetSession(sessionId: string): void {
    JwtGuard.sessionState.delete(sessionId);
  }

  /**
   * A session's liveness AND its owner, cached briefly.
   *
   * The owner is part of the answer rather than a separate lookup because the
   * two are only meaningful together: "is this session live" is not a security
   * question on its own, and answering it alone is what let a live session
   * belonging to anybody vouch for a revoked token belonging to someone else.
   *
   * A lookup failure returns null, which the caller treats as a refusal. This
   * fails CLOSED, unlike the user-revocation list above: that one is an
   * exception list where failing open costs a delayed logout, while this is the
   * mechanism that makes a session valid at all, and failing open there would
   * turn one slow query into "every revoked session works again".
   */
  private async resolveSession(
    sessionId: string,
  ): Promise<{ active: boolean; userId: string | null } | null> {
    const now = Date.now();
    const hit = JwtGuard.sessionState.get(sessionId);
    if (hit && hit.expiresAt > now) {
      return { active: hit.active, userId: hit.userId };
    }

    let resolved: { active: boolean; userId: string | null };
    try {
      const session = await this.prisma.userSession.findUnique({
        where: { id: sessionId },
        select: { revoked: true, expiresAt: true, userId: true },
      });
      resolved = {
        active: Boolean(
          session && !session.revoked && session.expiresAt > new Date(),
        ),
        userId: session?.userId ?? null,
      };
    } catch (e) {
      this.logger.warn(
        `session state lookup failed; refusing the request: ${(e as Error).message}`,
      );
      return null;
    }

    // Bound the map so a long-running process cannot accumulate one entry per
    // session ever seen.
    if (JwtGuard.sessionState.size > 10_000) {
      for (const [key, value] of JwtGuard.sessionState) {
        if (value.expiresAt <= now) JwtGuard.sessionState.delete(key);
      }
      if (JwtGuard.sessionState.size > 10_000) JwtGuard.sessionState.clear();
    }

    JwtGuard.sessionState.set(sessionId, {
      ...resolved,
      expiresAt: now + JwtGuard.SESSION_STATE_TTL_MS,
    });
    if (resolved.active) this.markSessionUsed(sessionId);
    return resolved;
  }

  /**
   * Records that a session has been used: on its first use, then at most once
   * a minute. Runs on a cache miss only, so a busy session costs one cheap,
   * mostly no-op UPDATE per cache period.
   *
   * The first use is what tells refresh-token recovery that a successor
   * reached its owner (UserSessionService.recoverLostRotation): an unused
   * successor is evidence of a lost response, a used one is not. It also keeps
   * the device list's "last active" honest — nothing wrote it after sign-in.
   * Fire-and-forget: a failed write costs accuracy, never the request.
   */
  private markSessionUsed(sessionId: string): void {
    try {
      // Not awaited on purpose: the request never waits on bookkeeping.
      void this.prisma.$executeRaw`
        UPDATE "UserSession" SET "lastActiveAt" = now()
        WHERE id = ${sessionId}
          AND ("lastActiveAt" = "createdAt"
               OR "lastActiveAt" < now() - interval '60 seconds')
      `.catch(() => undefined);
    } catch {
      // A synchronous failure (no client) is as harmless as an async one.
    }
  }

  public static isUserRevoked(userId: string): boolean {
    return JwtGuard.revokedUsers.get(userId) === true;
  }

  /**
   * Lifts a revocation.
   *
   * Recovering an account has to be total: if anything revoked the user (an
   * admin action, or a pre-30-day-window code path that deleted immediately),
   * leaving the id in this set would silently 401 every request from an account
   * the database now says is ACTIVE, with no way to clear it short of a redeploy.
   */
  public static unrevokeUser(userId: string): void {
    if (!userId) return;
    JwtGuard.revokedUsers.delete(userId);
    JwtGuard.accountStatusCache.delete(userId);
  }

  // ── JWKS cache (asymmetric ES256/RS256 signing keys) ──────────────────────
  // Supabase's current signing key is asymmetric (ECC P-256 → ES256 tokens), so
  // the legacy HS256 shared secret can't verify current tokens. We fetch the
  // project's public JWKS ONCE, cache the public keys by `kid` in memory, and
  // verify every token's signature locally (zero network calls per request).
  // A cache miss on an unknown `kid` triggers a single throttled refresh (keys
  // rotate rarely), so a rotation self-heals without a redeploy.
  private static jwksKeys = new Map<string, KeyObject>();
  private static jwksLastFetch = 0;
  private static jwksLastAttempt = 0;
  private static jwksInFlight: Promise<void> | null = null;
  private static warmed = false;
  private static readonly JWKS_MIN_REFRESH_MS = 5 * 60 * 1000;
  /**
   * The floor between ANY two JWKS fetches, forced ones included.
   *
   * A token naming an unknown `kid` forces a refresh, and `force` used to skip
   * every throttle, so a stream of tokens with made-up `kid`s was one outbound
   * fetch to Supabase per request. The rate limiter's `peekUserId` goes through
   * the same lookup on every request, so it was reachable without signing in.
   * A real key rotation still heals within this window; until then the remote
   * fallback verifies tokens signed with the new key.
   */
  private static readonly JWKS_MIN_ATTEMPT_GAP_MS = 30 * 1000;
  // Fixed asymmetric allowlist — the ONLY algorithms accepted on the local JWKS
  // path. Symmetric (HS*) and `none` are deliberately excluded here.
  private static readonly ASYMMETRIC_ALGS: jwt.Algorithm[] = [
    'ES256',
    'ES384',
    'ES512',
    'RS256',
    'RS384',
    'RS512',
    'PS256',
    'PS384',
    'PS512',
  ];

  private static claimMismatchWarned = false;

  /** `jsonwebtoken` errors that mean the signature or structure is bad. */
  private static isSignatureFailure(e: unknown): boolean {
    return (
      e instanceof jwt.JsonWebTokenError &&
      !(e instanceof jwt.TokenExpiredError) &&
      /^(invalid signature|jwt malformed|invalid token|invalid algorithm|jwt signature is required)/.test(
        e.message,
      )
    );
  }

  /** Errors raised only once the signature has already verified. */
  private static isClaimMismatch(e: unknown): boolean {
    return (
      e instanceof jwt.NotBeforeError ||
      (e instanceof jwt.JsonWebTokenError &&
        /^jwt (issuer|audience) invalid/.test(e.message))
    );
  }

  /**
   * Once per process: a genuine token failing a pin means this deployment's
   * SUPABASE_URL (the issuer pin) is wrong, which is an operator problem, not
   * an attack. Names the expected and actual issuer, never the token.
   */
  private static warnClaimMismatchOnce(
    logger: Logger,
    token: string,
    e: unknown,
  ): void {
    if (JwtGuard.claimMismatchWarned) return;
    JwtGuard.claimMismatchWarned = true;
    const decoded = jwt.decode(token);
    const actual =
      isRecord(decoded) && typeof decoded.iss === 'string'
        ? decoded.iss
        : '(none)';
    logger.warn(
      `Token signed by our key failed a claim check (${errorMessage(e)}); expected issuer ${JwtGuard.expectedIssuer() ?? '(unset)'}, token issuer ${actual}. Check SUPABASE_URL. Falling back to remote validation.`,
    );
  }

  /** The `iss` every Supabase token from THIS project carries. */
  private static expectedIssuer(): string | null {
    const base = config.auth.supabase.url;
    if (!base || base.includes('placeholder')) return null;
    return `${base}/auth/v1`;
  }

  private static jwksUrl(): string | null {
    const base = config.auth.supabase.url;
    if (!base || base.includes('placeholder')) return null;
    return `${base}/auth/v1/.well-known/jwks.json`;
  }

  private static async refreshJwks(force = false): Promise<void> {
    const now = Date.now();
    if (
      !force &&
      now - this.jwksLastFetch < this.JWKS_MIN_REFRESH_MS &&
      this.jwksKeys.size > 0
    )
      return;
    if (this.jwksInFlight) return this.jwksInFlight;
    if (now - this.jwksLastAttempt < this.JWKS_MIN_ATTEMPT_GAP_MS) return;
    const url = this.jwksUrl();
    if (!url) return;
    this.jwksLastAttempt = now;

    this.jwksInFlight = (async () => {
      try {
        const res = await fetch(url);
        if (!res.ok) return;
        const body: unknown = await res.json();
        const keys: unknown[] =
          isRecord(body) && Array.isArray(body.keys) ? body.keys : [];
        const next = new Map<string, KeyObject>();
        for (const jwk of keys) {
          // Keys are looked up by the token header's `kid`, which is a string.
          if (!isRecord(jwk) || typeof jwk.kid !== 'string' || !jwk.kid)
            continue;
          try {
            next.set(
              jwk.kid,
              createPublicKey({ key: jwk as JsonWebKey, format: 'jwk' }),
            );
          } catch {
            /* skip unusable key */
          }
        }
        if (next.size > 0) {
          this.jwksKeys = next;
          this.jwksLastFetch = Date.now();
        }
      } catch {
        /* network hiccup — keep existing cache, remote fallback covers gaps */
      } finally {
        this.jwksInFlight = null;
      }
    })();
    return this.jwksInFlight;
  }

  private static async getSigningKey(kid: string): Promise<KeyObject | null> {
    let key = this.jwksKeys.get(kid);
    if (key) return key;
    await this.refreshJwks(this.jwksKeys.size === 0); // force only on a cold cache
    key = this.jwksKeys.get(kid);
    if (key) return key;
    // Unknown kid with a warm-but-stale cache → one forced refresh (rotation).
    await this.refreshJwks(true);
    return this.jwksKeys.get(kid) || null;
  }

  private static setCache(token: string, entry: CachedTokenUser) {
    if (this.tokenCache.size >= this.MAX_CACHE_SIZE) {
      const now = Date.now();
      for (const [k, v] of this.tokenCache.entries()) {
        if (v.expiresAt <= now) {
          this.tokenCache.delete(k);
        }
      }
      if (this.tokenCache.size >= this.MAX_CACHE_SIZE) {
        const oldest = this.tokenCache.keys().next();
        if (!oldest.done) this.tokenCache.delete(oldest.value);
      }
    }
    this.tokenCache.set(token, entry);
  }

  constructor(
    private supabaseService: SupabaseService,
    private readonly prisma: PrismaService,
    private readonly reflector: Reflector,
    private readonly legalConsent: LegalConsentService,
  ) {
    // Warm the JWKS cache once at boot so the very first authenticated request
    // doesn't pay the JWKS fetch, and log the result so it's obvious in the
    // startup logs whether local (fast) verification is active.
    if (!JwtGuard.warmed) {
      JwtGuard.warmed = true;
      const url = JwtGuard.jwksUrl();
      if (!url) {
        this.logger.warn(
          '[JwtGuard] SUPABASE_URL not set — JWKS local verification disabled, using remote auth fallback.',
        );
      } else {
        JwtGuard.refreshJwks(true)
          .then(() => {
            const n = JwtGuard.jwksKeys.size;
            if (n > 0) {
              this.logger.log(
                `[JwtGuard] Loaded ${n} JWKS signing key(s) — local (0-network) token verification ACTIVE.`,
              );
            } else {
              this.logger.warn(
                `[JwtGuard] JWKS fetch returned no keys from ${url} — falling back to remote auth.`,
              );
            }
          })
          .catch((e) =>
            this.logger.warn(
              `[JwtGuard] JWKS warm failed (${errorMessage(e)}) — remote auth fallback in use.`,
            ),
          );
      }
    }
  }

  async canActivate(context: ExecutionContext): Promise<boolean> {
    const request = context.switchToHttp().getRequest<GuardRequest>();

    /**
     * Cookie first, Authorization header second.
     *
     * The cookie is the direction of travel: it is HttpOnly, so a script on the
     * origin cannot read it, and it carries a session id the server can revoke.
     * The header path stays because clients already hold tokens issued before
     * cookies existed, and because it is the only thing an `<img>` tag cannot
     * send — media routes will need the cookie. Both are verified identically;
     * neither is trusted more than the other.
     */
    const cookieToken = request.cookies?.[USER_ACCESS_COOKIE];
    const authHeader = request.headers.authorization;
    const token =
      (typeof cookieToken === 'string' && cookieToken.trim()) ||
      (typeof authHeader === 'string'
        ? authHeader.replace('Bearer ', '').trim()
        : '');

    if (!token) {
      throw new UnauthorizedException('Missing authorization header');
    }

    /**
     * A bearer token is refused unless the route asks for one.
     *
     * The cookie path can be revoked; the header path cannot. A Supabase access
     * token is valid for its full hour on signature alone and names no session,
     * so the check below — the one that makes "sign out this device", "sign out
     * everywhere" and a password change actually stop a session — has nothing to
     * consult for a bearer caller and used to be skipped entirely for them.
     *
     * That made the control optional in the most direct way possible: a token
     * lifted out of a browser's cookie jar and replayed in an `Authorization`
     * header bypassed every revocation the account had performed, for up to an
     * hour. The fix is not to check harder on that path, because there is
     * nothing to check — it is to stop accepting it where a cookie is the
     * credential.
     *
     * See `AllowBearerToken` for the one flow that still needs it.
     */
    const usedCookieToken = Boolean(
      typeof cookieToken === 'string' && cookieToken.trim(),
    );

    /**
     * A bearer token that NAMES a session is accepted; one that does not is
     * still refused.
     *
     * This is the whole of the change that lets the installed app
     * authenticate. The objection to bearer tokens above is not that the header
     * is weaker than the cookie — both are verified identically — it is that a
     * bare token has no session to look up, so the revocation checks further
     * down had nothing to consult and were skipped. A caller that sends
     * `x-session-id` supplies exactly what was missing, and the block below
     * then runs the SAME liveness and ownership checks it runs for a cookie.
     *
     * So this widens what may authenticate without widening what goes
     * unchecked. The id is not trusted here — nothing is taken on its word;
     * it is resolved against the session table and matched to the token's own
     * user before the request proceeds.
     */
    const rawHeaderSessionId = request.headers?.[USER_SESSION_ID_HEADER];
    const headerSessionId =
      typeof rawHeaderSessionId === 'string' ? rawHeaderSessionId.trim() : '';
    const sessionBoundBearer = !usedCookieToken && Boolean(headerSessionId);

    if (!usedCookieToken && !sessionBoundBearer) {
      const bearerAllowed = this.reflector.getAllAndOverride<boolean>(
        ALLOW_BEARER_TOKEN_KEY,
        [context.getHandler(), context.getClass()],
      );
      if (!bearerAllowed) {
        throw new UnauthorizedException('Session has been signed out');
      }
    }

    /**
     * CSRF, for cookie-authenticated mutations only.
     *
     * Moving the session into a cookie introduced this: a bearer token cannot
     * be forged from another site because a page there cannot read it, but a
     * cookie is attached by the browser to whatever request it is asked to
     * make. SameSite=Strict is the first line and a good one, yet the cookie
     * domain is the registrable domain, so every subdomain counts as same-site
     * — SameSite says nothing about a request from one of those.
     *
     * Scoped deliberately: only when the credential came from the cookie (a
     * Bearer caller is not CSRF-able) and only on mutating methods. The token
     * is the readable `mf_csrf` cookie echoed in a header, which a cross-site
     * page cannot read and therefore cannot echo.
     */
    const usedCookie = usedCookieToken;
    const method = (request.method || '').toUpperCase();
    if (usedCookie && !JwtGuard.SAFE_METHODS.has(method)) {
      const header = request.headers['x-csrf-token'];
      const cookie = request.cookies?.[USER_CSRF_COOKIE];
      if (
        typeof header !== 'string' ||
        typeof cookie !== 'string' ||
        !cookie ||
        !constantTimeEquals(header, cookie)
      ) {
        throw new ForbiddenException('CSRF validation failed');
      }
    }

    if (!this.supabaseService.isConfigured) {
      throw new UnauthorizedException(
        'Supabase Auth is not configured on this server',
      );
    }

    const userPayload = await this.validateToken(token);
    if (!userPayload) {
      throw new UnauthorizedException(
        'Invalid or expired authentication token',
      );
    }

    if (userPayload.id && JwtGuard.isUserRevoked(userPayload.id)) {
      throw new UnauthorizedException(
        'Account has been deleted or deactivated',
      );
    }

    /**
     * A revoked session must stop working NOW, not when its access token
     * expires.
     *
     * The access token is a Supabase JWT and stays cryptographically valid for
     * its full hour no matter what we do to our own records — so without this,
     * "sign out this device" revoked a row that nothing consulted, and the
     * signed-out device kept making authenticated requests for up to an hour.
     * Revocation only prevented the NEXT refresh, which is not what the button
     * says and not what someone signing out a device they do not recognise
     * needs.
     *
     * Only requests carrying a session id are checked, which is every
     * cookie-authenticated request. A bearer token from a client that predates
     * cookies has no session to check and is left alone.
     */
    /**
     * Cookie callers and native app callers are checked identically here.
     *
     * The only path that still skips this is the signup handover marked
     * `@AllowBearerToken` — a bare token on a route where the session row does
     * not exist yet, because the call is on its way to creating it. That
     * exemption is unchanged and deliberately narrow; anything else reaching
     * this point names a session and gets it verified.
     *
     * The id is taken from the COOKIE whenever the credential was a cookie. A
     * request that authenticated by cookie cannot substitute a header here, so
     * there is no way to downgrade a cookie session onto an id of the caller's
     * choosing.
     */
    const legacyBearerHandover = !usedCookie && !sessionBoundBearer;

    if (legacyBearerHandover) await this.assertSignUpHandover(userPayload);

    // Our own token works only beside the session it was issued for, so a copy
    // taken from a signed-out device cannot borrow another session's id.
    // Provider tokens carry no session: they are accepted until every client
    // has renewed once, and on the sign-up hand-over.
    const presentedSessionId = usedCookie
      ? request.cookies?.[USER_SESSION_ID_COOKIE]
      : headerSessionId;
    if (userPayload.sessionId && userPayload.sessionId !== presentedSessionId) {
      throw new UnauthorizedException('Session has been signed out');
    }

    /**
     * The account-status and legal lookups depend only on who the token names,
     * so they START now, beside the session lookup, instead of one after
     * another. On a cold cache (a launch, or a new access token) that was three
     * serial database round trips before any route could run.
     *
     * Only the fetching overlaps. The checks below still judge in the same
     * order — session, then account, then legal — so a signed-out session is
     * still reported as signed out, never as a suspension. Both are reads.
     */
    const prefetchedStatus = userPayload?.id
      ? this.resolveAccountStatus(userPayload.id)
      : undefined;
    const prefetchedLegal = this.legalCheckApplies(context, userPayload)
      ? this.legalConsent.isSatisfied(userPayload.id)
      : undefined;
    // Observed here so an early refusal never leaves it unhandled; the
    // check below still awaits the original and rethrows its failure.
    prefetchedLegal?.catch(() => undefined);

    if (!legacyBearerHandover) {
      const sessionId = presentedSessionId;

      // The id must be PRESENT. Treating its absence as "nothing to check" made
      // revocation optional: a stolen cookie jar with `mf_sid` removed skipped
      // the check entirely and the revoked token kept working. Anything
      // authenticating by cookie has a session, so a cookie request without one
      // is not a legacy client, it is a tampered request.
      if (typeof sessionId !== 'string' || !sessionId) {
        throw new UnauthorizedException('Session has been signed out');
      }

      const session = await this.resolveSession(sessionId);

      // And it must be THIS user's. Without the ownership check the id was just
      // a liveness token that any live session satisfied — an attacker could
      // pair a revoked access token with a session id from their own account
      // and be served the victim's data, because identity came from the JWT and
      // liveness from an unrelated row.
      if (!session || !session.active || session.userId !== userPayload.id) {
        throw new UnauthorizedException({
          message: 'Session has been signed out',
          error: 'Unauthorized',
          statusCode: 401,
          // Tells clients to sign out instead of showing an error. Only for a
          // session that was found ended: `null` is a lookup that failed, and a
          // database hiccup must never sign everyone out.
          ...(session ? { code: SESSION_ENDED_CODE } : {}),
        });
      }
    }

    // Suspension is enforced here, not on the screen the client chooses to
    // render. A suspended account keeps a working session by design so it can
    // be told what happened and appeal, but every route that is not explicitly
    // marked `@AllowSuspended()` is refused server-side.
    await this.enforceAccountStatus(context, userPayload, prefetchedStatus);

    // Mandatory legal acceptance, enforced beside the other two lifecycle
    // gates rather than by the modal the client chooses to render. A second
    // tab, the browser's back button, a direct URL, a hand-driven REST call and
    // a replayed access token all land here.
    await this.enforceLegalAcknowledgement(
      context,
      userPayload,
      prefetchedLegal,
    );

    request.user = legacyBearerHandover
      ? { ...userPayload, signUpHandover: true }
      : userPayload;
    return true;
  }

  /**
   * A provider token with no session behind it is accepted for one thing: the
   * end of a sign-up. It must come from an emailed code, for an address
   * confirmed minutes ago; any other provider sign-in has to use our login.
   */
  private async assertSignUpHandover(user: AuthenticatedUser): Promise<void> {
    const amr = (await this.peekClaims(user.token))?.amr;
    const fromCode =
      Array.isArray(amr) &&
      amr.length > 0 &&
      amr.every((entry: unknown) => isRecord(entry) && entry.method === 'otp');
    const confirmedAt = fromCode
      ? (await this.supabaseService.client.auth.admin.getUserById(user.id)).data
          ?.user?.email_confirmed_at
      : null;
    const age = Date.now() - Date.parse(confirmedAt ?? '');
    if (!(age < JwtGuard.SIGN_UP_HANDOVER_MS)) {
      throw new UnauthorizedException('Session has been signed out');
    }
  }

  /**
   * Refuses a suspended account on everything except the suspension flow.
   *
   * The thrown error carries a machine-readable `code` so the client can show
   * the suspension screen instead of a generic error toast. BANNED and DELETED
   * are refused at sign-in and here too (an old token outlives the ban), apart
   * from the profile-sync routes — a ban is not appealable through this route.
   */
  private async enforceAccountStatus(
    context: ExecutionContext,
    userPayload: AuthenticatedUser,
    prefetched?: Promise<string | null>,
  ): Promise<void> {
    const userId = userPayload?.id;
    if (!userId) return;

    // The two gates are resolved independently: `@AllowSuspended()` opens the
    // appeal flow to a suspended account and says nothing about a deleting one,
    // so an early return on it would have let a PENDING_DELETION account file
    // suspension appeals. Each state consults only its own decorator.
    const suspensionAllowed = this.reflector.getAllAndOverride<boolean>(
      ALLOW_SUSPENDED_KEY,
      [context.getHandler(), context.getClass()],
    );

    const status = await (prefetched ?? this.resolveAccountStatus(userId));

    // BANNED and DELETED are terminal and refused at sign-in, but a session or
    // access token minted BEFORE the ban / purge stays cryptographically valid,
    // so the guard has to refuse them too. The one exception is the
    // profile-sync family (`sync`, `session`, `revoke-all`), which is the only
    // route set marked both @AllowSuspended() and @AllowPendingDeletion(): the
    // client learns the account state from it and can sign itself out.
    if (status === 'BANNED' || status === 'DELETED') {
      const deletionAllowed = this.reflector.getAllAndOverride<boolean>(
        ALLOW_PENDING_DELETION_KEY,
        [context.getHandler(), context.getClass()],
      );
      if (!(suspensionAllowed && deletionAllowed)) {
        throw new ForbiddenException({
          code: status === 'BANNED' ? BANNED_ERROR_CODE : DELETED_ERROR_CODE,
          message:
            status === 'BANNED'
              ? 'This account has been banned.'
              : 'This account no longer exists.',
        });
      }
    }

    if (status === 'SUSPENDED' && !suspensionAllowed) {
      throw new ForbiddenException({
        code: SUSPENDED_ERROR_CODE,
        message:
          'This account is suspended. You can request a review from the suspension screen.',
      });
    }

    // An account inside its 30-day deletion window keeps a valid session on
    // purpose — that is the only way its owner can come back and recover it —
    // so the restriction has to be enforced here rather than by the screen the
    // client chooses to render. Opening a second tab, replaying an old access
    // token, driving the REST API by hand or reconnecting a socket all land on
    // this check. Only `@AllowPendingDeletion()` routes get through.
    if (status === 'PENDING_DELETION') {
      const deletionAllowed = this.reflector.getAllAndOverride<boolean>(
        ALLOW_PENDING_DELETION_KEY,
        [context.getHandler(), context.getClass()],
      );
      if (!deletionAllowed) {
        throw new ForbiddenException({
          code: PENDING_DELETION_ERROR_CODE,
          message:
            'This account is scheduled for deletion. Recover it to continue using Meetifyy.',
        });
      }
    }
  }

  /**
   * Refuses an account that has not accepted every currently required legal
   * version, on everything except the flow that lets them accept.
   *
   * Deliberately the LAST gate: a suspended or deleting account has a more
   * specific screen to see, and asking someone to accept new Terms for a
   * product they cannot use would be both confusing and pointless.
   *
   * `LegalConsentService` answers from cache, and answers instantly when no
   * document requires acknowledgement — which is the normal state of the
   * system — so this adds no query to the common request.
   */
  /** Whether this route requires current legal acceptance from this user. */
  private legalCheckApplies(
    context: ExecutionContext,
    userPayload: AuthenticatedUser,
  ): boolean {
    if (!userPayload?.id) return false;
    return !this.reflector.getAllAndOverride<boolean>(
      ALLOW_PENDING_LEGAL_ACK_KEY,
      [context.getHandler(), context.getClass()],
    );
  }

  private async enforceLegalAcknowledgement(
    context: ExecutionContext,
    userPayload: AuthenticatedUser,
    prefetched?: Promise<boolean>,
  ): Promise<void> {
    if (!this.legalCheckApplies(context, userPayload)) return;

    const satisfied = await (prefetched ??
      this.legalConsent.isSatisfied(userPayload.id));
    if (satisfied) return;

    throw new ForbiddenException({
      code: LEGAL_ACK_ERROR_CODE,
      message:
        'Meetifyy has updated its policies. Review and accept them to continue.',
    });
  }

  /** Cached account-status read, so this costs one query per user per window. */
  private async resolveAccountStatus(userId: string): Promise<string | null> {
    const cached = JwtGuard.accountStatusCache.get(userId);
    if (cached) return cached;

    try {
      const row = await this.prisma.user.findUnique({
        where: { id: userId },
        select: { accountStatus: true },
      });
      const status = row?.accountStatus ?? null;
      if (status) {
        if (
          JwtGuard.accountStatusCache.size >= JwtGuard.MAX_STATUS_CACHE_SIZE
        ) {
          JwtGuard.accountStatusCache.pruneExpired();
        }
        JwtGuard.accountStatusCache.set(userId, status);
      }
      return status;
    } catch (error) {
      // Never fail an authenticated request because the status lookup broke;
      // the gate is a restriction, and a database blip must not lock everyone
      // out of the app.
      this.logger.warn(
        `account-status lookup failed user=${userId} error=${(error as Error).message}`,
      );
      return null;
    }
  }

  /**
   * Validates the token and returns a normalized user payload, or null if the
   * token is invalid/expired. Never trusts an unverified payload.
   */
  public async validateToken(token: string): Promise<AuthenticatedUser | null> {
    const now = Date.now();
    const cached = JwtGuard.tokenCache.get(token);
    if (cached && cached.expiresAt > now) {
      return cached.userPayload;
    }
    if (cached) {
      // Expired cache entry — drop it and re-validate.
      JwtGuard.tokenCache.delete(token);
    }

    const header = this.parseHeader(token);
    const alg = header?.alg;

    if (isOwnAccessToken(header)) {
      const claims = verifyAccessToken(token);
      if (!claims) return null;
      const userPayload: AuthenticatedUser = {
        id: claims.userId,
        email: claims.email,
        user_metadata: {},
        token,
        sessionId: claims.sessionId,
      };
      JwtGuard.setCache(token, {
        userPayload,
        expiresAt: Math.min(claims.expiresAt, now + JwtGuard.CACHE_TTL_MS),
      });
      return userPayload;
    }

    // Only called with a payload whose signature has been verified.
    const normalize = (
      payload: string | jwt.JwtPayload,
    ): AuthenticatedUser | null => {
      if (typeof payload === 'string') return null;
      const userId = subjectOf(payload);
      if (!userId) return null;
      const metadata = isRecord(payload.user_metadata)
        ? payload.user_metadata
        : isRecord(payload.raw_user_meta_data)
          ? payload.raw_user_meta_data
          : {};
      const normalizedPayload: AuthenticatedUser = {
        id: userId,
        email: stringClaim(payload, 'email') || `${userId}@meetifyy.user`,
        user_metadata: metadata,
        // Not present in Supabase access tokens — auth.service resolves it via
        // the admin API on the new-account path when needed.
        email_confirmed_at: timestampClaim(payload, 'email_confirmed_at'),
        confirmed_at: timestampClaim(payload, 'confirmed_at'),
        token,
      };

      const tokenExp = this.parseExp(token);
      const expiresAt = tokenExp
        ? Math.min(tokenExp * 1000, now + JwtGuard.CACHE_TTL_MS)
        : now + JwtGuard.CACHE_TTL_MS;
      JwtGuard.setCache(token, { userPayload: normalizedPayload, expiresAt });

      return normalizedPayload;
    };

    // Fast path 1: asymmetric tokens (ES256/RS256) — Supabase's current signing
    // scheme. Verify locally against the cached JWKS public key (no per-request
    // network). This is what makes authenticated requests ~0ms in steady state.
    //
    // SECURITY: the `algorithms` allowlist is FIXED server-side to asymmetric
    // algorithms only — it is NEVER derived from the attacker-controlled header.
    // That closes the algorithm-confusion / `alg:none` / RS→HS downgrade class
    // (an attacker knows the public key, so accepting HS256 here would let them
    // forge tokens by HMAC-ing with it). We also pin the issuer to THIS project.
    if (
      header?.kid &&
      alg &&
      JwtGuard.ASYMMETRIC_ALGS.includes(alg as jwt.Algorithm)
    ) {
      let key: KeyObject | null = null;
      try {
        key = await JwtGuard.getSigningKey(header.kid);
      } catch (e) {
        // The lookup itself failed, which says nothing about the token.
        this.logger.warn(
          `JWKS key lookup failed (${errorMessage(e)}); falling back to remote`,
        );
      }
      if (key) {
        try {
          const issuer = JwtGuard.expectedIssuer();
          const payload = jwt.verify(token, key, {
            algorithms: JwtGuard.ASYMMETRIC_ALGS,
            ...(issuer ? { issuer } : {}),
          });
          return normalize(payload);
        } catch (e) {
          if (e instanceof jwt.TokenExpiredError) return null;
          // The token names a key we HOLD and its SIGNATURE does not verify
          // (invalid signature, malformed, wrong algorithm): it is forged, and
          // asking Supabase only hands anyone with a made-up token an outbound
          // call per request. An unknown `kid` (a rotation we have not fetched
          // yet) or no JWKS at all reaches the remote check below.
          if (JwtGuard.isSignatureFailure(e)) return null;
          // A claim mismatch (issuer, not-before) is only reported AFTER the
          // signature verified, so the token is genuine and it is our config
          // that disagrees. Keep the remote check rather than lock everyone out.
          if (JwtGuard.isClaimMismatch(e)) {
            JwtGuard.warnClaimMismatchOnce(this.logger, token, e);
          } else {
            this.logger.warn(
              `Local JWKS verify failed (${errorMessage(e)}); falling back to remote`,
            );
          }
        }
      }
    }

    // Fast path 2: legacy HS256 shared secret, if the project still issues HS256.
    const secret = config.auth.supabase.jwtSecret;
    if (secret && alg === 'HS256') {
      try {
        const payload = jwt.verify(token, secret, {
          algorithms: ['HS256'],
        });
        return normalize(payload);
      } catch (e) {
        if (e instanceof jwt.TokenExpiredError) return null;
        this.logger.warn(
          `Local HS256 verify failed (${(e as Error).message}); falling back to remote validation`,
        );
      }
    }

    // Fallback: authoritative remote validation against Supabase Auth.
    try {
      const { data, error } =
        await this.supabaseService.client.auth.getUser(token);
      if (error || !data?.user) {
        return null;
      }
      const user = data.user;
      const normalizedPayload: AuthenticatedUser = {
        id: user.id,
        email: user.email || `${user.id}@meetifyy.user`,
        user_metadata: user.user_metadata || {},
        email_confirmed_at: user.email_confirmed_at,
        confirmed_at: user.confirmed_at,
        token,
      };

      const tokenExp = this.parseExp(token);
      const expiresAt = tokenExp
        ? Math.min(tokenExp * 1000, now + JwtGuard.CACHE_TTL_MS)
        : now + JwtGuard.CACHE_TTL_MS;
      JwtGuard.setCache(token, { userPayload: normalizedPayload, expiresAt });

      return normalizedPayload;
    } catch (e) {
      this.logger.warn(`Token validation error: ${(e as Error).message}`);
      return null;
    }
  }

  /**
   * The user id a token proves, or null — WITHOUT ever calling Supabase.
   *
   * Used by the rate limiter, which needs an identity for every request but
   * must not become an amplifier: `validateToken` falls back to a remote
   * `auth.getUser` call when local verification fails, so a flood of garbage
   * tokens would turn one attacker into one outbound Supabase request per
   * request. This path answers only from the token cache or from local
   * signature verification, and returns null rather than reaching out.
   *
   * The signature is still verified. Decoding `sub` without verifying would let
   * a caller pick any identity: either minting endless fresh buckets, or —
   * worse — deliberately spending a victim's budget to lock them out.
   */
  public async peekUserId(token: string): Promise<string | null> {
    if (!token) return null;

    const cached = JwtGuard.tokenCache.get(token);
    if (cached && cached.expiresAt > Date.now()) {
      return cached.userPayload?.id ?? null;
    }

    const header = this.parseHeader(token);
    const alg = header?.alg;

    if (isOwnAccessToken(header)) {
      return verifyAccessToken(token)?.userId ?? null;
    }

    if (
      header?.kid &&
      alg &&
      JwtGuard.ASYMMETRIC_ALGS.includes(alg as jwt.Algorithm)
    ) {
      try {
        const key = await JwtGuard.getSigningKey(header.kid);
        if (key) {
          const issuer = JwtGuard.expectedIssuer();
          const payload = jwt.verify(token, key, {
            algorithms: JwtGuard.ASYMMETRIC_ALGS,
            ...(issuer ? { issuer } : {}),
          });
          return typeof payload === 'string' ? null : subjectOf(payload);
        }
      } catch {
        return null;
      }
    }

    const secret = config.auth.supabase.jwtSecret;
    if (secret && alg === 'HS256') {
      try {
        const payload = jwt.verify(token, secret, {
          algorithms: ['HS256'],
        });
        return typeof payload === 'string' ? null : subjectOf(payload);
      } catch {
        return null;
      }
    }

    return null;
  }

  /**
   * The verified claims of a Supabase access token, or null.
   *
   * Signature, expiry and issuer are checked exactly as `peekUserId` does, but
   * the whole payload is returned and the token cache is NOT consulted, because
   * the caller needs claims the cache does not keep (`amr`, `email`). Local
   * verification only — no network call, no session or account lookup — so it
   * proves who signed the token and nothing about whether the session behind it
   * is still live. Only for the one route that deliberately accepts a bare
   * recovery token (`RecoveryTokenGuard`).
   */
  public async peekClaims(
    token: string,
  ): Promise<Record<string, unknown> | null> {
    if (!token) return null;
    const header = this.parseHeader(token);
    const alg = header?.alg;

    try {
      if (
        header?.kid &&
        alg &&
        JwtGuard.ASYMMETRIC_ALGS.includes(alg as jwt.Algorithm)
      ) {
        const key = await JwtGuard.getSigningKey(header.kid);
        if (key) {
          const issuer = JwtGuard.expectedIssuer();
          const payload = jwt.verify(token, key, {
            algorithms: JwtGuard.ASYMMETRIC_ALGS,
            ...(issuer ? { issuer } : {}),
          });
          return isRecord(payload) ? payload : null;
        }
      }

      const secret = config.auth.supabase.jwtSecret;
      if (secret && alg === 'HS256') {
        const payload = jwt.verify(token, secret, { algorithms: ['HS256'] });
        return isRecord(payload) ? payload : null;
      }
    } catch {
      return null;
    }
    return null;
  }

  /** Reads the JOSE header ({alg, kid}) to route verification. Not trusted for auth. */
  private parseHeader(token: string): { alg?: string; kid?: string } | null {
    try {
      const parts = token.split('.');
      if (parts.length !== 3) return null;
      const header: unknown = JSON.parse(
        Buffer.from(parts[0], 'base64url').toString('utf-8'),
      );
      if (!isRecord(header)) return null;
      return {
        alg: typeof header.alg === 'string' ? header.alg : undefined,
        kid: typeof header.kid === 'string' ? header.kid : undefined,
      };
    } catch {
      return null;
    }
  }

  /** Reads the `exp` claim without trusting it for auth — used only to tune cache TTL. */
  private parseExp(token: string): number | undefined {
    try {
      const parts = token.split('.');
      if (parts.length !== 3) return undefined;
      const decoded: unknown = JSON.parse(
        Buffer.from(parts[1], 'base64url').toString('utf-8'),
      );
      return isRecord(decoded) && typeof decoded.exp === 'number'
        ? decoded.exp
        : undefined;
    } catch {
      return undefined;
    }
  }
}

/**
 * The user id a verified token names.
 *
 * Supabase puts it in `sub`; `id` and `user_id` cover tokens minted by older
 * paths. Only a string counts: an id that is not a string can never match a
 * `User.id` row, so accepting one would only defer the failure.
 */
function subjectOf(payload: jwt.JwtPayload): string | null {
  return (
    stringClaim(payload, 'sub') ??
    stringClaim(payload, 'id') ??
    stringClaim(payload, 'user_id') ??
    null
  );
}

/** A confirmation timestamp claim: a string, an explicit null, or absent. */
function timestampClaim(
  payload: jwt.JwtPayload,
  key: string,
): string | null | undefined {
  const value: unknown = payload[key];
  if (value === null) return null;
  return typeof value === 'string' ? value : undefined;
}
