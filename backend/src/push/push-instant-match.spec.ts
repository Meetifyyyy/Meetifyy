import { stub } from '../common/testing/stub';
import type { PrismaService } from '../prisma/prisma.service';
import { PushAudienceService } from './push-audience.service';
import {
  buildInstantMatchAlertPush,
  buildInstantMatchFoundPush,
} from './push-payload';
import { CATEGORY_CHANNEL } from './push.types';

describe('Instant Match pushes', () => {
  describe('payloads', () => {
    it('names a followed searcher, never a college one', () => {
      const following = buildInstantMatchAlertPush({
        kind: 'following',
        searcherName: 'Aarav\u0000 Sharma',
      });
      expect(following.body).toBe(
        'Aarav Sharma is looking for an Instant Match!',
      );
      expect(following.category).toBe('instantMatchFollowing');
      expect(following.intent).toEqual({ v: '1', t: 'instantMatch' });
      expect(following.ttlSeconds).toBeLessThanOrEqual(300);

      const college = buildInstantMatchAlertPush({
        kind: 'college',
        searcherName: 'Aarav',
      });
      expect(college.body).toBe(
        'Someone from your college is looking for an Instant Match!',
      );
      expect(college.body).not.toContain('Aarav');
      // An existing channel: every shipped APK creates it.
      expect(CATEGORY_CHANNEL[college.category]).toBe('activity');
    });

    it('a match-found push lives only as long as the window', () => {
      const push = buildInstantMatchFoundPush({
        matchId: 'm1',
        requested: false,
        secondsLeft: 27,
      });
      expect(push.ttlSeconds).toBe(27);
      expect(push.body).toContain('27s');
      expect(push.urgency).toBe('high');
    });
  });

  describe('send-time checks', () => {
    const now = Date.now();
    const build = (o: {
      entry?: { joinedAt: Date; expiresAt: Date } | null;
      recipientQueued?: boolean;
      recipientBusy?: boolean;
      pushOn?: boolean;
      prefOn?: boolean;
      blocked?: boolean;
      session?: Record<string, unknown> | null;
    }) => {
      const entry =
        o.entry === undefined
          ? {
              joinedAt: new Date(now - 10_000),
              expiresAt: new Date(now + 60_000),
            }
          : o.entry;
      const prisma = stub<PrismaService>({
        matchQueueEntry: {
          findUnique: jest.fn(({ where }: { where: { userId: string } }) =>
            Promise.resolve(
              where.userId === 'searcher'
                ? entry
                : o.recipientQueued
                  ? { expiresAt: new Date(now + 60_000) }
                  : null,
            ),
          ),
        },
        matchSession: {
          findFirst: jest.fn(() =>
            Promise.resolve(o.recipientBusy ? { id: 's' } : null),
          ),
          findUnique: jest.fn(() => Promise.resolve(o.session ?? null)),
        },
        user: {
          findUnique: jest.fn(() =>
            Promise.resolve({
              username: 'aarav',
              displayName: 'Aarav',
              deletedAt: null,
              accountStatus: 'ACTIVE',
              settings: { pushNotifs: o.pushOn ?? true },
              notificationPrefs: {
                instantMatchFollowing: o.prefOn ?? true,
                instantMatchCollege: o.prefOn ?? true,
              },
            }),
          ),
        },
        block: {
          findFirst: jest.fn(() =>
            Promise.resolve(o.blocked ? { blockerId: 'x' } : null),
          ),
        },
      });
      return new PushAudienceService(prisma);
    };
    const alertJob = {
      recipientId: 'r',
      searcherId: 'searcher',
      kind: 'following' as const,
      searchStartedAt: now - 10_000,
    };

    it('sends while the search is on', async () => {
      await expect(build({}).forInstantMatchAlert(alertJob)).resolves.toEqual({
        kind: 'following',
        searcherName: 'Aarav',
      });
    });

    it.each([
      ['the search ended', { entry: null }],
      [
        'it is an earlier search',
        {
          entry: {
            joinedAt: new Date(now - 20_000),
            expiresAt: new Date(now + 60_000),
          },
        },
      ],
      ['the recipient is searching', { recipientQueued: true }],
      ['the recipient is in a match', { recipientBusy: true }],
      ['push is off', { pushOn: false }],
      ['the preference is off', { prefOn: false }],
      ['they are blocked', { blocked: true }],
    ])('drops the alert when %s', async (_why, o) => {
      await expect(build(o).forInstantMatchAlert(alertJob)).resolves.toBeNull();
    });

    const pending = {
      status: 'PENDING',
      expiresAt: new Date(now + 25_000),
      userAId: 'a',
      userBId: 'r',
      aAccepted: true,
      bAccepted: false,
      snapshotA: { requested: true },
    };

    it('asks the side that has not answered', async () => {
      const input = await build({ session: pending }).forInstantMatchFound({
        recipientId: 'r',
        matchId: 'm',
      });
      expect(input?.requested).toBe(true);
      expect(input?.secondsLeft).toBeGreaterThanOrEqual(24);
    });

    it.each([
      ['the match is over', { ...pending, status: 'EXPIRED' }],
      ['they already accepted', { ...pending, bAccepted: true }],
      [
        'the window is closing',
        { ...pending, expiresAt: new Date(now + 2_000) },
      ],
      ['they are not in it', { ...pending, userBId: 'other' }],
    ])('drops the match push when %s', async (_why, session) => {
      await expect(
        build({ session }).forInstantMatchFound({
          recipientId: 'r',
          matchId: 'm',
        }),
      ).resolves.toBeNull();
    });
  });
});
