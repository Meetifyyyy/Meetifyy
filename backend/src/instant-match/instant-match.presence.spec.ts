import {
  ABANDON_SEARCH_AFTER_MS,
  InstantMatchService,
  setRealtimeGatewayRef,
} from './instant-match.service';
import {
  PrismaFake,
  blocksStubFor,
  createEmitterMock,
} from './testing/prisma-fake';
import { stub } from '../common/testing/stub';
import type { MessagesService } from '../messages/messages.service';
import type { PresenceService } from '../presence/presence.service';
import type { UserPresence } from '../presence/presence-store';
import type { InstantMatchAlertsService } from './alerts/instant-match-alerts.service';
import type { PushDispatcherService } from '../push/push-dispatcher.service';
import type { InstantMatchFoundPushJob } from '../push/push.types';
import { createVerificationAccessMock } from '../common/verification/testing/verification-access.mock';

/**
 * Reachability (who can be proposed), searches that live on in the
 * background and end with the app, the "match found" push, and the search
 * alert trigger.
 */
describe('Instant Match presence, background search and alerts', () => {
  let prisma: PrismaFake;
  let service: InstantMatchService;
  let emitter: ReturnType<typeof createEmitterMock>;
  /** Explicitly offline; everyone else reads online. */
  let offline: Set<string>;
  let statusListener:
    | ((userId: string, status: 'online' | 'offline', lastSeen: string) => void)
    | null;
  let alertsStarted: Array<[string, number]>;
  let foundPushes: InstantMatchFoundPushJob[];

  const presenceOf = (userId: string): UserPresence => ({
    status: offline.has(userId) ? 'offline' : 'online',
    lastSeen: '',
    socketIds: offline.has(userId) ? [] : ['s'],
  });

  const joinDto = (userId: string, activity = 'study') => ({
    userId,
    campus: 'campus-a',
    activity,
    timePreference: 'now',
    optionalDetail: null,
    area: null,
    gps: null,
  });

  beforeEach(() => {
    prisma = new PrismaFake();
    for (const id of ['alice', 'bob', 'carol'])
      prisma.seedUser(id, { interests: ['music'] });
    emitter = createEmitterMock();
    setRealtimeGatewayRef(emitter);
    offline = new Set();
    statusListener = null;
    alertsStarted = [];
    foundPushes = [];
    service = new InstantMatchService(
      prisma.asService(),
      stub<MessagesService>({ registerInstantMatchGuard: jest.fn() }),
      blocksStubFor(prisma),
      createVerificationAccessMock([]),
      undefined,
      stub<PresenceService>({
        getPresence: (userId: string) => Promise.resolve(presenceOf(userId)),
        getPresenceMany: (userIds: string[]) =>
          Promise.resolve(new Map(userIds.map((id) => [id, presenceOf(id)]))),
        onStatusChange: (
          listener: Parameters<PresenceService['onStatusChange']>[0],
        ) => {
          statusListener = listener;
        },
      }),
      undefined,
      stub<InstantMatchAlertsService>({
        searchStarted: (userId: string, at: number) => {
          alertsStarted.push([userId, at]);
        },
      }),
      stub<PushDispatcherService>({
        enqueueForInstantMatchFound: (job: InstantMatchFoundPushJob) => {
          foundPushes.push(job);
        },
      }),
    );
    service.rankingOptions = { deterministic: true };
    service.onModuleInit();
  });

  afterEach(() => {
    jest.useRealTimers();
    setRealtimeGatewayRef(null);
  });

  const queued = (userId: string) =>
    prisma.queue.find((e) => e.userId === userId);

  describe('only reachable people are proposed', () => {
    it('does not pair a joiner with someone whose app is gone', async () => {
      prisma.seedQueueEntry('bob', { joinedAt: new Date(Date.now() - 60_000) });
      offline.add('bob');

      await service.joinQueue(joinDto('alice'));

      expect(emitter.emitMatchFound).not.toHaveBeenCalled();
      // Bob keeps his place: he is matchable again the moment he is back.
      expect(queued('bob')).toBeDefined();
      expect(queued('alice')).toBeDefined();
    });

    it('pairs with the reachable candidate when another is away', async () => {
      prisma.seedQueueEntry('bob', { joinedAt: new Date(Date.now() - 90_000) });
      prisma.seedQueueEntry('carol', {
        joinedAt: new Date(Date.now() - 30_000),
      });
      offline.add('bob');

      await service.joinQueue(joinDto('alice'));

      const partners = emitter.emitMatchFound.mock.calls.map(([uid]) => uid);
      expect(partners.sort()).toEqual(['alice', 'carol']);
    });

    it('the sweep does not propose a waiter who has left', async () => {
      prisma.seedQueueEntry('alice', {
        joinedAt: new Date(Date.now() - 5 * 60_000),
      });
      prisma.seedQueueEntry('bob', {
        joinedAt: new Date(Date.now() - 4 * 60_000),
      });
      offline.add('alice');

      await expect(service.tryMatch('alice')).resolves.toBe(false);
      await expect(service.tryMatch('bob')).resolves.toBe(false);
      expect(emitter.emitMatchFound).not.toHaveBeenCalled();
    });

    it('the roster leaves out people who are away', async () => {
      prisma.seedQueueEntry('bob');
      prisma.seedQueueEntry('carol');
      offline.add('bob');

      const people = await service.getSearchingNow('alice');
      expect(people.map((p) => p.user.id)).toEqual(['carol']);
    });

    it('fails open when presence cannot be read', async () => {
      service = new InstantMatchService(
        prisma.asService(),
        stub<MessagesService>({ registerInstantMatchGuard: jest.fn() }),
        blocksStubFor(prisma),
        createVerificationAccessMock([]),
        undefined,
        stub<PresenceService>({
          getPresenceMany: () => Promise.reject(new Error('redis down')),
        }),
      );
      service.rankingOptions = { deterministic: true };
      prisma.seedQueueEntry('bob');

      await service.joinQueue(joinDto('alice'));
      expect(emitter.emitMatchFound).toHaveBeenCalledTimes(2);
    });
  });

  describe('a search lives in the background and ends with the app', () => {
    it('ends the search of someone still offline after the grace', async () => {
      jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick'] });
      prisma.seedQueueEntry('alice', {
        expiresAt: new Date(Date.now() + 30 * 60_000),
      });
      offline.add('alice');

      statusListener?.('alice', 'offline', '');
      await jest.advanceTimersByTimeAsync(ABANDON_SEARCH_AFTER_MS - 1);
      expect(queued('alice')).toBeDefined();

      await jest.advanceTimersByTimeAsync(2);
      // detach() runs the check on a later tick.
      await jest.advanceTimersByTimeAsync(0);
      expect(queued('alice')).toBeUndefined();
    });

    it('keeps the search when they come back inside the grace', async () => {
      jest.useFakeTimers({ doNotFake: ['setImmediate', 'nextTick'] });
      prisma.seedQueueEntry('alice', {
        expiresAt: new Date(Date.now() + 30 * 60_000),
      });

      offline.add('alice');
      statusListener?.('alice', 'offline', '');
      await jest.advanceTimersByTimeAsync(20_000);
      offline.delete('alice');
      statusListener?.('alice', 'online', '');
      await jest.advanceTimersByTimeAsync(ABANDON_SEARCH_AFTER_MS);

      expect(queued('alice')).toBeDefined();
    });

    it('never ends a search on unknown presence', async () => {
      prisma.seedQueueEntry('alice');
      service = new InstantMatchService(
        prisma.asService(),
        stub<MessagesService>({ registerInstantMatchGuard: jest.fn() }),
        blocksStubFor(prisma),
        createVerificationAccessMock([]),
        undefined,
        stub<PresenceService>({ getPresence: () => Promise.resolve(null) }),
      );
      await expect(service.abandonIfGone('alice')).resolves.toBe(false);
      expect(queued('alice')).toBeDefined();
    });

    it('tries to pair someone the moment they come back', async () => {
      prisma.seedQueueEntry('alice', {
        expiresAt: new Date(Date.now() + 30 * 60_000),
      });
      prisma.seedQueueEntry('bob', {
        expiresAt: new Date(Date.now() + 30 * 60_000),
      });
      statusListener?.('alice', 'online', '');
      await new Promise((r) => setImmediate(r));
      await new Promise((r) => setImmediate(r));

      expect(emitter.emitMatchFound).toHaveBeenCalledTimes(2);
    });
  });

  describe('match found push', () => {
    it('pushes both sides of a ranker pairing', async () => {
      prisma.seedQueueEntry('bob');
      await service.joinQueue(joinDto('alice'));

      const matchId = prisma.sessions[0].id;
      expect(foundPushes).toEqual([
        { recipientId: 'alice', matchId },
        { recipientId: 'bob', matchId },
      ]);
    });

    it('pushes only the person a direct request asks', async () => {
      prisma.seedQueueEntry('alice');
      prisma.seedQueueEntry('bob');
      await service.requestMatch('alice', 'bob');

      expect(foundPushes.map((p) => p.recipientId)).toEqual(['bob']);
    });
  });

  describe('search alerts are triggered by a new search only', () => {
    it('a first join schedules an alert; changing the criteria does not', async () => {
      await service.joinQueue(joinDto('alice'));
      const firstJoin = queued('alice')?.joinedAt.getTime();
      // A criteria change moves joinedAt on (it always has); the alert keeps
      // the first join's time, which the send-time check still accepts.
      await new Promise((r) => setTimeout(r, 5));
      await service.joinQueue(joinDto('alice', 'coffee'));

      expect(alertsStarted).toHaveLength(1);
      expect(alertsStarted[0][0]).toBe('alice');
      expect(alertsStarted[0][1]).toBe(firstJoin);
      expect(queued('alice')?.joinedAt.getTime()).toBeGreaterThan(
        firstJoin ?? Infinity,
      );
    });

    it('a join after the previous search expired is a new search', async () => {
      prisma.seedQueueEntry('alice', { expiresAt: new Date(Date.now() - 1) });
      await service.joinQueue(joinDto('alice'));
      expect(alertsStarted).toHaveLength(1);
    });
  });
});
