import { UserSessionRevokedReason } from '@prisma/client';
import type { UserSession } from '@prisma/client';
import { stub } from '../../common/testing/stub';
import type { PrismaService } from '../../prisma/prisma.service';
import { SIGN_IN_SUBJECT } from './device-proof';
import { fakePhone } from './testing/phone';
import {
  REFRESH_REUSE_GRACE_MS,
  UserSessionService,
} from './user-session.service';

/**
 * Sessions exist so that a stolen credential can be taken away.
 *
 * Before this table, an access token was a pure bearer credential with nothing
 * behind it: a copy lifted off a device kept working and kept refreshing itself
 * until it expired, and signing out cleared only the browser it was performed
 * in. These tests pin the three properties that make revocation real —
 * rotation, replay detection, and ownership-scoped revocation — because each of
 * them is a security boundary rather than a behaviour.
 */
/**
 * A stored session as the fake keeps it: whatever the service wrote, plus the
 * columns the database would default.
 */
type SessionRow = Partial<UserSession> & { id: string };

/** The subset of `where` the service filters sessions by. */
type SessionWhere = {
  id?: string | { not?: string };
  userId?: string;
  familyId?: string;
  refreshHash?: string;
  revoked?: boolean;
  replacedById?: string | null;
  revokedReason?: null;
  lastActiveAt?: Date;
};

describe('UserSessionService', () => {
  let service: UserSessionService;

  const rows = new Map<string, SessionRow>();
  let nextRow = 0;

  beforeEach(() => {
    rows.clear();
    const prisma = stub<PrismaService>({
      userSession: {
        create: jest.fn(
          ({
            data,
            select,
          }: {
            data: Partial<UserSession>;
            select?: object;
          }) => {
            if (
              data.proofNonce &&
              [...rows.values()].some((r) => r.proofNonce === data.proofNonce)
            ) {
              return Promise.reject(
                Object.assign(new Error('unique'), { code: 'P2002' }),
              );
            }
            const id = `sess-${(nextRow += 1)}`;
            // Both columns default to the same insert-time timestamp in the
            // database, which is what "never used" is read from.
            const at = new Date();
            rows.set(id, {
              id,
              replacedById: null,
              revoked: false,
              createdAt: at,
              lastActiveAt: at,
              ...data,
            });
            return Promise.resolve(select ? { id } : rows.get(id));
          },
        ),
        findUnique: jest.fn(
          ({
            where,
            select,
          }: {
            where: { id?: string; refreshHash?: string; proofNonce?: string };
            select?: Partial<Record<keyof SessionRow, boolean>>;
          }) => {
            const found = [...rows.values()].find((r) =>
              where.id
                ? r.id === where.id
                : where.proofNonce
                  ? r.proofNonce === where.proofNonce
                  : r.refreshHash === where.refreshHash,
            );
            if (!found) return Promise.resolve(null);
            if (!select) return Promise.resolve(found);
            const out: Partial<SessionRow> = {};
            for (const k of Object.keys(select) as (keyof SessionRow)[])
              Object.assign(out, { [k]: found[k] });
            return Promise.resolve(out);
          },
        ),
        findMany: jest.fn(() => Promise.resolve([...rows.values()])),
        update: jest.fn(
          ({
            where,
            data,
          }: {
            where: { id: string };
            data: Partial<UserSession>;
          }) => {
            const row = rows.get(where.id);
            if (row) Object.assign(row, data);
            return Promise.resolve(row);
          },
        ),
        updateMany: jest.fn(
          ({
            where,
            data,
          }: {
            where: SessionWhere;
            data: Partial<UserSession>;
          }) => {
            let count = 0;
            for (const row of rows.values()) {
              if (
                typeof where.id === 'object' &&
                where.id.not &&
                row.id === where.id.not
              )
                continue;
              if (
                where.id &&
                typeof where.id === 'string' &&
                row.id !== where.id
              )
                continue;
              if (where.userId && row.userId !== where.userId) continue;
              if (where.familyId && row.familyId !== where.familyId) continue;
              if (where.refreshHash && row.refreshHash !== where.refreshHash)
                continue;
              if (where.revoked === false && row.revoked) continue;
              if (where.replacedById === null && row.replacedById) continue;
              if (
                typeof where.replacedById === 'string' &&
                row.replacedById !== where.replacedById
              )
                continue;
              if (where.revokedReason === null && row.revokedReason) continue;
              if (
                where.lastActiveAt &&
                row.lastActiveAt?.getTime() !== where.lastActiveAt.getTime()
              )
                continue;
              Object.assign(row, data);
              count++;
            }
            return Promise.resolve({ count });
          },
        ),
        deleteMany: jest.fn(
          ({ where }: { where: { id?: string; revoked?: boolean } }) => {
            let count = 0;
            for (const row of [...rows.values()]) {
              if (where.id && row.id !== where.id) continue;
              if (where.revoked === false && row.revoked) continue;
              rows.delete(row.id);
              count++;
            }
            return Promise.resolve({ count });
          },
        ),
      },
    });
    service = new UserSessionService(prisma);
  });

  /** What JwtGuard does on a session's first use. */
  const markUsed = (sessionId: string) => {
    const row = rows.get(sessionId)!;
    row.lastActiveAt = new Date(row.createdAt!.getTime() + 5_000);
  };

  const device = {
    ip: '1.2.3.4',
    userAgent: 'Mozilla/5.0 (Windows NT) Chrome/1',
  };

  it('stores a hash of the refresh token, never the token', async () => {
    const issued = await service.issue('u1', device);
    const stored = [...rows.values()][0];

    expect(stored.refreshHash).not.toContain(issued.refreshToken);
    expect(stored.refreshHash).toBe(
      service.hashRefreshToken(issued.refreshToken),
    );
  });

  it('labels the device from the user agent, coarsely', async () => {
    await service.issue('u1', device);
    expect([...rows.values()][0].deviceName).toBe('Chrome on Windows');
  });

  it('labels a session from the installed app as the app, not as Chrome', async () => {
    const androidWebView =
      'Mozilla/5.0 (Linux; Android 14; K) AppleWebKit/537.36 Chrome/126 Mobile Safari/537.36';
    await service.issue('u1', { userAgent: androidWebView, native: true });
    const row = [...rows.values()][0];
    expect(row.deviceName).toBe('Meetifyy app on Android');
    expect(row.browser).toBe('Meetifyy app');

    rows.clear();
    await service.issue('u1', { userAgent: androidWebView });
    expect([...rows.values()][0].deviceName).toBe('Chrome on Android');
  });

  it('keeps the app label across a refresh rotation', async () => {
    const ua =
      'Mozilla/5.0 (Linux; Android 14) Chrome/126 Mobile Safari/537.36';
    const issued = await service.issue('u1', { userAgent: ua, native: true });
    const rotated = await service.rotate(issued.refreshToken, {
      userAgent: ua,
      native: true,
    });
    expect(rotated.ok).toBe(true);
    const live = [...rows.values()].find((r) => !r.revoked);
    expect(live?.deviceName).toBe('Meetifyy app on Android');
  });

  it('never returns an IP address in the device list', async () => {
    await service.issue('u1', { ...device, native: false });
    const select: Record<string, boolean> = {};
    const listMany = (service as unknown as { prisma: PrismaService }).prisma
      .userSession.findMany as jest.Mock;
    listMany.mockImplementationOnce(
      (args: { select: Record<string, boolean> }) => {
        Object.assign(select, args.select);
        return Promise.resolve([...rows.values()]);
      },
    );
    await service.listForUser('u1');
    expect(select.ip).toBeUndefined();
    expect(select.userAgent).toBeUndefined();
    expect(select.refreshHash).toBeUndefined();
  });

  it('tells app sessions from website sessions in the list', async () => {
    await service.issue('u1', { ...device, native: true });
    await service.issue('u1', device);
    const list = await service.listForUser('u1');
    expect(list.map((l) => l.client).sort()).toEqual(['app', 'web']);
  });

  it('revokes the live successor when sign-out presents a rotated token', async () => {
    const issued = await service.issue('u1', device);
    const rotated = await service.rotate(issued.refreshToken, device);
    expect(rotated.ok).toBe(true);
    await service.revokeByRefreshHash(
      service.hashRefreshToken(issued.refreshToken),
      UserSessionRevokedReason.USER_LOGOUT,
    );
    expect([...rows.values()].every((r) => r.revoked)).toBe(true);
  });

  it('rotates: the old token stops working and a new one takes over', async () => {
    const first = await service.issue('u1', device);

    const rotated = await service.rotate(first.refreshToken, device);
    expect(rotated.ok).toBe(true);
    if (!rotated.ok) return;
    expect(rotated.session.refreshToken).not.toBe(first.refreshToken);

    // The presented token is now spent once its successor is in use. (While
    // the successor is unused it can still recover a lost response — see the
    // "never arrived" tests below.)
    markUsed(rotated.session.sessionId);
    const reuse = await service.rotate(first.refreshToken, device);
    expect(reuse.ok).toBe(false);
  });

  /**
   * The replay case. A token that arrives already rotated has been used twice
   * and the server cannot tell which holder is legitimate, so the entire family
   * goes — including the successor the attacker may be holding.
   */
  it('revokes the whole family when a rotated token is replayed', async () => {
    const first = await service.issue('u1', device);
    const second = await service.rotate(first.refreshToken, device);
    expect(second.ok).toBe(true);
    if (!second.ok) return;
    // The successor reached its holder and was used (JwtGuard stamps first
    // use). The old token coming back after that is not a lost response.
    markUsed(second.session.sessionId);

    const replay = await service.rotate(first.refreshToken, device);
    expect(replay.ok).toBe(false);
    if (replay.ok) return;
    expect(replay.reason).toBe('replayed');

    // The successor is dead too — that is the point.
    const successor = await service.rotate(second.session.refreshToken, device);
    expect(successor.ok).toBe(false);

    // Every row in the family is unusable. The predecessor carries no replay
    // reason because rotation had already revoked it — overwriting that would
    // erase the fact that it was retired normally, and it is equally dead
    // either way. The live token is the one the reason belongs on.
    expect([...rows.values()].every((r) => r.revoked)).toBe(true);
    expect(
      [...rows.values()].some(
        (r) => r.revokedReason === UserSessionRevokedReason.REFRESH_REPLAY,
      ),
    ).toBe(true);
  });

  describe('a rotation whose response never arrived', () => {
    it('re-issues when the successor was never used', async () => {
      const first = await service.issue('u1', device, 'provider-1');
      const lost = await service.rotate(first.refreshToken, device);
      expect(lost.ok).toBe(true);
      if (!lost.ok) return;
      // The provider token the server stored after the lost refresh.
      rows.get(lost.session.sessionId)!.providerRefresh = 'sealed-provider-2';

      // The app was killed before saving `lost`; it presents what it has.
      const again = await service.rotate(first.refreshToken, device);
      expect(again.ok).toBe(true);
      if (!again.ok) return;
      expect(again.session.sessionId).not.toBe(lost.session.sessionId);
      expect(rows.get(lost.session.sessionId)!.revoked).toBe(true);
      // Carries the newest provider token, not the spent one.
      expect(rows.get(again.session.sessionId)!.providerRefresh).toBe(
        'sealed-provider-2',
      );
      // Nothing else was touched: the family lives on.
      expect(rows.get(again.session.sessionId)!.revoked).toBe(false);

      // And the recovered token rotates normally.
      const next = await service.rotate(again.session.refreshToken, device);
      expect(next.ok).toBe(true);
    });

    it('treats it as theft once the successor has been used', async () => {
      const first = await service.issue('u1', device);
      const second = await service.rotate(first.refreshToken, device);
      if (!second.ok) throw new Error('rotation failed');
      markUsed(second.session.sessionId);

      const replay = await service.rotate(first.refreshToken, device);
      expect(replay).toEqual({ ok: false, reason: 'replayed' });
      expect([...rows.values()].every((r) => r.revoked)).toBe(true);
    });

    it('treats it as theft after the grace period', async () => {
      const first = await service.issue('u1', device);
      const second = await service.rotate(first.refreshToken, device);
      if (!second.ok) throw new Error('rotation failed');
      const old = new Date(Date.now() - REFRESH_REUSE_GRACE_MS - 1000);
      Object.assign(rows.get(second.session.sessionId)!, {
        createdAt: old,
        lastActiveAt: old,
      });

      const replay = await service.rotate(first.refreshToken, device);
      expect(replay).toEqual({ ok: false, reason: 'replayed' });
    });

    it('never recovers for an older ancestor', async () => {
      const first = await service.issue('u1', device);
      const second = await service.rotate(first.refreshToken, device);
      if (!second.ok) throw new Error('rotation failed');
      markUsed(second.session.sessionId);
      const third = await service.rotate(second.session.refreshToken, device);
      expect(third.ok).toBe(true);

      // `first` is two generations back: its successor was rotated already.
      const replay = await service.rotate(first.refreshToken, device);
      expect(replay).toEqual({ ok: false, reason: 'replayed' });
    });
  });

  /**
   * A copied token must be worthless on any other device. Every thief here
   * holds the owner's real refresh token.
   */
  describe('a session tied to a phone', () => {
    const phone = fakePhone();
    const thief = fakePhone();
    const signIn = () =>
      service.issue('u1', { ...device, proof: phone.prove(SIGN_IN_SUBJECT) });
    const renew = (token: string, by = phone) =>
      service.rotate(token, { ...device, proof: by.prove(token) });
    const ageBy = (sessionId: string, ms: number) => {
      const old = new Date(Date.now() - ms);
      Object.assign(rows.get(sessionId)!, {
        createdAt: old,
        lastActiveAt: old,
      });
    };
    const renewed = async (token: string, by = phone) => {
      const result = await renew(token, by);
      if (!result.ok) throw new Error(`refused: ${result.reason}`);
      return result.session;
    };

    it('renews for the phone that signed in, and stays tied to it', async () => {
      const first = await signIn();
      const second = await renewed(first.refreshToken);
      const third = await renewed(second.refreshToken);
      expect(rows.get(third.sessionId)!.deviceKey).toBe(phone.publicKey);
    });

    it('gives a thief nothing, and leaves the owner signed in', async () => {
      const first = await signIn();

      expect(await renew(first.refreshToken, thief)).toEqual({
        ok: false,
        reason: 'wrong-device',
      });
      expect(await service.rotate(first.refreshToken, device)).toEqual({
        ok: false,
        reason: 'proof-required',
      });

      await renewed(first.refreshToken);
    });

    it('does not let a thief sign the owner out by replaying an old token', async () => {
      const first = await signIn();
      const second = await renewed(first.refreshToken);
      markUsed(second.sessionId);

      expect((await renew(first.refreshToken, thief)).ok).toBe(false);
      expect((await service.rotate(first.refreshToken, device)).ok).toBe(false);

      await renewed(second.refreshToken);
    });

    it('lets the phone recover a lost renewal days later', async () => {
      const first = await signIn();
      const lost = await renewed(first.refreshToken);
      ageBy(lost.sessionId, 5 * 24 * 60 * 60 * 1000);

      expect((await renew(first.refreshToken, thief)).ok).toBe(false);
      const again = await renewed(first.refreshToken);
      await renewed(again.refreshToken);
    });

    it('refuses a captured request sent a second time, and harms nobody', async () => {
      const first = await signIn();
      const captured = { ...device, proof: phone.prove(first.refreshToken) };
      const second = await service.rotate(first.refreshToken, captured);
      if (!second.ok) throw new Error('rotation failed');

      // While the new token is unused, and after.
      const replayed = { ok: false, reason: 'proof-required' };
      expect(await service.rotate(first.refreshToken, captured)).toEqual(
        replayed,
      );
      markUsed(second.session.sessionId);
      expect(await service.rotate(first.refreshToken, captured)).toEqual(
        replayed,
      );

      await renewed(second.session.refreshToken);
    });

    it('ties an older login to its phone at the first signed renewal', async () => {
      const first = await service.issue('u1', device);
      const second = await renewed(first.refreshToken);
      expect((await renew(second.refreshToken, thief)).ok).toBe(false);
      await renewed(second.refreshToken);
    });

    it('signs everyone out when a thief ties an older login first', async () => {
      const first = await service.issue('u1', device);
      const stolen = await renewed(first.refreshToken, thief);

      expect(await renew(first.refreshToken)).toEqual({
        ok: false,
        reason: 'replayed',
      });
      expect((await renew(stolen.refreshToken, thief)).ok).toBe(false);
    });
  });

  it('ends the login when a token replaced by a recovery turns up', async () => {
    const first = await service.issue('u1', device);
    const real = await service.rotate(first.refreshToken, device);
    if (!real.ok) throw new Error('rotation failed');
    // A thief with the old token gets in before the owner uses the new one.
    const stolen = await service.rotate(first.refreshToken, device);
    if (!stolen.ok) throw new Error('recovery failed');

    expect(await service.rotate(real.session.refreshToken, device)).toEqual({
      ok: false,
      reason: 'replayed',
    });
    // The thief is out too.
    expect((await service.rotate(stolen.session.refreshToken, device)).ok).toBe(
      false,
    );
  });

  describe('rotation claim', () => {
    it('only claims a predecessor that is still un-revoked', async () => {
      const issued = await service.issue('u1', device);
      const updateMany = jest.spyOn(
        service['prisma'].userSession,
        'updateMany',
      );

      await service.rotate(issued.refreshToken, device);

      expect(updateMany).toHaveBeenCalledWith(
        expect.objectContaining({
          where: expect.objectContaining({
            replacedById: null,
            revoked: false,
          }) as unknown,
        }),
      );
    });

    it('does not resurrect a session revoked between the read and the claim', async () => {
      const issued = await service.issue('u1', device);
      const predecessor = [...rows.values()][0];
      // The read sees a live row; by the time the claim runs it was revoked.
      const realFind = service['prisma'].userSession.findUnique.bind(
        service['prisma'].userSession,
      );
      jest
        .spyOn(service['prisma'].userSession, 'findUnique')
        .mockImplementationOnce(((args: never) => {
          const snapshot = realFind(args);
          predecessor.revoked = true;
          return snapshot;
        }) as never);

      const result = await service.rotate(issued.refreshToken, device);

      expect(result).toEqual({ ok: false, reason: 'revoked' });
      expect(predecessor.replacedById).toBeNull();
      // The successor that was provisionally created is cleaned up.
      expect([...rows.values()].filter((r) => !r.revoked)).toHaveLength(0);
    });
  });

  describe('undoRotation', () => {
    it('restores the predecessor and drops the unused successor', async () => {
      const issued = await service.issue('u1', device);
      const rotated = await service.rotate(issued.refreshToken, device);
      if (!rotated.ok) throw new Error('rotation should succeed');

      const undone = await service.undoRotation(
        rotated.session.previousSessionId,
        rotated.session.sessionId,
      );

      expect(undone).toBe(true);
      const pred = rows.get(rotated.session.previousSessionId)!;
      expect(pred.revoked).toBe(false);
      expect(pred.replacedById).toBeNull();
      expect(rows.has(rotated.session.sessionId)).toBe(false);
      // The client's retry with the same token now rotates normally.
      const retry = await service.rotate(issued.refreshToken, device);
      expect(retry.ok).toBe(true);
    });

    it('does nothing when the successor was revoked meanwhile (user signed out)', async () => {
      const issued = await service.issue('u1', device);
      const rotated = await service.rotate(issued.refreshToken, device);
      if (!rotated.ok) throw new Error('rotation should succeed');
      rows.get(rotated.session.sessionId)!.revoked = true;

      const undone = await service.undoRotation(
        rotated.session.previousSessionId,
        rotated.session.sessionId,
      );

      expect(undone).toBe(false);
      expect(rows.get(rotated.session.previousSessionId)!.revoked).toBe(true);
    });

    it('does nothing when the family was revoked (the predecessor carries a reason)', async () => {
      const issued = await service.issue('u1', device);
      const rotated = await service.rotate(issued.refreshToken, device);
      if (!rotated.ok) throw new Error('rotation should succeed');
      rows.get(rotated.session.previousSessionId)!.revokedReason =
        UserSessionRevokedReason.REFRESH_REPLAY;

      const undone = await service.undoRotation(
        rotated.session.previousSessionId,
        rotated.session.sessionId,
      );

      expect(undone).toBe(false);
      expect(rows.get(rotated.session.previousSessionId)!.revoked).toBe(true);
    });

    it('does nothing when the predecessor no longer names this successor', async () => {
      const issued = await service.issue('u1', device);
      const rotated = await service.rotate(issued.refreshToken, device);
      if (!rotated.ok) throw new Error('rotation should succeed');

      const undone = await service.undoRotation(
        rotated.session.previousSessionId,
        'some-other-successor',
      );

      expect(undone).toBe(false);
      expect(rows.has(rotated.session.sessionId)).toBe(true);
    });
  });

  describe('storeProviderRefresh', () => {
    it('retries a transient write failure and then succeeds', async () => {
      const issued = await service.issue('u1', device);
      const id = [...rows.values()][0].id;
      const update = jest.spyOn(service['prisma'].userSession, 'update');
      const realImpl = update.getMockImplementation();
      update
        .mockRejectedValueOnce(new Error('connection reset'))
        .mockRejectedValueOnce(new Error('connection reset'))
        .mockImplementation(realImpl);

      await service.storeProviderRefresh(id, 'provider-token');

      expect(update).toHaveBeenCalledTimes(3);
      expect(rows.get(id)!.providerRefresh).toBeTruthy();
      expect(issued.sessionId).toBe(id);
    });

    it('logs the session id, never the token, after the retries are spent, and still resolves', async () => {
      await service.issue('u1', device);
      const id = [...rows.values()][0].id;
      const update = jest
        .spyOn(service['prisma'].userSession, 'update')
        .mockRejectedValue(new Error('db down'));
      const error = jest
        .spyOn(service['logger'], 'error')
        .mockImplementation(() => undefined);

      await expect(
        service.storeProviderRefresh(id, 'super-secret-provider-token'),
      ).resolves.toBeUndefined();

      expect(update).toHaveBeenCalledTimes(3);
      expect(error).toHaveBeenCalledTimes(1);
      const logged = String(error.mock.calls[0][0]);
      expect(logged).toContain(id);
      expect(logged).not.toContain('super-secret-provider-token');
    });

    it('does not retry when the session row no longer exists', async () => {
      await service.issue('u1', device);
      const update = jest
        .spyOn(service['prisma'].userSession, 'update')
        .mockRejectedValue(Object.assign(new Error('gone'), { code: 'P2025' }));
      jest
        .spyOn(service['logger'], 'error')
        .mockImplementation(() => undefined);

      await service.storeProviderRefresh('missing', 'tok');

      expect(update).toHaveBeenCalledTimes(1);
    });
  });

  it('refuses an expired session', async () => {
    const issued = await service.issue('u1', device);
    [...rows.values()][0].expiresAt = new Date(Date.now() - 1000);

    const result = await service.rotate(issued.refreshToken, device);
    expect(result.ok).toBe(false);
    if (result.ok) return;
    expect(result.reason).toBe('expired');
  });

  it('refuses an unknown token', async () => {
    const result = await service.rotate('not-a-real-token', device);
    expect(result.ok).toBe(false);
    if (result.ok) return;
    expect(result.reason).toBe('unknown');
  });

  /** The IDOR case: naming someone else's session id must revoke nothing. */
  it('will not revoke a session belonging to another user', async () => {
    await service.issue('victim', device);
    const victimSessionId = [...rows.values()][0].id;

    const revoked = await service.revokeOwnedByUser(
      'attacker',
      victimSessionId,
      UserSessionRevokedReason.USER_REVOKED_DEVICE,
    );

    expect(revoked).toBe(false);
    expect(rows.get(victimSessionId)!.revoked).toBe(false);
  });

  it('revokes a session the user does own', async () => {
    await service.issue('u1', device);
    const id = [...rows.values()][0].id;

    expect(
      await service.revokeOwnedByUser(
        'u1',
        id,
        UserSessionRevokedReason.USER_REVOKED_DEVICE,
      ),
    ).toBe(true);
    expect(rows.get(id)!.revoked).toBe(true);
  });

  it('signs out every device but the one asking', async () => {
    await service.issue('u1', device);
    await service.issue('u1', device);
    await service.issue('u1', device);
    const keep = [...rows.values()][0].id;

    const count = await service.revokeAllForUser(
      'u1',
      UserSessionRevokedReason.USER_LOGOUT_ALL,
      keep,
    );

    expect(count).toBe(2);
    expect(rows.get(keep)!.revoked).toBe(false);
  });

  it('signs out everything when no session is spared', async () => {
    await service.issue('u1', device);
    await service.issue('u1', device);

    const count = await service.revokeAllForUser(
      'u1',
      UserSessionRevokedReason.PASSWORD_CHANGED,
    );

    expect(count).toBe(2);
    expect([...rows.values()].every((r) => r.revoked)).toBe(true);
  });

  it('reports a revoked session as inactive', async () => {
    await service.issue('u1', device);
    const id = [...rows.values()][0].id;

    expect(await service.isActive(id)).toBe(true);
    await service.revoke(id, UserSessionRevokedReason.USER_LOGOUT);
    expect(await service.isActive(id)).toBe(false);
  });
});
