import * as crypto from 'crypto';
import * as jwt from 'jsonwebtoken';
import { config } from '../../config';
import { APP_ENV, IS_PRODUCTION, IS_STAGING } from '../../config/env';

/**
 * The access token clients hold: ours, not the identity provider's.
 *
 * A provider token is accepted by the provider itself, so a stolen one could
 * change the account there, outside every check this API makes. This one means
 * something only here, lasts minutes, and names the one session it belongs to:
 * `JwtGuard` refuses it beside any other session id.
 */
export const ACCESS_TOKEN_TTL_SECONDS = 15 * 60;

const KEY_ID = 'mf1';
const ISSUER = 'meetifyy-api';

export interface AccessTokenClaims {
  userId: string;
  email: string;
  sessionId: string;
}

/**
 * Derived from the secret the session rows are already sealed with, under its
 * own label, so no environment needs a new variable and the two keys can never
 * stand in for each other. Same sources as `secret-box.ts`.
 */
let cachedKey: Buffer | null = null;
function key(): Buffer {
  if (cachedKey) return cachedKey;
  const material =
    config.auth.sessionSecret ||
    config.auth.supabase.serviceRoleKey ||
    config.auth.supabase.jwtSecret ||
    (IS_PRODUCTION || IS_STAGING ? '' : 'meetifyy-development-session-key');
  if (!material) {
    throw new Error(
      'No secret material configured for access tokens. Set SESSION_SECRET.',
    );
  }
  cachedKey = Buffer.from(
    crypto.hkdfSync(
      'sha256',
      Buffer.from(material, 'utf8'),
      Buffer.from('meetifyy-access-token', 'utf8'),
      Buffer.from('user-access-token-v1', 'utf8'),
      32,
    ),
  );
  return cachedKey;
}

export function issueAccessToken(claims: AccessTokenClaims): string {
  return jwt.sign({ email: claims.email, sid: claims.sessionId }, key(), {
    algorithm: 'HS256',
    keyid: KEY_ID,
    issuer: ISSUER,
    audience: APP_ENV,
    subject: claims.userId,
    expiresIn: ACCESS_TOKEN_TTL_SECONDS,
  });
}

/** Whether a token's (unverified) header claims to be one of ours. */
export function isOwnAccessToken(
  header: { kid?: unknown } | null | undefined,
): boolean {
  return header?.kid === KEY_ID;
}

/** The claims of a valid token of ours, or null. Never calls anything. */
export function verifyAccessToken(
  token: string,
): (AccessTokenClaims & { expiresAt: number }) | null {
  try {
    const payload = jwt.verify(token, key(), {
      algorithms: ['HS256'],
      issuer: ISSUER,
      audience: APP_ENV,
    });
    if (typeof payload === 'string') return null;
    const { sub, exp } = payload;
    const email: unknown = payload.email;
    const sid: unknown = payload.sid;
    if (!sub || !exp || typeof email !== 'string' || typeof sid !== 'string') {
      return null;
    }
    return { userId: sub, email, sessionId: sid, expiresAt: exp * 1000 };
  } catch {
    return null;
  }
}
