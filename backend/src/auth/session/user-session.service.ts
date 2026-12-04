import { Injectable, Logger, Optional } from '@nestjs/common';
import { UserSessionRevokedReason } from '@prisma/client';
import * as crypto from 'crypto';
import { PrismaService } from '../../prisma/prisma.service';
import { DomainEventService } from '../../events/domain-event.service';
import { JwtGuard } from '../../common/guards/jwt.guard';
import { sealSecret, openSecret } from '../../common/crypto/secret-box';
import {
  SIGN_IN_SUBJECT,
  verifyDeviceProof,
  type DeviceProof,
} from './device-proof';

/** How long a refresh token stays usable before the user must sign in again. */
export const REFRESH_TOKEN_TTL_MS = 30 * 24 * 60 * 60 * 1000;

/**
 * How long a revocation takes to be felt on an access token that is already
 * issued.
 *
 * Checking the session table on every request would put a query in front of all
 * 194 authenticated endpoints, so the guard caches the answer. That cache is
 * the entire cost of revocation: a token revoked now keeps working for at most
 * this long. Thirty seconds is short enough that "sign out all devices" feels
 * immediate to the person clicking it and to the attacker holding the token,
 * and long enough that the table is not read on every request of every user.
 */
export const SESSION_STATE_CACHE_MS = 30 * 1000;

/**
 * How long a lost rotation can be recovered (see `recoverLostRotation`).
 *
 * Published grace windows run from a few seconds (Supabase's reuse interval is
 * 10 s) to about 30 s. This is a little longer because it is also narrower:
 * plain reuse intervals accept the parent even after its successor was used,
 * while this requires the successor never to have been used — so an attacker
 * holding the parent inside the window gains a session that is revoked as soon
 * as the real client comes back.
 *
 * It applies only to sessions without a device key (browsers, older apps). An
 * app that proves it is the phone that signed in can recover at any time: a
 * thief cannot make that proof, so there is nobody for the clock to keep out.
 */
export const REFRESH_REUSE_GRACE_MS = 60 * 1000;

/**
 * Delays between attempts to persist a rotated provider token; one attempt per
 * entry, the first immediate.
 */
const PROVIDER_STORE_BACKOFF_MS = [0, 50, 200];

/** A Prisma / system error code, when the thrown value carries one. */
function errorCode(err: unknown): string | undefined {
  if (typeof err === 'object' && err !== null && 'code' in err) {
    const code = (err as { code?: unknown }).code;
    return typeof code === 'string' ? code : undefined;
  }
  return undefined;
}

export interface DeviceInfo {
  ip?: string | null;
  userAgent?: string | null;
  /**
   * True when the request came from the installed app. Decided by the caller
   * from the request's Origin, which a page cannot forge, never from the user
   * agent: an Android WebView presents itself as Chrome on Android, so the UA
   * cannot tell the app from a phone's browser.
   */
  native?: boolean;
  /** The app's `x-device-proof` header, unchecked (see device-proof.ts). */
  proof?: string | null;
}

/** A renewal the server refused. */
export interface RefusedRotation {
  ok: false;
  reason:
    | 'unknown'
    | 'expired'
    | 'revoked'
    | 'replayed'
    /** Tied to a phone, and this proof is missing or already used: try again. */
    | 'proof-required'
    /** Tied to a phone, and this is not that phone. */
    | 'wrong-device';
}

/** The `browser` value recorded for sessions held by the installed app. */
export const APP_CLIENT_LABEL = 'Meetifyy app';

/** What a rotation hands back to the caller, including the provider token. */
export interface RotatedSession extends IssuedSession {
  providerRefreshToken: string | null;
  /**
   * The row this rotation retired, so a caller whose provider refresh fails
   * transiently can put it back with `undoRotation`.
   */
  previousSessionId: string;
}

export interface IssuedSession {
  sessionId: string;
  familyId: string;
  refreshToken: string;
  expiresAt: Date;
}

/**
 * Server-side sessions for regular users.
 *
 * The problem this exists to solve: an access token was a pure bearer
 * credential with nothing behind it. Nothing recorded that a device was signed
 * in, so nothing could sign it out — a copy lifted from one machine kept
 * working, and kept minting new access tokens off the refresh token, until it
 * expired on its own. Logging out cleared the browser it was performed in.
 *
 * Sessions are keyed by a hash of the refresh token, never the token. A
 * database dump therefore yields nothing usable, which is the same reason the
 * admin table has always stored a hash.
 */
/** Published when a login is signed out; RealtimeGateway listens for it. */
export const SESSIONS_REVOKED_EVENT = 'auth.sessionsRevoked';

@Injectable()
export class UserSessionService {
  private readonly logger = new Logger(UserSessionService.name);

  constructor(
    private readonly prisma: PrismaService,
    // Optional so the service still works where no event bus is wired (tests).
    @Optional() private readonly events?: DomainEventService,
  ) {}

  /**
   * Tells every API replica a login was ended, so each closes the realtime
   * sockets it holds for it now. Without this a signed-out device kept
   * receiving messages over its open socket until the next minute's sweep.
   * Fire-and-forget: the sweep remains the backstop. Only for sign-outs, never
   * for a token rotation (that replaces a session within the same login).
   *
   * Naming the account lets each replica check only that account's sockets;
   * without it (the login's rows could not be read) every socket is checked.
   */
  private announceRevocation(userId: string | undefined): void {
    void this.events?.emit(
      SESSIONS_REVOKED_EVENT,
      userId ? { userId } : {},
      [],
    );
  }

  /**
   * 64 random bytes. There is no user-chosen material here and no guessing to
   * defend against, so the stored form is a plain SHA-256 rather than a slow
   * password hash — the same choice the admin sessions make.
   */
  private newRefreshToken(): string {
    return crypto.randomBytes(64).toString('hex');
  }

  hashRefreshToken(token: string): string {
    return crypto.createHash('sha256').update(token).digest('hex');
  }

  /**
   * A short human label for the device list, derived from the user agent.
   *
   * Deliberately coarse. This is shown to the person deciding whether a row is
   * theirs, so "Chrome on Windows" answers the question; anything finer starts
   * to look like tracking and is not more useful for the decision.
   */
  private describe(
    userAgent?: string | null,
    native = false,
  ): {
    deviceName: string;
    browser: string;
    os: string;
  } {
    const ua = (userAgent || '').toLowerCase();

    // Brand tokens before the generic ones: almost every browser's user
    // agent also says "Chrome" or "Safari". Chrome, Firefox and Edge on iOS
    // say CriOS / FxiOS / EdgiOS (and "Safari"), Edge on Android EdgA,
    // Samsung Internet SamsungBrowser (and "Chrome"); they were all listed as
    // Safari or Chrome.
    const browser = /edg(e|a|ios)?\//.test(ua)
      ? 'Edge'
      : ua.includes('samsungbrowser')
        ? 'Samsung Internet'
        : ua.includes('opr/') || ua.includes('opera') || ua.includes('opt/')
          ? 'Opera'
          : ua.includes('crios')
            ? 'Chrome'
            : ua.includes('fxios') || ua.includes('firefox')
              ? 'Firefox'
              : ua.includes('chrome') && !ua.includes('chromium')
                ? 'Chrome'
                : ua.includes('safari')
                  ? 'Safari'
                  : 'Browser';

    const os = ua.includes('android')
      ? 'Android'
      : /iphone|ipad|ipod/.test(ua)
        ? 'iOS'
        : ua.includes('cros')
          ? 'ChromeOS'
          : ua.includes('mac os')
            ? 'macOS'
            : ua.includes('windows')
              ? 'Windows'
              : ua.includes('linux')
                ? 'Linux'
                : 'Unknown device';

    if (native) {
      return {
        deviceName:
          os === 'Unknown device'
            ? APP_CLIENT_LABEL
            : `${APP_CLIENT_LABEL} on ${os}`,
        browser: APP_CLIENT_LABEL,
        os,
      };
    }

    return { deviceName: `${browser} on ${os}`, browser, os };
  }

  /** Starts a new session family — one login on one device. */
  async issue(
    userId: string,
    device: DeviceInfo,
    providerRefreshToken?: string | null,
  ): Promise<IssuedSession> {
    const refreshToken = this.newRefreshToken();
    const familyId = crypto.randomUUID();
    const expiresAt = new Date(Date.now() + REFRESH_TOKEN_TTL_MS);
    const described = this.describe(device.userAgent, device.native);

    const session = await this.prisma.userSession.create({
      data: {
        userId,
        familyId,
        refreshHash: this.hashRefreshToken(refreshToken),
        deviceKey:
          verifyDeviceProof(device.proof, SIGN_IN_SUBJECT)?.publicKey ?? null,
        providerRefresh: providerRefreshToken
          ? sealSecret(providerRefreshToken)
          : null,
        expiresAt,
        ip: device.ip ?? null,
        userAgent: device.userAgent?.slice(0, 512) ?? null,
        ...described,
      },
      select: { id: true },
    });

    return { sessionId: session.id, familyId, refreshToken, expiresAt };
  }

  /**
   * Rotates a refresh token, or refuses and burns the family.
   *
   * Every refresh mints a new token and marks the old one as replaced. So a
   * token that arrives already carrying `replacedById` has been used twice, and
   * the server cannot tell which of the two holders is the legitimate one — the
   * thief may have refreshed first. Revoking the whole family is the only safe
   * answer: both parties are signed out, and the real user notices and signs in
   * again, which is the outcome we want over silently letting an attacker ride
   * along.
   *
   * With one exception, for a response that never arrived — see
   * `recoverLostRotation`.
   *
   * A session tied to a phone is judged on that first: without the phone's
   * signature the token changes nothing, so a stolen copy can neither renew
   * the session nor, by being replayed, sign its owner out.
   */
  async rotate(
    refreshToken: string,
    device: DeviceInfo,
  ): Promise<
    { ok: true; userId: string; session: RotatedSession } | RefusedRotation
  > {
    const hash = this.hashRefreshToken(refreshToken);
    const existing = await this.prisma.userSession.findUnique({
      where: { refreshHash: hash },
      select: {
        id: true,
        userId: true,
        familyId: true,
        expiresAt: true,
        revoked: true,
        revokedReason: true,
        replacedById: true,
        providerRefresh: true,
        deviceKey: true,
      },
    });

    if (!existing) return { ok: false, reason: 'unknown' };

    const proof = verifyDeviceProof(device.proof, refreshToken);
    if (existing.deviceKey && proof?.publicKey !== existing.deviceKey) {
      const reason = device.proof ? 'wrong-device' : 'proof-required';
      this.logger.warn(
        `session.device_refused ${JSON.stringify({
          userId: existing.userId,
          familyId: existing.familyId,
          reason,
        })}`,
      );
      return { ok: false, reason };
    }

    if (existing.replacedById) {
      return this.onReuse(existing, existing.replacedById, device, proof);
    }

    if (existing.revoked) {
      // Retired with neither a successor nor a reason: only a recovery does
      // that, when it replaces a token that seemed never to have arrived. It
      // did arrive, so two holders exist and one of them is not the owner.
      if (!existing.revokedReason) return this.burnFamily(existing);
      return { ok: false, reason: 'revoked' };
    }
    if (existing.expiresAt <= new Date())
      return { ok: false, reason: 'expired' };

    const nextToken = this.newRefreshToken();
    const expiresAt = new Date(Date.now() + REFRESH_TOKEN_TTL_MS);

    // The successor is created first so that, if anything fails between the two
    // writes, the worst outcome is an orphaned row rather than a session whose
    // predecessor is marked replaced with nothing to replace it.
    const nextId = await this.createSuccessor(existing, device, proof, {
      refreshToken: nextToken,
      expiresAt,
      // Carried forward as-is; the caller re-seals it if the provider issues
      // a new one, which Supabase does on every refresh.
      providerRefresh: existing.providerRefresh,
      deviceKey: existing.deviceKey,
    });
    if (!nextId) return { ok: false, reason: 'proof-required' };

    // Conditional, so two requests presenting the same token at once cannot
    // both succeed: the read above is not a lock, and without this the second
    // overwrote `replacedById` and left the first holding a successor the
    // family no longer pointed at.
    //
    // `revoked: false` too: a session signed out (or family-revoked) between
    // the read above and this write must not be resurrected into a rotation.
    // The `count !== 1` branch below already cleans up and answers 'revoked'.
    const claimed = await this.prisma.userSession.updateMany({
      where: { id: existing.id, replacedById: null, revoked: false },
      data: {
        replacedById: nextId,
        revoked: true,
        revokedAt: new Date(),
        lastActiveAt: new Date(),
      },
    });
    if (claimed.count !== 1) {
      // Somebody rotated it first. Ours was never handed out, so it goes, and
      // this presentation is judged like any other reuse.
      await this.prisma.userSession
        .deleteMany({ where: { id: nextId } })
        .catch(() => undefined);
      const winner = await this.prisma.userSession.findUnique({
        where: { id: existing.id },
        select: { replacedById: true },
      });
      if (!winner?.replacedById) return { ok: false, reason: 'revoked' };
      return this.onReuse(existing, winner.replacedById, device, proof);
    }

    return {
      ok: true,
      userId: existing.userId,
      session: {
        sessionId: nextId,
        familyId: existing.familyId,
        refreshToken: nextToken,
        expiresAt,
        providerRefreshToken: openSecret(existing.providerRefresh),
        previousSessionId: existing.id,
      },
    };
  }

  /**
   * Writes the next session of a login. Null when this signed request has
   * already created one: it is being replayed.
   */
  private async createSuccessor(
    existing: { userId: string; familyId: string },
    device: DeviceInfo,
    proof: DeviceProof | null,
    next: {
      refreshToken: string;
      expiresAt: Date;
      providerRefresh: string | null;
      deviceKey: string | null;
    },
  ): Promise<string | null> {
    try {
      const created = await this.prisma.userSession.create({
        data: {
          userId: existing.userId,
          familyId: existing.familyId,
          refreshHash: this.hashRefreshToken(next.refreshToken),
          providerRefresh: next.providerRefresh,
          // A login from before device keys is tied to its phone the first
          // time the app proves one, and never untied.
          deviceKey: next.deviceKey ?? proof?.publicKey ?? null,
          proofNonce: proof?.nonce ?? null,
          expiresAt: next.expiresAt,
          ip: device.ip ?? null,
          userAgent: device.userAgent?.slice(0, 512) ?? null,
          ...this.describe(device.userAgent, device.native),
        },
        select: { id: true },
      });
      return created.id;
    } catch (err) {
      if (proof && errorCode(err) === 'P2002') return null;
      throw err;
    }
  }

  /**
   * Puts a rotation back, for a refresh whose PROVIDER half failed transiently.
   *
   * `rotate` retires the presented token before Supabase is asked for a new
   * access token. If Supabase then times out or answers 5xx, the client holds a
   * refresh token the server has already marked replaced, so its retry would be
   * judged a replay and burn the whole family — a logout caused by nothing the
   * user did. Undoing the rotation lets the retry present the same token again.
   *
   * Every write is conditional, so this can only reverse exactly what this
   * request did and never resurrect anything someone else ended:
   *   - the successor must not have been revoked meanwhile (sign-out everywhere
   *     etc.), otherwise the user's intent wins and nothing is restored;
   *   - the predecessor is restored only while it still names our successor
   *     and carries no revocation reason (a family revocation sets one; a
   *     rotation never does).
   * The successor row was never handed to anyone, so it is simply deleted.
   *
   * Returns whether the rotation was reversed.
   */
  async undoRotation(
    previousSessionId: string,
    successorId: string,
  ): Promise<boolean> {
    const successor = await this.prisma.userSession.findUnique({
      where: { id: successorId },
      select: { revoked: true },
    });
    if (successor?.revoked) return false;

    const restored = await this.prisma.userSession.updateMany({
      where: {
        id: previousSessionId,
        replacedById: successorId,
        revokedReason: null,
      },
      data: { revoked: false, revokedAt: null, replacedById: null },
    });
    if (restored.count !== 1) return false;

    await this.prisma.userSession
      .deleteMany({ where: { id: successorId, revoked: false } })
      .catch(() => undefined);
    JwtGuard.forgetSession(previousSessionId);
    JwtGuard.forgetSession(successorId);
    return true;
  }

  /**
   * A token that has already been rotated, presented again.
   *
   * Normally theft, and answered by revoking the whole family. But one
   * innocent cause looks identical from here: the response carrying the
   * successor never reached the app — it was killed mid-request (swiped away,
   * or reclaimed by the OS; some phones pre-start and kill apps in the
   * background), or the connection dropped. Its next launch then presents the
   * only token it has, and strict detection signed the user out for it. That
   * was observed on a device.
   *
   * RFC 9700 asks for reuse detection, and the major providers temper it for
   * exactly this case: Supabase accepts the immediately previous token within
   * a reuse interval, Auth0 has a rotation overlap period. This follows them,
   * narrowly — `recoverLostRotation` lists the conditions.
   */
  private async onReuse(
    existing: {
      id: string;
      userId: string;
      familyId: string;
      expiresAt: Date;
    },
    successorId: string,
    device: DeviceInfo,
    proof: DeviceProof | null,
  ): Promise<
    { ok: true; userId: string; session: RotatedSession } | RefusedRotation
  > {
    // The same signed request again is a copy of it, not the phone asking:
    // refused, without letting whoever sent it end the session.
    if (
      proof &&
      (await this.prisma.userSession.findUnique({
        where: { proofNonce: proof.nonce },
        select: { id: true },
      }))
    ) {
      return { ok: false, reason: 'proof-required' };
    }

    const recovered = await this.recoverLostRotation(
      existing,
      successorId,
      device,
      proof,
    );
    return recovered ?? this.burnFamily(existing);
  }

  /** Two holders of one login: everyone is signed out. */
  private async burnFamily(existing: {
    userId: string;
    familyId: string;
  }): Promise<RefusedRotation> {
    await this.revokeFamily(
      existing.familyId,
      UserSessionRevokedReason.REFRESH_REPLAY,
    );
    this.logger.warn(
      `session.refresh_replay ${JSON.stringify({
        userId: existing.userId,
        familyId: existing.familyId,
      })}`,
    );
    return { ok: false, reason: 'replayed' };
  }

  /**
   * Re-issues from a token whose successor demonstrably never reached anyone.
   *
   * All of these must hold, or this returns null and the family is revoked:
   *   - the presented token is the IMMEDIATE parent of the live token — an
   *     older ancestor is always treated as theft;
   *   - that successor has not itself been rotated, revoked, or USED: its
   *     `lastActiveAt` is still its creation time, which JwtGuard advances on
   *     first use (`JwtGuard.markSessionUsed`). A legitimate app uses its new token straight away, so a
   *     successor that was handed to anyone and used is not a lost response;
   *   - the successor is at most REFRESH_REUSE_GRACE_MS old, unless the request
   *     is signed by the phone the successor belongs to;
   *   - a successor tied to a phone is recovered only by that phone;
   *   - the session itself has not expired.
   *
   * The unused successor is revoked and a new one minted from the presented
   * token, carrying the successor's provider token — the newest one; the
   * presented token's own copy has already been spent at the provider.
   * Claimed with a conditional update, so two presentations cannot both win.
   */
  private async recoverLostRotation(
    existing: {
      id: string;
      userId: string;
      familyId: string;
      expiresAt: Date;
    },
    successorId: string,
    device: DeviceInfo,
    proof: DeviceProof | null,
  ): Promise<
    | { ok: true; userId: string; session: RotatedSession }
    | RefusedRotation
    | null
  > {
    if (existing.expiresAt <= new Date()) return null;

    const successor = await this.prisma.userSession.findUnique({
      where: { id: successorId },
      select: {
        id: true,
        revoked: true,
        replacedById: true,
        createdAt: true,
        lastActiveAt: true,
        providerRefresh: true,
        deviceKey: true,
      },
    });
    if (!successor || successor.revoked || successor.replacedById) return null;
    if (!successor.createdAt || !successor.lastActiveAt) return null;
    if (successor.lastActiveAt.getTime() !== successor.createdAt.getTime())
      return null;
    if (successor.deviceKey) {
      if (proof?.publicKey !== successor.deviceKey) return null;
    } else if (
      Date.now() - successor.createdAt.getTime() >
      REFRESH_REUSE_GRACE_MS
    ) {
      return null;
    }

    // Created before the claim, so a refused or failed write leaves the login
    // exactly as it was.
    const nextToken = this.newRefreshToken();
    const expiresAt = new Date(Date.now() + REFRESH_TOKEN_TTL_MS);
    const nextId = await this.createSuccessor(existing, device, proof, {
      refreshToken: nextToken,
      expiresAt,
      providerRefresh: successor.providerRefresh,
      deviceKey: successor.deviceKey,
    });
    if (!nextId) return { ok: false, reason: 'proof-required' };

    const claimed = await this.prisma.userSession.updateMany({
      where: {
        id: successor.id,
        revoked: false,
        replacedById: null,
        lastActiveAt: successor.lastActiveAt,
      },
      data: { revoked: true, revokedAt: new Date() },
    });
    if (claimed.count !== 1) {
      await this.prisma.userSession
        .deleteMany({ where: { id: nextId } })
        .catch(() => undefined);
      return null;
    }
    JwtGuard.forgetSession(successor.id);

    await this.prisma.userSession.update({
      where: { id: existing.id },
      // The provider token too: if the provider then fails and this is undone
      // (`undoRotation`), the retry must not present the spent one.
      data: {
        replacedById: nextId,
        providerRefresh: successor.providerRefresh,
      },
    });

    this.logger.warn(
      `session.refresh_recovered ${JSON.stringify({
        userId: existing.userId,
        familyId: existing.familyId,
      })}`,
    );
    return {
      ok: true,
      userId: existing.userId,
      session: {
        sessionId: nextId,
        familyId: existing.familyId,
        refreshToken: nextToken,
        expiresAt,
        providerRefreshToken: openSecret(successor.providerRefresh),
        previousSessionId: existing.id,
      },
    };
  }

  /**
   * Replaces the stored provider token after the provider rotates it.
   *
   * Supabase issues a new refresh token on every refresh and retires the old
   * one, so the row has to be updated or the next rotation presents a token the
   * provider has already invalidated.
   */
  async storeProviderRefresh(
    sessionId: string,
    providerRefreshToken: string,
  ): Promise<void> {
    // The provider has ALREADY retired the old token, so this write is the only
    // copy of the new one. A swallowed failure left the row holding a dead
    // token and the next refresh signed the user out. Retried a few times with
    // a short backoff; a persistent failure is logged (id only — never the
    // token, and never the driver's message, which can echo the arguments) and
    // the refresh still succeeds, because the caller holds a valid access token.
    const sealed = sealSecret(providerRefreshToken);
    let lastError: unknown;
    for (
      let attempt = 0;
      attempt < PROVIDER_STORE_BACKOFF_MS.length;
      attempt++
    ) {
      try {
        await this.prisma.userSession.update({
          where: { id: sessionId },
          data: { providerRefresh: sealed },
        });
        return;
      } catch (err) {
        lastError = err;
        // The row is gone (signed out meanwhile): nothing to retry against.
        if (errorCode(err) === 'P2025') break;
        const wait = PROVIDER_STORE_BACKOFF_MS[attempt];
        if (wait > 0) await new Promise((resolve) => setTimeout(resolve, wait));
      }
    }
    this.logger.error(
      `session.provider_refresh_store_failed ${JSON.stringify({
        sessionId,
        reason: errorCode(lastError) ?? 'unknown',
      })}`,
    );
  }

  /** True when this session may still be used. */
  async isActive(sessionId: string): Promise<boolean> {
    const session = await this.prisma.userSession.findUnique({
      where: { id: sessionId },
      select: { revoked: true, expiresAt: true },
    });
    return Boolean(
      session && !session.revoked && session.expiresAt > new Date(),
    );
  }

  async touch(sessionId: string): Promise<void> {
    await this.prisma.userSession
      .update({
        where: { id: sessionId },
        data: { lastActiveAt: new Date() },
      })
      .catch(() => undefined);
  }

  async revoke(
    sessionId: string,
    reason: UserSessionRevokedReason,
  ): Promise<void> {
    await this.prisma.userSession
      .updateMany({
        where: { id: sessionId, revoked: false },
        data: { revoked: true, revokedAt: new Date(), revokedReason: reason },
      })
      .catch(() => undefined);
    JwtGuard.forgetSession(sessionId);
  }

  async revokeFamily(
    familyId: string,
    reason: UserSessionRevokedReason,
  ): Promise<void> {
    const affected = await this.prisma.userSession
      .findMany({ where: { familyId }, select: { id: true, userId: true } })
      .catch(() => [] as { id: string; userId: string }[]);

    await this.prisma.userSession
      .updateMany({
        where: { familyId, revoked: false },
        data: { revoked: true, revokedAt: new Date(), revokedReason: reason },
      })
      .catch(() => undefined);

    affected.forEach((s) => JwtGuard.forgetSession(s.id));
    await this.forgetPushDevices([familyId]);
    this.announceRevocation(affected[0]?.userId);
  }

  /**
   * Push registrations die with the login they were made under.
   *
   * A device is keyed to the family (see PushDevice in schema.prisma), so this
   * is what makes "sign out this device", "sign out everywhere", a password
   * change and replay detection also stop that device receiving the account's
   * notifications. Best effort: the sign-out has already happened, and the
   * dispatcher re-checks ownership at send time anyway.
   */
  private async forgetPushDevices(familyIds: string[]): Promise<void> {
    if (familyIds.length === 0) return;
    try {
      await this.prisma.pushDevice.deleteMany({
        where: { familyId: { in: familyIds } },
      });
    } catch {
      // Best effort; see above.
    }
  }

  /**
   * Signs out every device.
   *
   * `exceptSessionId` keeps the caller signed in, which is what the settings
   * screen wants: someone ending other sessions is not asking to be logged out
   * of the one they are looking at. Password changes pass nothing, because
   * there the point is that everything starts again.
   */
  async revokeAllForUser(
    userId: string,
    reason: UserSessionRevokedReason,
    exceptSessionId?: string,
  ): Promise<number> {
    const where = {
      userId,
      revoked: false,
      ...(exceptSessionId ? { id: { not: exceptSessionId } } : {}),
    };

    const affected = await this.prisma.userSession
      .findMany({ where, select: { id: true, familyId: true } })
      .catch(() => [] as { id: string; familyId: string }[]);

    const result = await this.prisma.userSession.updateMany({
      where,
      data: { revoked: true, revokedAt: new Date(), revokedReason: reason },
    });

    affected.forEach((s) => JwtGuard.forgetSession(s.id));
    await this.forgetPushDevices([...new Set(affected.map((s) => s.familyId))]);
    if (result.count > 0) this.announceRevocation(userId);
    return result.count;
  }

  /**
   * The device list.
   *
   * Only live sessions, and never the hash — a row here identifies a device to
   * its owner, and the credential behind it is not part of that.
   */
  async listForUser(userId: string, currentSessionId?: string) {
    const sessions = await this.prisma.userSession.findMany({
      where: { userId, revoked: false, expiresAt: { gt: new Date() } },
      orderBy: { lastActiveAt: 'desc' },
      // No `ip`, and no `createdAt`: the address is not something the device
      // list shows, and `createdAt` is the time of the latest token rotation,
      // not of the sign-in, so presenting it as one would be wrong.
      select: {
        id: true,
        deviceName: true,
        browser: true,
        os: true,
        lastActiveAt: true,
      },
    });

    return sessions.map((s) => ({
      ...s,
      client:
        s.browser === APP_CLIENT_LABEL ? ('app' as const) : ('web' as const),
      current: s.id === currentSessionId,
    }));
  }

  /** The live session id behind a refresh token, for "which device is this?". */
  async sessionIdForRefreshToken(token: string): Promise<string | null> {
    const session = await this.prisma.userSession.findUnique({
      where: { refreshHash: this.hashRefreshToken(token) },
      select: { id: true, revoked: true },
    });
    return session && !session.revoked ? session.id : null;
  }

  /**
   * Ends the whole login (family) a refresh token belongs to.
   *
   * The family rather than the single row: a refresh token is replaced on every
   * rotation, and a sign-out can present one that was rotated moments earlier
   * (the client renewed an expired access token just before calling this). The
   * row for that token is already revoked, so revoking only it would leave the
   * live successor — the one in the device list — signed in.
   */
  async revokeByRefreshHash(
    refreshHash: string,
    reason: UserSessionRevokedReason,
  ): Promise<void> {
    const existing = await this.prisma.userSession
      .findUnique({ where: { refreshHash }, select: { familyId: true } })
      .catch(() => null);
    if (!existing) return;
    await this.revokeFamily(existing.familyId, reason);
  }

  /**
   * Revokes one session, but only if it belongs to this user.
   *
   * The ownership predicate is in the `where`, not a check before it: a caller
   * naming somebody else's session id matches zero rows and is told the session
   * does not exist, which is also the honest answer from their point of view.
   */
  async revokeOwnedByUser(
    userId: string,
    sessionId: string,
    reason: UserSessionRevokedReason,
  ): Promise<boolean> {
    const result = await this.prisma.userSession.updateMany({
      where: { id: sessionId, userId, revoked: false },
      data: { revoked: true, revokedAt: new Date(), revokedReason: reason },
    });
    if (result.count > 0) {
      try {
        const family = await this.prisma.userSession.findFirst({
          where: { id: sessionId, userId },
          select: { familyId: true },
        });
        if (family) await this.forgetPushDevices([family.familyId]);
      } catch {
        // Best effort: the session itself is already revoked.
      }
    }
    // The guard caches liveness for a few seconds; dropping the entry makes the
    // revocation felt on the very next request rather than at the end of that
    // window. Correctness does not depend on it — the cache expires either way
    // — but "sign out" should not appear to do nothing for ten seconds.
    JwtGuard.forgetSession(sessionId);
    if (result.count > 0) this.announceRevocation(userId);
    return result.count > 0;
  }

  /** Drops rows that can no longer authorize anything. */
  async purgeExpired(olderThan = new Date()): Promise<number> {
    const result = await this.prisma.userSession.deleteMany({
      where: { expiresAt: { lt: olderThan } },
    });
    return result.count;
  }
}
