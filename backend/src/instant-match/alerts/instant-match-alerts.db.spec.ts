import { randomUUID } from 'crypto';
import { Queue, Worker } from 'bullmq';
import Redis from 'ioredis';
import { stub } from '../../common/testing/stub';
import { createVerificationAccessMock } from '../../common/verification/testing/verification-access.mock';
import { PrismaService } from '../../prisma/prisma.service';
import type { PushDispatcherService } from '../../push/push-dispatcher.service';
import type { InstantMatchAlertPushJob } from '../../push/push.types';
import type { RedisService } from '../../redis/redis.service';
import type { BlocksService } from '../../users/blocks.service';
import { JOB_SEARCH_ALERT } from '../instant-match.queue';
import { ALERTS } from './alerts.config';
import {
  InstantMatchAlertPayload,
  InstantMatchAlertsService,
  SearchAlertJob,
  setInstantMatchAlertEmitter,
} from './instant-match-alerts.service';

/**
 * The search alerts against a real Postgres, a real Redis and a real BullMQ
 * queue and worker: what the unit spec's fakes cannot vouch for. The delayed
 * job really runs about `ALERTS.delayMs` after the search starts, the follower
 * and college queries run as SQL, the slot script runs as Lua, and the alert
 * reaches the socket emitter and the push hand-off.
 *
 * Needs a disposable database with every migration applied, named in BOTH
 * `DATABASE_URL` and `INSTANT_MATCH_TEST_DATABASE_URL`, and a disposable
 * Redis in `INSTANT_MATCH_TEST_REDIS_URL`, both on localhost. Skipped
 * otherwise, so it can never run against a shared database or Redis.
 */
const DB_URL = process.env.INSTANT_MATCH_TEST_DATABASE_URL ?? '';
const REDIS_URL = process.env.INSTANT_MATCH_TEST_REDIS_URL ?? '';
const local = (url: string) => /@?(127\.0\.0\.1|localhost):\d+/.test(url);
const runnable =
  DB_URL !== '' &&
  process.env.DATABASE_URL === DB_URL &&
  local(DB_URL) &&
  REDIS_URL !== '' &&
  local(REDIS_URL);
const describeDb = runnable ? describe : describe.skip;

describeDb('Instant Match search alerts (database + Redis + BullMQ)', () => {
  const QUEUE = `im-alerts-test-${randomUUID().slice(0, 8)}`;
  let prisma: PrismaService;
  let redis: Redis;
  let queue: Queue;
  let worker: Worker;
  let alerts: InstantMatchAlertsService;
  const emitted: Array<{ to: string[]; payload: InstantMatchAlertPayload }> =
    [];
  const pushed: InstantMatchAlertPushJob[] = [];
  const ran: Array<{ following: number; college: number }> = [];

  let collegeId: string;

  const user = async (opts: { seenMinsAgo?: number } = {}) => {
    const id = randomUUID();
    await prisma.user.create({
      data: {
        id,
        username: `al_${id.slice(0, 8)}`,
        displayName: `Al ${id.slice(0, 4)}`,
        email: `${id}@example.test`,
        verificationStatus: 'VERIFIED',
        lastSeenAt: new Date(Date.now() - (opts.seenMinsAgo ?? 1) * 60_000),
      },
    });
    return id;
  };
  const affiliate = (userId: string) =>
    prisma.collegeAffiliation.create({
      data: {
        userId,
        collegeId,
        email: `${userId}@college.test`,
        emailNormalized: `${userId}@college.test`,
        method: 'CAMPUS_OTP',
      },
    });
  /** Starts a search the way joinQueue does: the row, then the schedule. */
  const search = async (userId: string) => {
    const joinedAt = new Date();
    await prisma.matchQueueEntry.upsert({
      where: { userId },
      create: {
        userId,
        campus: 'campus-a',
        activity: 'coffee',
        timePreference: 'now',
        joinedAt,
        expiresAt: new Date(joinedAt.getTime() + 5 * 60_000),
      },
      update: { joinedAt },
    });
    alerts.searchStarted(userId, joinedAt.getTime());
    return joinedAt.getTime();
  };
  /** Waits until the worker has run `n` alert jobs in total. */
  const jobsRun = async (n: number) => {
    const deadline = Date.now() + ALERTS.delayMs + 10_000;
    while (ran.length < n && Date.now() < deadline) {
      await new Promise((r) => setTimeout(r, 100));
    }
    expect(ran).toHaveLength(n);
  };

  beforeAll(async () => {
    prisma = new PrismaService();
    await prisma.$connect();
    redis = new Redis(REDIS_URL, { maxRetriesPerRequest: null });
    await redis.flushdb();
    const connection = { url: REDIS_URL };
    queue = new Queue(QUEUE, { connection });
    alerts = new InstantMatchAlertsService(
      prisma,
      stub<BlocksService>({ getExcludedUserIds: () => Promise.resolve([]) }),
      createVerificationAccessMock(),
      stub<RedisService>({ getClient: () => redis }),
      stub<PushDispatcherService>({
        enqueueForInstantMatchAlerts: jest.fn(
          (jobs: InstantMatchAlertPushJob[]) => {
            pushed.push(...jobs);
          },
        ),
      }),
      queue,
    );
    worker = new Worker(
      QUEUE,
      async (job) => {
        if (job.name !== JOB_SEARCH_ALERT) return;
        ran.push(await alerts.fanOut(job.data as SearchAlertJob));
      },
      { connection },
    );
    setInstantMatchAlertEmitter({
      emitInstantMatchAlert: (to, payload) => emitted.push({ to, payload }),
    });
    collegeId = (
      await prisma.college.create({
        data: { name: 'Alert Test College', isActive: true },
      })
    ).id;
  }, 30_000);

  afterAll(async () => {
    setInstantMatchAlertEmitter(null);
    await worker?.close();
    await queue?.obliterate({ force: true });
    await queue?.close();
    await redis?.quit();
    await prisma?.$disconnect();
  });

  it('a search alerts its followers by name and its college anonymously, after the delay, once', async () => {
    const searcher = await user();
    const follower = await user();
    const mate = await user({ seenMinsAgo: 5 });
    const dormantMate = await user({ seenMinsAgo: 60 * 24 * 30 });
    const followerAndMate = await user();
    await Promise.all([
      affiliate(searcher),
      affiliate(mate),
      affiliate(dormantMate),
      affiliate(followerAndMate),
    ]);
    await prisma.follow.createMany({
      data: [
        { followerId: follower, followingId: searcher },
        { followerId: followerAndMate, followingId: searcher },
      ],
    });

    const started = Date.now();
    const startedAt = await search(searcher);
    await jobsRun(1);
    const waited = Date.now() - started;

    // Not before the delay: a search matched straight away tells nobody.
    expect(waited).toBeGreaterThanOrEqual(ALERTS.delayMs - 200);
    expect(ran[0]).toEqual({ following: 2, college: 1 });

    const byKind = (kind: string) =>
      emitted.find((e) => e.payload.kind === kind);
    const following = byKind('following')!;
    expect(new Set(following.to)).toEqual(new Set([follower, followerAndMate]));
    expect(following.payload.text).toBe(
      `${following.payload.searcher?.displayName} is looking for an Instant Match!`,
    );
    expect(following.payload.searchStartedAt).toBe(startedAt);
    // A follower is told by name only: never the college alert as well.
    const college = byKind('college')!;
    expect(college.to).toEqual([mate]);
    expect(college.payload.searcher).toBeNull();
    expect(college.payload.text).toBe(
      'Someone from your college is looking for an Instant Match!',
    );
    // Background delivery: one push job per person told.
    expect(pushed.map((p) => [p.recipientId, p.kind]).sort()).toEqual(
      [
        [follower, 'following'],
        [followerAndMate, 'following'],
        [mate, 'college'],
      ].sort(),
    );

    // The real Lua took every slot with the configured lifetimes.
    const ttl = (key: string) => redis.ttl(key);
    expect(await ttl(`im:alert:searcher:${searcher}`)).toBeGreaterThan(
      ALERTS.searcherCooldownSecs - 30,
    );
    expect(await ttl(`im:alert:pair:${follower}:${searcher}`)).toBeGreaterThan(
      ALERTS.pairCooldownSecs - 30,
    );
    expect(await ttl(`im:alert:college:${mate}`)).toBeGreaterThan(
      ALERTS.collegeCooldownSecs - 30,
    );
    expect(await ttl(`im:alert:any:${mate}`)).toBeGreaterThan(
      ALERTS.anyCooldownSecs - 30,
    );

    // Cancel and search again: within the searcher limit, nobody hears twice.
    await prisma.matchQueueEntry.delete({ where: { userId: searcher } });
    emitted.length = 0;
    await search(searcher);
    await jobsRun(2);
    expect(ran[1]).toEqual({ following: 0, college: 0 });
    expect(emitted).toHaveLength(0);
  }, 40_000);

  it('a search that ended before its alert ran tells nobody and keeps its next alert', async () => {
    const searcher = await user();
    const follower = await user();
    await prisma.follow.create({
      data: { followerId: follower, followingId: searcher },
    });
    const before = ran.length;
    emitted.length = 0;
    await search(searcher);
    await prisma.matchQueueEntry.delete({ where: { userId: searcher } });
    await jobsRun(before + 1);
    expect(ran[before]).toEqual({ following: 0, college: 0 });
    expect(emitted).toHaveLength(0);
    expect(await redis.exists(`im:alert:searcher:${searcher}`)).toBe(0);
  }, 40_000);

  it('a follower who turned the alert off is not told; the rest still are', async () => {
    const searcher = await user();
    const keen = await user();
    const optedOut = await user();
    await prisma.follow.createMany({
      data: [
        { followerId: keen, followingId: searcher },
        { followerId: optedOut, followingId: searcher },
      ],
    });
    await prisma.notificationPreferences.create({
      data: { userId: optedOut, instantMatchFollowing: false },
    });
    const before = ran.length;
    emitted.length = 0;
    await search(searcher);
    await jobsRun(before + 1);
    expect(ran[before]).toEqual({ following: 1, college: 0 });
    expect(emitted.flatMap((e) => e.to)).toEqual([keen]);
  }, 40_000);
});
