import { Test } from '@nestjs/testing';
import { getQueueToken } from '@nestjs/bullmq';
import { VerificationStatus } from '@prisma/client';
import { UsersService } from './users.service';
import { BlocksService } from './blocks.service';
import { PrismaService } from '../prisma/prisma.service';
import { NotificationsService } from '../notifications/notifications.service';
import { NotificationFactory } from '../notifications/notification.factory';
import { DomainEventService } from '../events/domain-event.service';
import { RedisService } from '../redis/redis.service';
import { PresenceService } from '../presence/presence.service';
import { AcademicsService } from '../academics/academics.service';
import { NOTIFICATIONS_QUEUE } from '../notifications/notifications.processor';
import { VerificationAccessService } from '../common/verification/verification-access.service';
import { config } from '../config';

/**
 * `/api/users/connections` is the recipient list behind every Invite selector
 * (Group Invite, Activity Invite). These tests pin that an unverified account
 * cannot come out of it, and that the reason it cannot is the QUERY.
 *
 * The distinction matters more than it looks. `take: limit` is applied by the
 * database, so a version that fetched fifty rows and filtered afterwards would
 * return short pages, and would eventually return an empty page while eligible
 * users still existed further down. It would also have written the unfiltered
 * rows into the Redis entry on the way past. Asserting on the `where` is what
 * distinguishes the two implementations; asserting on the returned array does
 * not.
 */
/** The connections query, as far as these assertions read it. */
type EligibilityWhere = {
  verificationStatus?: unknown;
  accountStatus?: unknown;
  id?: unknown;
  OR?: unknown;
};
type ConnectionsQuery = {
  take?: number;
  where: EligibilityWhere & { AND?: EligibilityWhere[] };
};

describe('UsersService — selector eligibility', () => {
  let service: UsersService;
  let findMany: jest.Mock<Promise<unknown[]>, [ConnectionsQuery]>;

  beforeEach(async () => {
    findMany = jest
      .fn<Promise<unknown[]>, [ConnectionsQuery]>()
      .mockResolvedValue([]);

    const moduleRef = await Test.createTestingModule({
      providers: [
        UsersService,
        {
          provide: PrismaService,
          useValue: {
            $queryRaw: jest.fn(() => Promise.resolve([])),
            user: { findMany, findUnique: jest.fn() },
            // The closeness signals the picker ranks by.
            // They follow one person, so the no-query list has a query to run.
            follow: {
              findMany: jest
                .fn()
                .mockResolvedValue([
                  { followingId: 'friend', followerId: 'friend' },
                ]),
            },
            userAffinity: { findMany: jest.fn().mockResolvedValue([]) },
            conversationParticipant: {
              findMany: jest.fn().mockResolvedValue([]),
            },
          },
        },
        {
          provide: BlocksService,
          // Passes the where through untouched, so what the assertions see is
          // exactly what getConnections built.
          useValue: {
            injectBlockFilter: jest.fn((_id, where) => Promise.resolve(where)),
            getExcludedUserIds: jest.fn().mockResolvedValue([]),
          },
        },
        { provide: NotificationsService, useValue: {} },
        { provide: NotificationFactory, useValue: {} },
        { provide: DomainEventService, useValue: { publish: jest.fn() } },
        // No Redis: a cache hit would short-circuit the query these tests are
        // about, and the caching behaviour is asserted separately below.
        { provide: RedisService, useValue: { getClient: () => null } },
        { provide: PresenceService, useValue: { getPresenceMany: jest.fn() } },
        AcademicsService,
        {
          provide: getQueueToken(NOTIFICATIONS_QUEUE),
          useValue: { add: jest.fn() },
        },
        VerificationAccessService,
      ],
    }).compile();

    service = moduleRef.get(UsersService);
    jest.replaceProperty(config.features, 'verificationEnforced', true);
  });

  afterEach(() => {
    jest.replaceProperty(config.features, 'verificationEnforced', true);
  });

  /**
   * The eligibility predicate of a candidate query. A picker query either IS
   * the predicate (the plain search pool) or narrows it as the first member
   * of an AND (starts-with pool, campus fill) — both keep it outside any OR,
   * which is the property that matters.
   */
  const eligibilityOf = (q: ConnectionsQuery): EligibilityWhere =>
    q.where.AND ? q.where.AND[0] : q.where;
  const whereOf = () => {
    // Every candidate query must carry the rule, not just the first.
    for (const [q] of findMany.mock.calls) {
      expect(eligibilityOf(q)).toEqual(
        eligibilityOf(findMany.mock.calls[0][0]),
      );
    }
    return eligibilityOf(findMany.mock.calls[0][0]);
  };

  it('restricts the default list to verified accounts', () => {
    return service.getConnections('me').then(() => {
      expect(whereOf().verificationStatus).toBe(VerificationStatus.VERIFIED);
    });
  });

  it('keeps the restriction when a search term is supplied', async () => {
    await service.getConnections('me', 'john');
    expect(whereOf().verificationStatus).toBe(VerificationStatus.VERIFIED);
  });

  it('keeps it for an exact username, which is the case most likely to leak', async () => {
    // Searching the precise handle of an unverified account must return
    // nothing, even to someone who follows them or has an existing chat.
    await service.getConnections('me', 'john123');
    const where = whereOf();
    expect(where.verificationStatus).toBe(VerificationStatus.VERIFIED);
    // The search terms are an OR, and the status must sit OUTSIDE it. Inside,
    // a name match alone would satisfy the clause.
    expect(where.OR).toBeDefined();
    expect(JSON.stringify(where.OR)).not.toContain('verificationStatus');
  });

  it('applies it alongside the existing constraints rather than replacing them', async () => {
    await service.getConnections('me');
    const where = whereOf();
    expect(where.accountStatus).toBe('ACTIVE');
    expect(where.id).toEqual({ not: 'me' });
    expect(where.verificationStatus).toBe(VerificationStatus.VERIFIED);
  });

  it('offers only people the viewer chats with or follows until they search', async () => {
    for (const audience of ['default', 'message'] as const) {
      findMany.mockClear();
      await service.getConnections('me', '', 50, audience);
      expect(findMany).toHaveBeenCalledTimes(1);
      expect(findMany.mock.calls[0][0].where.AND?.[1]).toEqual({
        id: { in: ['friend'] },
      });
    }
  });

  it('constrains the query rather than the result, so pages stay full', async () => {
    await service.getConnections('me', 'john', 50);
    const args = findMany.mock.calls[1][0];
    // take and the predicate are in the same call: the database applies the
    // limit to already-eligible rows.
    expect(args.take).toBe(100);
    expect(eligibilityOf(args).verificationStatus).toBe(
      VerificationStatus.VERIFIED,
    );
  });

  it('lets a New Message search reach unverified people, still blocked and active-only', async () => {
    findMany.mockResolvedValue([
      { id: 'u1', username: 'john', displayName: 'John' },
    ]);
    const rows = await service.getConnections('me', 'john', 50, 'message');
    // The first call is the search pool (later ones include the eligibility
    // lookup for the rows found).
    const where = eligibilityOf(findMany.mock.calls[0][0]);
    expect(where.verificationStatus).toBeUndefined();
    expect(where.accountStatus).toBe('ACTIVE');
    // Each row says whether it can be messaged, decided by the same rule the
    // send enforces (u1 resolves to no verified row here).
    expect(rows[0]).toMatchObject({ id: 'u1', contactable: false });
  });

  it('keeps the share and invite pickers verified-only', async () => {
    await service.getConnections('me', 'john', 50, 'default');
    expect(whereOf().verificationStatus).toBe(VerificationStatus.VERIFIED);
  });

  it('lifts the restriction when enforcement is disabled', async () => {
    jest.replaceProperty(config.features, 'verificationEnforced', false);
    await service.getConnections('me');
    expect(whereOf().verificationStatus).toBeUndefined();
  });
});

/**
 * The cache key had to change with the rule.
 *
 * Entries written by the previous build hold unverified users, and a 20s TTL
 * would have kept serving them across a deploy — a window in which the rule
 * simply did not apply, on the exact endpoint it was written for.
 */
describe('UsersService — connections cache', () => {
  const get = jest.fn<Promise<string | null>, [string]>();
  const setex = jest.fn<Promise<string>, [string, number, string]>();

  async function makeService(): Promise<UsersService> {
    get.mockReset().mockResolvedValue(null);
    setex.mockReset().mockResolvedValue('OK');

    const moduleRef = await Test.createTestingModule({
      providers: [
        UsersService,
        {
          provide: PrismaService,
          useValue: {
            $queryRaw: jest.fn(() => Promise.resolve([])),
            user: {
              findMany: jest.fn().mockResolvedValue([]),
              findUnique: jest.fn().mockResolvedValue(null),
            },
            follow: { findMany: jest.fn().mockResolvedValue([]) },
            userAffinity: { findMany: jest.fn().mockResolvedValue([]) },
            conversationParticipant: {
              findMany: jest.fn().mockResolvedValue([]),
            },
          },
        },
        {
          provide: BlocksService,
          useValue: {
            injectBlockFilter: jest.fn((_id, where) => Promise.resolve(where)),
            getExcludedUserIds: jest.fn().mockResolvedValue([]),
          },
        },
        { provide: NotificationsService, useValue: {} },
        { provide: NotificationFactory, useValue: {} },
        { provide: DomainEventService, useValue: { publish: jest.fn() } },
        {
          provide: RedisService,
          useValue: { getClient: () => ({ get, setex }) },
        },
        { provide: PresenceService, useValue: {} },
        AcademicsService,
        {
          provide: getQueueToken(NOTIFICATIONS_QUEUE),
          useValue: { add: jest.fn() },
        },
        VerificationAccessService,
      ],
    }).compile();

    return moduleRef.get(UsersService);
  }

  it('reads and writes a versioned key holding a digest, not the typed text', async () => {
    const service = await makeService();
    await service.getConnections('me', 'john', 50);

    // The prefix is bumped whenever the MEANING of a cached entry changes, so
    // entries written by the previous build are retired instantly rather than
    // being served for the rest of their TTL under a rule that no longer
    // applies. v2 was the verification filter; v3 was first-year isolation;
    // v4 is its removal.
    const expected = /^connections:v9:default:me:[0-9a-f]{16}:50$/;
    expect(get.mock.calls[0][0]).toMatch(expected);
    expect(setex.mock.calls[0][0]).toBe(get.mock.calls[0][0]);
  });

  it('gives "John " and "john" one entry, and a 10 kB term none', async () => {
    const service = await makeService();
    await service.getConnections('me', ' John ', 50);
    await service.getConnections('me', 'john', 50);
    expect(setex.mock.calls[0][0]).toBe(setex.mock.calls[1][0]);

    get.mockClear();
    setex.mockClear();
    await service.getConnections('me', 'x'.repeat(10 * 1024), 50);
    expect(get).not.toHaveBeenCalled();
    expect(setex).not.toHaveBeenCalled();
  });

  it('keeps the key length fixed whatever the term', async () => {
    const service = await makeService();
    await service.getConnections('me', 'a', 50);
    await service.getConnections('me', 'a'.repeat(100), 50);
    expect(setex.mock.calls[0][0]).toHaveLength(setex.mock.calls[1][0].length);
  });
});
