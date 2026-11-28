import type { Queue } from 'bullmq';
import { stub } from '../../common/testing/stub';
import type { PrismaService } from '../../prisma/prisma.service';
import type { RedisService } from '../../redis/redis.service';
import type { BlocksService } from '../../users/blocks.service';
import type { VerificationAccessService } from '../../common/verification/verification-access.service';
import type { PushDispatcherService } from '../../push/push-dispatcher.service';
import type { InstantMatchAlertPushJob } from '../../push/push.types';
import {
  InstantMatchAlertPayload,
  InstantMatchAlertsService,
  setInstantMatchAlertEmitter,
} from './instant-match-alerts.service';
import { ALERTS } from './alerts.config';

/**
 * The slice of ioredis the alerts touch: SET NX EX, and a pipeline of the
 * slot script. The script's rule is re-stated here (either key held → 0,
 * nothing written; else both written → 1); the Lua itself runs against the
 * dev Redis in the end-to-end check.
 */
function fakeRedis() {
  const keys = new Map<string, number>();
  const set = jest.fn(
    (key: string, _v: string, _ex: string, _ttl: number, nx?: string) => {
      if (nx === 'NX' && keys.has(key)) return Promise.resolve(null);
      keys.set(key, Number(_ttl));
      return Promise.resolve('OK');
    },
  );
  const pipeline = () => {
    const ops: Array<() => [null, number]> = [];
    const p = {
      eval: (
        _script: string,
        _n: number,
        k1: string,
        k2: string,
        t1: string,
        t2: string,
      ) => {
        ops.push(() => {
          if (keys.has(k1) || keys.has(k2)) return [null, 0];
          keys.set(k1, Number(t1));
          keys.set(k2, Number(t2));
          return [null, 1];
        });
        return p;
      },
      exec: () => Promise.resolve(ops.map((op) => op())),
    };
    return p;
  };
  return { keys, client: { set, pipeline } };
}

const SEARCHER = 'searcher';
const COLLEGE = 'college-1';
const START = Date.UTC(2026, 10, 28, 12, 0, 0);

interface World {
  entry: { joinedAt: Date; expiresAt: Date; activity: string } | null;
  followers: string[];
  collegeMembers: string[];
  blocked: string[];
  ineligible: string[];
  queued: string[];
  inMatch: string[];
  searcherInMatch: boolean;
  prefs: Array<{
    userId: string;
    instantMatchFollowing: boolean;
    instantMatchCollege: boolean;
  }>;
  affiliationCollege: string | null;
}

function world(overrides: Partial<World> = {}): World {
  return {
    entry: {
      joinedAt: new Date(START),
      expiresAt: new Date(START + 30 * 60_000),
      activity: 'coffee',
    },
    followers: [],
    collegeMembers: [],
    blocked: [],
    ineligible: [],
    queued: [],
    inMatch: [],
    searcherInMatch: false,
    prefs: [],
    affiliationCollege: COLLEGE,
    ...overrides,
  };
}

function build(w: World, opts: { redis?: boolean } = {}) {
  const redis = fakeRedis();
  const sessionFindFirst = jest.fn(() =>
    Promise.resolve(w.searcherInMatch ? { id: 's1' } : null),
  );
  const prisma = stub<PrismaService>({
    matchQueueEntry: {
      findUnique: jest.fn(() => Promise.resolve(w.entry)),
      findMany: jest.fn(() =>
        Promise.resolve(w.queued.map((userId) => ({ userId }))),
      ),
    },
    matchSession: {
      findFirst: sessionFindFirst,
      findMany: jest.fn(() =>
        Promise.resolve(
          w.inMatch.map((id) => ({ userAId: id, userBId: 'someone-else' })),
        ),
      ),
    },
    user: {
      findUnique: jest.fn(() =>
        Promise.resolve({
          username: 'aarav',
          displayName: 'Aarav',
          avatar: null,
          deletedAt: null,
          accountStatus: 'ACTIVE',
          collegeAffiliation: w.affiliationCollege
            ? {
                collegeId: w.affiliationCollege,
                revokedAt: null,
                college: {
                  isActive: true,
                  status: 'APPROVED',
                  deletedAt: null,
                },
              }
            : null,
        }),
      ),
    },
    follow: {
      findMany: jest.fn(() =>
        Promise.resolve(w.followers.map((followerId) => ({ followerId }))),
      ),
    },
    collegeAffiliation: {
      findMany: jest.fn(() =>
        Promise.resolve(w.collegeMembers.map((userId) => ({ userId }))),
      ),
    },
    notificationPreferences: {
      findMany: jest.fn(() => Promise.resolve(w.prefs)),
    },
  });
  const blocks = stub<BlocksService>({
    getExcludedUserIds: jest.fn(() => Promise.resolve(w.blocked)),
  });
  const verification = stub<VerificationAccessService>({
    getEligibilityMap: jest.fn((ids: string[]) =>
      Promise.resolve(
        new Map(ids.map((id) => [id, !w.ineligible.includes(id)])),
      ),
    ),
  });
  const pushJobs: InstantMatchAlertPushJob[] = [];
  const push = stub<PushDispatcherService>({
    enqueueForInstantMatchAlerts: jest.fn(
      (jobs: InstantMatchAlertPushJob[]) => {
        pushJobs.push(...jobs);
      },
    ),
  });
  const emitted: Array<{
    userIds: string[];
    payload: InstantMatchAlertPayload;
  }> = [];
  setInstantMatchAlertEmitter({
    emitInstantMatchAlert: (userIds, payload) =>
      emitted.push({ userIds, payload }),
  });
  const redisService = stub<RedisService>({
    getClient: () =>
      opts.redis === false
        ? null
        : (redis.client as unknown as ReturnType<RedisService['getClient']>),
  });
  const add = jest.fn(() => Promise.resolve(undefined));
  const queue = stub<Queue>({ add });
  const service = new InstantMatchAlertsService(
    prisma,
    blocks,
    verification,
    redisService,
    push,
    queue,
  );
  return { service, emitted, pushJobs, redis, add };
}

const job = { searcherId: SEARCHER, searchStartedAt: START };

beforeEach(() => {
  jest.useFakeTimers({ now: START + ALERTS.delayMs });
});
afterEach(() => {
  jest.useRealTimers();
  setInstantMatchAlertEmitter(null);
});

describe('InstantMatchAlertsService.fanOut', () => {
  it('names the searcher to followers and tells college members anonymously', async () => {
    const t = build(
      world({ followers: ['f1', 'f2'], collegeMembers: ['c1', 'f1'] }),
    );
    await expect(t.service.fanOut(job)).resolves.toEqual({
      following: 2,
      college: 1,
    });

    const following = t.emitted.find((e) => e.payload.kind === 'following');
    const college = t.emitted.find((e) => e.payload.kind === 'college');
    expect(following?.userIds.sort()).toEqual(['f1', 'f2']);
    expect(following?.payload.text).toBe(
      'Aarav is looking for an Instant Match!',
    );
    expect(following?.payload.searcher?.username).toBe('aarav');
    // A follower in the same college is told once, by name.
    expect(college?.userIds).toEqual(['c1']);
    expect(college?.payload.text).toBe(
      'Someone from your college is looking for an Instant Match!',
    );
    expect(college?.payload.searcher).toBeNull();

    expect(t.pushJobs.map((j) => `${j.kind}:${j.recipientId}`).sort()).toEqual([
      'college:c1',
      'following:f1',
      'following:f2',
    ]);
    expect(t.pushJobs.every((j) => j.searchStartedAt === START)).toBe(true);
  });

  it('skips blocked, ineligible, busy and opted-out people', async () => {
    const t = build(
      world({
        followers: [
          'blocked',
          'unverified',
          'searching',
          'matched',
          'off',
          'ok',
        ],
        collegeMembers: ['collegeOff', 'collegeOk'],
        blocked: ['blocked'],
        ineligible: ['unverified'],
        queued: ['searching'],
        inMatch: ['matched'],
        prefs: [
          {
            userId: 'off',
            instantMatchFollowing: false,
            instantMatchCollege: true,
          },
          {
            userId: 'collegeOff',
            instantMatchFollowing: true,
            instantMatchCollege: false,
          },
        ],
      }),
    );
    await t.service.fanOut(job);
    expect(t.pushJobs.map((j) => j.recipientId).sort()).toEqual([
      'collegeOk',
      'ok',
    ]);
  });

  it('sends nothing for a search that is over or already matched', async () => {
    const cancelled = build(world({ entry: null, followers: ['f1'] }));
    await expect(cancelled.service.fanOut(job)).resolves.toEqual({
      following: 0,
      college: 0,
    });
    // The searcher's cooldown is not used up by a search that ended.
    expect(cancelled.redis.keys.size).toBe(0);

    const matched = build(world({ searcherInMatch: true, followers: ['f1'] }));
    await matched.service.fanOut(job);
    expect(matched.emitted).toEqual([]);

    const older = build(
      world({
        followers: ['f1'],
        entry: {
          joinedAt: new Date(START - 1),
          expiresAt: new Date(START + 60_000),
          activity: 'coffee',
        },
      }),
    );
    await older.service.fanOut(job);
    expect(older.emitted).toEqual([]);
  });

  it('alerts once per searcher cooldown, however often they search again', async () => {
    const t = build(world({ followers: ['f1'] }));
    await t.service.fanOut(job);
    await expect(
      t.service.fanOut({ searcherId: SEARCHER, searchStartedAt: START }),
    ).resolves.toEqual({ following: 0, college: 0 });
    expect(t.pushJobs).toHaveLength(1);
  });

  it('holds each recipient to one alert per window, across searchers', async () => {
    const t = build(world({ followers: ['f1'], collegeMembers: ['c1'] }));
    await t.service.fanOut(job);
    // A second person searching: f1 and c1 have just been told.
    await t.service.fanOut({ searcherId: 'other', searchStartedAt: START });
    expect(t.pushJobs).toHaveLength(2);
    expect(t.redis.keys.get('im:alert:any:f1')).toBe(ALERTS.anyCooldownSecs);
    expect(t.redis.keys.get(`im:alert:pair:f1:${SEARCHER}`)).toBe(
      ALERTS.pairCooldownSecs,
    );
    expect(t.redis.keys.get('im:alert:college:c1')).toBe(
      ALERTS.collegeCooldownSecs,
    );
  });

  it('fails closed without Redis', async () => {
    const t = build(world({ followers: ['f1'] }), { redis: false });
    await t.service.fanOut(job);
    expect(t.emitted).toEqual([]);
    expect(t.pushJobs).toEqual([]);
  });

  it('only reaches the college when the searcher has a verified college', async () => {
    const t = build(
      world({
        affiliationCollege: null,
        collegeMembers: ['c1'],
        followers: [],
      }),
    );
    await expect(t.service.fanOut(job)).resolves.toEqual({
      following: 0,
      college: 0,
    });
  });
});

describe('InstantMatchAlertsService.searchStarted', () => {
  it('schedules one delayed job per search', () => {
    const t = build(world());
    t.service.searchStarted(SEARCHER, START);
    expect(t.add).toHaveBeenCalledWith(
      'search-alert',
      { searcherId: SEARCHER, searchStartedAt: START },
      expect.objectContaining({
        delay: ALERTS.delayMs,
        jobId: `search-alert-${SEARCHER}-${START}`,
      }),
    );
  });
});
