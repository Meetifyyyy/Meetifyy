import * as crypto from 'crypto';
import type { Request, Response } from 'express';
import { config } from '../../config';

/**
 * A cookie `cookie-parser` parsed, if it is a string.
 *
 * cookie-parser types `req.cookies` as `Record<string, any>`, and a cookie
 * written as `j:{...}` really is parsed into an object, so a read that skips
 * this check can hand an object to code expecting a token.
 */
export function readCookie(req: Request, name: string): string | undefined {
  const value: unknown = req.cookies?.[name];
  return typeof value === 'string' ? value : undefined;
}

/**
 * The user session cookies.
 *
 * `mf_` rather than the admin prefix so the two never collide on a shared
 * domain, and so a browser holding both keeps them apart. Outside production
 * the prefix carries the environment (`mf_dev_…`), for the same reason between
 * development and production — see `namePrefix` in auth.config.
 */
export const USER_ACCESS_COOKIE = `${config.auth.cookie.namePrefix}_access`;
export const USER_REFRESH_COOKIE = `${config.auth.cookie.namePrefix}_refresh`;
export const USER_CSRF_COOKIE = `${config.auth.cookie.namePrefix}_csrf`;

/**
 * The current session's id.
 *
 * Needed because the refresh cookie deliberately is not sent to most routes.
 * Its path is `/api/auth/session`, and RFC 6265 path-matching means that does
 * NOT cover `/api/auth/sessions` — prefix alone is not a match unless the next
 * character is a slash. So the device list could not tell which row was the
 * caller's, and "sign out other devices" could not tell which one to spare:
 * it would have signed the user out of the device they were sitting at, which
 * is precisely what that action promises not to do.
 *
 * Carrying the id separately keeps the long-lived credential narrow. The id is
 * not a credential — every operation that takes one is scoped to the caller's
 * own user, so naming a session id grants nothing — but it is HttpOnly anyway,
 * because nothing in the page needs to read it.
 */
export const USER_SESSION_ID_COOKIE = `${config.auth.cookie.namePrefix}_sid`;

/**
 * The same session id, as a header, for clients that cannot hold cookies.
 *
 * The installed app is one: its WebView origin is a different site from the
 * API, so a browser refuses to store `SameSite=Strict` cookies from the login
 * response — measured on a device, every `mf_*` cookie rejected with
 * `SchemefulSameSiteStrict`. The native client therefore holds its credential
 * in the Keychain/Keystore and sends it as a bearer token.
 *
 * This header is what keeps that token REVOCABLE. A bearer token alone names
 * no session, so the liveness and ownership checks in `JwtGuard` — the ones
 * behind "sign out this device", "sign out everywhere" and password-change
 * revocation — have nothing to look up, which is precisely why bearer tokens
 * are refused on ordinary routes. Sent beside the token, the id restores every
 * one of those checks, so the native path is as revocable as the cookie path
 * rather than an exemption from it.
 *
 * It is not a credential on its own, for the same reason the cookie is not:
 * every operation that takes a session id is scoped to the caller's own user.
 */
export const USER_SESSION_ID_HEADER = 'x-session-id';

export interface IssuedUserSessionCookies {
  /**
   * The CSRF token just written to `mf_csrf`, returned for the response body.
   *
   * Same reasoning as the admin flow: the app and the API are not same-site in
   * production, so the frontend cannot read the cookie with `document.cookie`
   * and echo it. Handing it back in the body is no weaker — the cookie remains
   * the server's comparison anchor, and same-origin policy protects a response
   * body exactly as it protects a cookie.
   */
  csrfToken: string;
}

function cookieBase() {
  const { domain, secure, sameSite, path } = config.auth.cookie;
  return { domain, secure, sameSite, path } as const;
}

/**
 * Writes the session cookies for a signed-in user.
 *
 * The access and refresh tokens are HttpOnly, which is the entire point of this
 * module: they used to be handed to the browser in a response body and kept in
 * `localStorage`, where any script on the origin could read them, and where
 * nothing could take them back. A script cannot read these.
 *
 * The refresh cookie is additionally scoped to the refresh endpoint's path, so
 * it is not attached to the hundreds of ordinary API calls that have no use for
 * it — the long-lived credential travels as rarely as possible.
 */
/**
 * Expires host-only copies of the session cookies, when the live ones carry a
 * Domain.
 *
 * A cookie is identified by name, domain AND path, so `mf_sid` set host-only on
 * the API host and `mf_sid` set on `.meetifyy.app` are two cookies, and the
 * browser sends both. It orders them oldest first and the cookie parser keeps
 * the first — so a host-only session id left behind by a deployment that ran
 * without COOKIE_DOMAIN outvoted every session issued after it, for the thirty
 * days it lived. Every new sign-in created a live row and was refused on its
 * first request with "Session has been signed out", against someone else's
 * session id; and `clearUserSessionCookies`, which only ever named the Domain
 * variant, could never remove the stale one.
 *
 * A no-op when no domain is configured: host-only IS the live variant then.
 */
function expireHostOnlyDuplicates(res: Response): void {
  const base = cookieBase();
  if (!base.domain) return;
  const hostOnly = { ...base, domain: undefined };
  res.clearCookie(USER_ACCESS_COOKIE, { ...hostOnly, httpOnly: true });
  res.clearCookie(USER_REFRESH_COOKIE, {
    ...hostOnly,
    httpOnly: true,
    path: '/api/auth/session',
  });
  res.clearCookie(USER_SESSION_ID_COOKIE, { ...hostOnly, httpOnly: true });
  res.clearCookie(USER_CSRF_COOKIE, { ...hostOnly, httpOnly: false });
}

export function issueUserSessionCookies(
  res: Response,
  accessToken: string,
  refreshToken: string,
  accessMaxAgeMs: number,
  refreshMaxAgeMs: number,
  sessionId?: string,
  /** The login's present CSRF token. Kept on renewal: other tabs hold it too. */
  currentCsrfToken?: string,
): IssuedUserSessionCookies {
  const csrfToken = /^[0-9a-f]{64}$/.test(currentCsrfToken ?? '')
    ? currentCsrfToken!
    : crypto.randomBytes(32).toString('hex');
  const base = cookieBase();

  expireHostOnlyDuplicates(res);

  res.cookie(USER_ACCESS_COOKIE, accessToken, {
    ...base,
    httpOnly: true,
    maxAge: accessMaxAgeMs,
  });

  res.cookie(USER_REFRESH_COOKIE, refreshToken, {
    ...base,
    httpOnly: true,
    path: '/api/auth/session',
    maxAge: refreshMaxAgeMs,
  });

  if (sessionId) {
    res.cookie(USER_SESSION_ID_COOKIE, sessionId, {
      ...base,
      httpOnly: true,
      maxAge: refreshMaxAgeMs,
    });
  }

  res.cookie(USER_CSRF_COOKIE, csrfToken, {
    // Readable on purpose. It is not a credential by itself — it is worthless
    // without the HttpOnly cookie beside it, and the client has to be able to
    // echo it back in a header for the double-submit check to mean anything.
    httpOnly: false,
    ...base,
    maxAge: refreshMaxAgeMs,
  });

  return { csrfToken };
}

/**
 * Clears all three.
 *
 * The attributes have to match the ones they were set with or the browser keeps
 * the original cookie — which would leave a "signed out" user still holding a
 * live credential. That is why the refresh cookie repeats its narrower path.
 */
export function clearUserSessionCookies(res: Response): void {
  const base = cookieBase();
  expireHostOnlyDuplicates(res);
  res.clearCookie(USER_ACCESS_COOKIE, { ...base, httpOnly: true });
  res.clearCookie(USER_REFRESH_COOKIE, {
    ...base,
    httpOnly: true,
    path: '/api/auth/session',
  });
  res.clearCookie(USER_SESSION_ID_COOKIE, { ...base, httpOnly: true });
  res.clearCookie(USER_CSRF_COOKIE, { ...base, httpOnly: false });
}
