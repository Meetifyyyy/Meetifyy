import { detach } from '../common/utils/detach.util';
import { normalizeMultilineText } from '../common/utils/multiline-text.util';
import {
  Injectable,
  NotFoundException,
  ForbiddenException,
  BadRequestException,
  Logger,
  OnModuleInit,
  Optional,
} from '@nestjs/common';
import { activeAffiliationCollegeIdSql } from '../common/campus/campus-affiliation.sql';
import { CampusAccessService } from '../common/campus/campus-access.service';
import type { CampusCommunityExit } from '../common/campus/campus-community-exit';
import { PrismaService } from '../prisma/prisma.service';
import { ModerationTargetType, Prisma, type Community } from '@prisma/client';
import { DomainEventService } from '../events/domain-event.service';
import { RedisService } from '../redis/redis.service';
import { PresenceService } from '../presence/presence.service';
import type { UserPresence } from '../presence/presence.service';
import { BlocksService } from '../users/blocks.service';
import { maskPresenceForViewer, showsOnline } from '../users/privacy.helper';
import { DefaultAssetsService } from '../uploads/default-assets.service';
import { weightedSample } from '../common/utils/weighted-sample.util';
import { pickCommunityReason } from './community-recommendation.scoring';
import { errorMessage } from '../common/utils/error.util';
import { stringField } from '../common/utils/type-guards.util';
import type {
  CreateCommunityDto,
  UpdateCommunityDto,
} from './dto/community.dto';
import Redis from 'ioredis';
import {
  COMMUNITY_CAPABILITIES,
  roleCan,
  moderatorPermissions,
} from './moderator-permissions';
import { NotificationsService } from '../notifications/notifications.service';
import { NotificationFactory } from '../notifications/notification.factory';
import { MediaCleanupService } from '../uploads/media-cleanup.service';
import {
  changedFields,
  ContentModerationService,
  joinFields,
} from '../content-moderation/content-moderation.service';
import { assertMediaRefsOwnedBy } from '../uploads/media-ownership.util';
import { LruCache } from '../common/utils/lru-cache.util';
import {
  allCommunitiesCacheKey,
  allCommunitiesCacheKeys,
  campusCommunitiesCacheKey,
  campusCommunitiesCacheKeys,
} from './communities-list-cache';

/**
 * How many members the community detail loads for the member strip.
 *
 * One constant for the query's `take` and for the "is this strip a complete
 * membership or a window onto a larger one?" test in getCommunityById — if
 * those two ever disagreed, a member just past the boundary would silently be
 * reported as a non-member.
 */
const MEMBER_STRIP_LIMIT = 50;

/** Columns of the browse list and "your communities" (see getAllCommunities). */
const LIST_SELECT = {
  id: true,
  name: true,
  slug: true,
  description: true,
  avatarKey: true,
  coverKey: true,
  color: true,
  memberCount: true,
  ownerId: true,
  isPrivate: true,
  isCampusCommunity: true,
  createdAt: true,
} satisfies Prisma.CommunitySelect;
type CommunityListRow = Prisma.CommunityGetPayload<{
  select: typeof LIST_SELECT;
}>;

/** Filters accepted by the public list (see getAllCommunities). */
export interface CommunityListFilters {
  search?: string;
  visibility?: 'public' | 'private';
}

/** Upper bound on "your communities"; far above any real account. */
const MY_COMMUNITIES_LIMIT = 200;

/** Columns of the campus list (see getCampusCommunities). */
const CAMPUS_LIST_SELECT = {
  id: true,
  name: true,
  description: true,
  avatarKey: true,
  color: true,
  memberCount: true,
  ownerId: true,
} satisfies Prisma.CommunitySelect;
type CampusCommunityRow = Prisma.CommunityGetPayload<{
  select: typeof CAMPUS_LIST_SELECT;
}>;

/** The shared, viewer-independent community body (cached for 60 s). */
const COMMUNITY_DETAIL_INCLUDE = {
  owner: {
    select: {
      id: true,
      username: true,
      displayName: true,
      avatar: true,
    },
  },
  college: {
    select: { id: true, name: true, shortName: true },
  },
  members: {
    // Deleted and suspended accounts are not shown as members.
    where: { user: { deletedAt: null, accountStatus: 'ACTIVE' } },
    take: MEMBER_STRIP_LIMIT,
    orderBy: [{ role: 'asc' }, { joinedAt: 'asc' }],
    include: {
      user: {
        select: {
          id: true,
          username: true,
          displayName: true,
          avatar: true,
        },
      },
    },
  },
  _count: {
    select: {
      members: {
        where: { user: { deletedAt: null, accountStatus: 'ACTIVE' } },
      },
      posts: { where: { deletedAt: null } },
    },
  },
} satisfies Prisma.CommunityInclude;
type CommunityDetailRow = Prisma.CommunityGetPayload<{
  include: typeof COMMUNITY_DETAIL_INCLUDE;
}>;

/**
 * A member-strip row. The owner is shown even without a CommunityMember row,
 * as a synthesised entry that has no moderator timestamps.
 */
type StripMember = Omit<
  CommunityDetailRow['members'][number],
  'moderatorPromotedAt' | 'moderatorNoticeAckedAt'
> &
  Partial<
    Pick<
      CommunityDetailRow['members'][number],
      'moderatorPromotedAt' | 'moderatorNoticeAckedAt'
    >
  >;

/**
 * The relation write that links a community image to its Media row: an
 * uploaded reference connects to it, an external URL connects or creates one.
 * Anything else (a bare key) links nothing and leaves the relation alone, as
 * it always has.
 */
function communityMediaLink(ref: string, ownerId: string) {
  if (ref.startsWith('/api/media/')) {
    return { connect: { objectKey: ref.replace('/api/media/', '') } };
  }
  if (ref.startsWith('http')) {
    return {
      connectOrCreate: {
        where: { objectKey: ref },
        create: {
          provider: 'external',
          bucket: 'external',
          objectKey: ref,
          mimeType: 'image/jpeg',
          fileSize: 0,
          ownerId,
        },
      },
    };
  }
  return undefined;
}

/** One scored candidate out of getCommunityRecommendations' ranking query. */
interface CommunityScoreRow {
  id: string;
  friendCount: number;
  friendSampleName: string | null;
  campusMemberCount: number;
  interestMatch: boolean;
  recentPosts: number;
  score: number;
}

/**
 * The most reviewers (owner + moderators) one join or join request notifies.
 * A backstop against a pathological moderator team, not a product limit: no
 * real community is near it, and exceeding it is logged rather than silent.
 * The owner is always included on top of it.
 */
export const JOIN_NOTIFY_REVIEWER_CEILING = 200;

/** Pages the in-process fallback holds at once; a handful of keys are cacheable, so this is generous. */
const LOCAL_FALLBACK_MAX_ENTRIES = 500;
const LOCAL_FALLBACK_TTL_MS = 60_000;

@Injectable()
export class CommunitiesService implements OnModuleInit {
  private readonly logger = new Logger('CommunitiesService');
  private redis: Redis | null = null;
  // In-process fallback used only when Redis is unavailable. Bounded: it used
  // to be a Map pruned only when the same key was read again, so during a Redis
  // outage every distinct page a client asked for stayed in memory.
  private readonly localFallback = new LruCache<string, unknown[]>(
    LOCAL_FALLBACK_MAX_ENTRIES,
    LOCAL_FALLBACK_TTL_MS,
  );

  constructor(
    private readonly prisma: PrismaService,
    private readonly domainEventService: DomainEventService,
    private readonly redisService: RedisService,
    private readonly presenceService: PresenceService,
    private readonly defaultAssets: DefaultAssetsService,
    private readonly blocksService: BlocksService,
    private readonly notificationsService: NotificationsService,
    private readonly notificationFactory: NotificationFactory,
    private readonly campusAccess: CampusAccessService,
    @Optional() private readonly mediaCleanupService?: MediaCleanupService,
    // Global module; optional so specs can build the service without it.
    @Optional() private readonly contentModeration?: ContentModerationService,
  ) {
    this.redis = this.redisService.getClient();
  }

  /**
   * Screens a community's name and description before they are written.
   * May refuse them (enforce mode only). Null when there is nothing to check.
   */
  private screenCommunityText(
    fields: { name?: string | null; description?: string | null },
    authorId: string,
  ) {
    const joined = joinFields(fields);
    if (!this.contentModeration || !joined) return Promise.resolve(null);
    return this.contentModeration.screen(
      {
        targetType: ModerationTargetType.COMMUNITY,
        field: joined.field,
        authorId,
      },
      joined.text,
    );
  }

  /** Records the text check and queues the changed images. Never throws. */
  private async settleCommunityScreening(
    communityId: string,
    authorId: string,
    screening: Awaited<ReturnType<CommunitiesService['screenCommunityText']>>,
    images: { avatar?: string | null; cover?: string | null },
  ): Promise<void> {
    if (!this.contentModeration) return;
    if (screening) await this.contentModeration.settle(screening, communityId);
    for (const field of ['avatar', 'cover'] as const) {
      const objectKey = images[field];
      if (!objectKey) continue;
      await this.contentModeration.screenImage(
        {
          targetType: ModerationTargetType.COMMUNITY,
          targetId: communityId,
          field,
          authorId,
        },
        { objectKey },
      );
    }
  }

  async onModuleInit() {
    try {
      // The CommunityRole values (OWNER, MODERATOR, MEMBER) are created by the
      // init migration. This used to run `ALTER TYPE ... ADD VALUE` here on
      // every boot; schema changes belong to `prisma migrate deploy` only.
      // One set-based statement, where this used to read every community into
      // the process and issue one `upsert` per row, sequentially, on every
      // boot. That is O(communities) round trips before the instance is
      // ready — the repair is idempotent and almost always a no-op, so the
      // cost was paid in full on each deploy for nothing.
      //
      // The `WHERE` on the conflict branch matters as much as the batching:
      // without it Postgres rewrites every owner row on every boot, producing
      // a dead tuple per community per restart for rows that already said
      // OWNER. Now only genuinely wrong rows are touched, so a healthy
      // database does zero writes here.
      const repaired = await this.prisma.$executeRawUnsafe(`
        INSERT INTO "CommunityMember" ("userId", "communityId", "role", "joinedAt")
        SELECT c."ownerId", c.id, 'OWNER'::"CommunityRole", NOW()
          FROM "Community" c
         WHERE c."ownerId" IS NOT NULL
           AND c."deletedAt" IS NULL
        ON CONFLICT ("userId", "communityId") DO UPDATE
           SET "role" = 'OWNER'::"CommunityRole"
         WHERE "CommunityMember"."role" <> 'OWNER'::"CommunityRole"
      `);
      this.logger.log(`Repaired owner roles for ${repaired} communities.`);
      // Only worth dropping the caches if something actually changed. A clean
      // boot no longer starts every instance with a cold community cache.
      if (repaired > 0) await this.invalidateCommunityCache();
    } catch (e: unknown) {
      if (
        stringField(e, 'message')?.includes(
          'Cannot use a pool after calling end',
        )
      )
        return;
      this.logger.error('Failed to auto-repair community owner roles', e);
    }
  }

  // ── Cache helpers ──────────────────────────────────────────────────────────

  /** Tag-Set name that tracks all live community list cache keys in Redis. */
  private static readonly LIST_TAG = 'communities:tag:lists';

  /** Register a key into the tag-Set so invalidation can find it without SCAN. */
  private registerListCacheKey(redisKey: string): void {
    if (!this.redis) return;
    this.redis.sadd(CommunitiesService.LIST_TAG, redisKey).catch(() => {});
    this.redis.expire(CommunitiesService.LIST_TAG, 300).catch(() => {}); // 5-min safety TTL
  }

  /** A cached list, as the caller stored it under this key. */
  private async getCachedList<T>(key: string): Promise<T[] | null> {
    if (this.redis) {
      try {
        const raw = await this.redis.get(`communities:${key}`);
        if (raw) return JSON.parse(raw) as T[];
      } catch {
        /* fallthrough to local */
      }
    }
    const local = this.localFallback.get(key);
    return local ? (local as T[]) : null;
  }

  private async setCachedList(
    key: string,
    data: unknown[],
    ttlSeconds = 60,
  ): Promise<void> {
    const redisKey = `communities:${key}`;
    if (this.redis) {
      try {
        await this.redis.set(redisKey, JSON.stringify(data), 'EX', ttlSeconds);
        this.registerListCacheKey(redisKey);
        return;
      } catch {
        /* fallthrough to local */
      }
    }
    // Dead entries go first, so the size cap evicts live ones only when it must.
    this.localFallback.pruneExpired();
    this.localFallback.set(key, data);
  }

  /** Cache a single community detail object. */
  /** A cached community body, as the caller stored it. */
  private async getCachedCommunity<T>(id: string): Promise<T | null> {
    if (!this.redis) return null;
    try {
      const raw = await this.redis.get(`community:${id}`);
      return raw ? (JSON.parse(raw) as T) : null;
    } catch {
      return null;
    }
  }

  private async setCachedCommunity(
    id: string,
    data: unknown,
    ttlSeconds = 60,
  ): Promise<void> {
    if (!this.redis) return;
    try {
      const redisKey = `community:${id}`;
      await this.redis.set(redisKey, JSON.stringify(data), 'EX', ttlSeconds);
      // Deliberately NOT registered in the list tag-Set. A detail key is
      // addressable by its own id, so the writes that change one community can
      // delete exactly that key. Registering it here put every community's
      // detail entry into the set that invalidation empties wholesale, so one
      // person joining one community evicted the cached page of every other
      // community on the platform — on a busy instance the detail cache could
      // never survive long enough to serve a second reader.
    } catch {
      /* ignore */
    }
  }

  /**
   * The college a user is a campus member of: their ACTIVE affiliation
   * (CampusAccessService), never the `User.collegeId` mirror.
   *
   * Deliberately uncached. This used to read the mirror through a 10-minute
   * in-process cache, so a removed or revoked college email kept granting
   * campus-community access until the entry expired on every replica. The
   * affiliation lookup is one unique-index read, and an uncached answer needs
   * no cross-instance invalidation to get wrong.
   */
  private resolveCollegeId(userId: string): Promise<string | null> {
    return this.campusAccess.getActiveCollegeId(userId);
  }

  /**
   * Whether a membership row has an unacknowledged moderator welcome notice,
   * and the notice itself.
   *
   * One definition, used by both the dedicated endpoint and the copy carried
   * on the community payload, so the two can never disagree about whether a
   * notice is still pending.
   */
  private pendingModeratorNotice(
    member: {
      role: string;
      moderatorPromotedAt: Date | null;
      moderatorNoticeAckedAt: Date | null;
    } | null,
  ) {
    if (!member || member.role !== 'MODERATOR' || !member.moderatorPromotedAt) {
      return null;
    }
    const acked = member.moderatorNoticeAckedAt;
    if (acked && acked >= member.moderatorPromotedAt) return null;
    return {
      promotedAt: member.moderatorPromotedAt,
      permissions: moderatorPermissions(),
    };
  }

  /**
   * Targeted cache invalidation using tag-Set pattern.
   * Previously used hardcoded page-size keys which missed non-standard limit/offset values.
   * Now: fetches only the keys that were actually written via setCachedList/setCachedCommunity
   * and deletes them atomically. No SCAN of the entire keyspace.
   *
   * @param communityId  Specific community detail key to invalidate.
   * @param collegeId    Unused — campus list keys are all registered in the tag-Set.
   */
  private async invalidateCommunityCache(
    communityId?: string,
    collegeId?: string,
  ): Promise<void> {
    if (this.redis) {
      try {
        // The list keys, which every write can invalidate: member counts drive
        // the ordering of every list, so a join anywhere reorders all of them.
        const toDelete = await this.redis.smembers(CommunitiesService.LIST_TAG);

        // The detail key for the one community that actually changed. Other
        // communities' cached detail bodies are left alone — nothing in this
        // write can have altered them.
        if (communityId) toDelete.push(`community:${communityId}`);

        // The tag-Set itself goes in the same DEL so it is re-seeded cleanly:
        // one round trip instead of two, with the same keys removed.
        toDelete.push(CommunitiesService.LIST_TAG);
        await this.redis.del(...toDelete);
      } catch {
        /* ignore */
      }
    }
    // The fallback only ever holds the cacheable pages (see
    // communities-list-cache.ts), so they can be dropped by name.
    for (const key of allCommunitiesCacheKeys()) {
      this.localFallback.delete(key);
    }
    if (collegeId) {
      for (const key of campusCommunitiesCacheKeys(collegeId)) {
        this.localFallback.delete(key);
      }
    }
  }

  async getAllCommunities(
    userId?: string,
    limit = 30,
    offset = 0,
    filters: CommunityListFilters = {},
  ) {
    const searchTerm = (filters.search || '').trim();
    const visibility = filters.visibility;
    const searchWhere = searchTerm
      ? {
          OR: [
            { name: { contains: searchTerm, mode: 'insensitive' as const } },
            {
              description: {
                contains: searchTerm,
                mode: 'insensitive' as const,
              },
            },
          ],
        }
      : {};
    const visibilityWhere =
      visibility === 'public'
        ? { isPrivate: false }
        : visibility === 'private'
          ? { isPrivate: true }
          : {};

    // Only unsearched first pages are cached: a search term, a deep offset and
    // an unusual page size are client-chosen, and caching each would let any
    // client fill Redis with single-use keys.
    const cacheKey = searchTerm
      ? null
      : allCommunitiesCacheKey(visibility, limit, offset);
    let communities = cacheKey
      ? await this.getCachedList<CommunityListRow>(cacheKey)
      : null;
    if (!communities) {
      communities = await this.prisma.community.findMany({
        where: {
          deletedAt: null,
          isCampusCommunity: false,
          ...visibilityWhere,
          ...searchWhere,
        },
        // Projected to what the browse grid, the sidebar's joined list and the
        // post/comment community tags actually read. The unprojected findMany
        // this replaces also returned `deletedAt` (null for every row it can
        // return, by construction), `collegeId`, `updatedAt` and the two media
        // foreign keys — none of which any consumer reads, on a payload that
        // is cached, mirrored into IndexedDB on the client, and fetched on
        // every app boot.
        select: LIST_SELECT,
        orderBy: { memberCount: 'desc' },
        take: limit,
        skip: offset,
      });
      if (cacheKey) await this.setCachedList(cacheKey, communities, 60);
    }

    if (!userId || communities.length === 0) {
      return communities.map((c) => ({
        ...c,
        isJoined: false,
        userRole: null,
        hasPendingRequest: false,
      }));
    }

    const ids = communities.map((c) => c.id);
    const privateIds = communities.filter((c) => c.isPrivate).map((c) => c.id);
    const [userMemberships, pendingRequests] = await Promise.all([
      this.prisma.communityMember.findMany({
        where: { userId, communityId: { in: ids } },
        select: { communityId: true, role: true },
      }),
      // A private community answers a join with a request, not a membership,
      // so without this the list cannot tell "Request to join" from
      // "Requested" and a card would offer to send the same request again.
      privateIds.length > 0
        ? this.prisma.communityJoinRequest.findMany({
            where: {
              userId,
              status: 'PENDING',
              communityId: { in: privateIds },
            },
            select: { communityId: true },
          })
        : Promise.resolve([] as { communityId: string }[]),
    ]);

    const membershipMap = new Map(
      userMemberships.map((m) => [m.communityId, m.role]),
    );
    const pendingSet = new Set(pendingRequests.map((r) => r.communityId));

    return communities.map((c) => {
      const isOwner = Boolean(c.ownerId && c.ownerId === userId);
      const isMember = membershipMap.has(c.id);
      return {
        ...c,
        isJoined: isMember || isOwner,
        userRole: isOwner ? 'OWNER' : membershipMap.get(c.id) || null,
        hasPendingRequest: !isMember && !isOwner && pendingSet.has(c.id),
      };
    });
  }

  /**
   * Every community the viewer belongs to — public, private and campus — with
   * the time of its most recent post.
   *
   * "Your communities" used to be derived on the client by filtering the first
   * page of `GET /communities` (the thirty largest public communities) for
   * membership, so a member of a small community, a private one or a campus
   * one outside that page never saw it listed. Membership is the query here,
   * not a filter applied afterwards.
   *
   * Not cached: it is per-viewer and changes on every join or leave, and it is
   * two indexed queries.
   */
  async getMyCommunities(userId: string) {
    if (!userId) return [];

    const memberships = await this.prisma.communityMember.findMany({
      where: { userId, community: { deletedAt: null } },
      select: {
        role: true,
        joinedAt: true,
        community: { select: LIST_SELECT },
      },
      orderBy: { joinedAt: 'desc' },
      take: MY_COMMUNITIES_LIMIT,
    });
    if (memberships.length === 0) return [];

    // Newest live post per community. One index probe per community
    // (Post_communityId_deletedAt_createdAt_idx, newest first) rather than the
    // GROUP BY ... MAX this replaces, which read every post of every community
    // the viewer is in on each Home load and each sidebar open: cost grew with
    // the posts in the viewer's communities, not with how many they joined.
    const communityIds = memberships.map((m) => m.community.id);
    const lastPosts = await this.prisma.$queryRaw<
      { communityId: string; lastPostAt: Date | null }[]
    >`
      SELECT c."id" AS "communityId",
        (
          SELECT p."createdAt" FROM "Post" p
          WHERE p."communityId" = c."id" AND p."deletedAt" IS NULL
          ORDER BY p."createdAt" DESC
          LIMIT 1
        ) AS "lastPostAt"
      FROM unnest(${communityIds}::text[]) AS c("id")
    `;
    const lastPostAt = new Map(
      lastPosts.map((p) => [p.communityId, p.lastPostAt]),
    );

    return memberships.map((m) => {
      const isOwner = m.community.ownerId === userId;
      return {
        ...m.community,
        isJoined: true,
        userRole: isOwner ? 'OWNER' : m.role,
        hasPendingRequest: false,
        joinedAt: m.joinedAt,
        lastPostAt: lastPostAt.get(m.community.id) ?? null,
      };
    });
  }

  /**
   * "Discover Communities" — the profile sidebar's suggestion panel.
   *
   * It used to slice the top three of `GET /communities` by member count on
   * the client, which meant every viewer saw the same three biggest
   * communities forever, joined ones included until the list happened to
   * refetch. Two problems in one: no variety, and the panel could be entirely
   * made of communities the viewer was already in.
   *
   * Both are fixed the same way "Who to follow" was. Communities the viewer
   * has already joined are excluded in SQL, the most popular of the rest form
   * a pool, and `limit` are drawn at random from it — so a reload produces a
   * different valid selection without ever suggesting somewhere they already
   * are.
   *
   * Membership is tested through `members: { none: … }` alone. That covers
   * ownership too: creating a community writes the creator a `CommunityMember`
   * row with role OWNER, so an owner is always a member. (Verified against the
   * database: no non-deleted community has an owner without a member row.)
   * Testing `ownerId` as well would need care rather than being free — Prisma
   * compiles a negated equality on a nullable column to `NOT (ownerId = ?)`,
   * which is NULL for an ownerless community and would silently drop those
   * rows from discovery entirely.
   *
   * Deliberately NOT cached in Redis like the list endpoints above: the result
   * is per-viewer AND per-request by construction, so a shared cache entry
   * could only ever serve someone else's selection.
   */
  async getCommunityRecommendations(userId: string, limit = 10) {
    if (!userId) return [];

    const sampleFrom = Math.min(Math.max(limit * 8, 24), 60);

    // Scored in one query over a bounded pool, then the full rows are loaded
    // by id so the payload keeps exactly the shape it always had.
    //
    // The pool is four arms, each answering a different "worth joining?":
    // where the viewer's friends are, what matches their interests, what is
    // alive right now, and what is big. Popularity alone (the old ORDER BY
    // memberCount) showed every viewer the same large, often dormant groups.
    //
    // Excluded in `eligible`: deleted, campus-only (a separate gated surface),
    // already joined, and anything the viewer has a pending join request for
    // — suggesting it again would only offer a button that does nothing.
    //
    // Private communities stay recommendable, but nothing derived from who is
    // in them is used or returned for those rows: their roster is hidden from
    // non-members, so "a person you follow is in it" would reveal exactly the
    // membership the community's own page withholds.
    const POOL = 120;
    const ACTIVE_DAYS = 14;
    const since = new Date(Date.now() - ACTIVE_DAYS * 24 * 60 * 60 * 1000);
    const scored = await this.prisma.$queryRaw<CommunityScoreRow[]>`
      WITH me AS (
        -- "collegeId" = the viewer's ACTIVE affiliation college, not the mirror.
        SELECT vu."id",
          ${activeAffiliationCollegeIdSql(Prisma.raw('vu."id"'))} AS "collegeId",
          ARRAY(
            SELECT DISTINCT lower(trim(i)) FROM unnest(vu."interests") i
            WHERE length(trim(i)) >= 3
          ) AS "interests"
        FROM "User" vu WHERE vu."id" = ${userId} LIMIT 1
      ),
      -- Read by user (a handful of rows) and anti-joined below. Written as a
      -- correlated NOT EXISTS against CommunityMember the planner cannot tell
      -- that me."id" is a single value, and scanned the whole table instead.
      my_communities AS (
        SELECT cm."communityId" AS "id"
        FROM "CommunityMember" cm, me
        WHERE cm."userId" = me."id"
      ),
      eligible AS (
        SELECT c."id", c."name", c."description", c."memberCount", c."createdAt",
          c."isPrivate"
        FROM "Community" c, me
        WHERE c."deletedAt" IS NULL
          AND c."isCampusCommunity" = false
          AND NOT EXISTS (
            SELECT 1 FROM my_communities mc WHERE mc."id" = c."id"
          )
          AND NOT EXISTS (
            SELECT 1 FROM "CommunityJoinRequest" jr
            WHERE jr."communityId" = c."id" AND jr."userId" = me."id"
              AND jr."status" = 'PENDING'
          )
      ),
      my_follows AS (
        SELECT f."followingId" AS "id"
        FROM "Follow" f, me
        WHERE f."followerId" = me."id"
        ORDER BY f."createdAt" DESC
        LIMIT 200
      ),
      -- Where the viewer's follows are members: read once, used by the friends
      -- arm and by the per-candidate friend signals below.
      follow_members AS (
        SELECT cm."communityId" AS "id", cm."userId" AS "friendId", cm."joinedAt"
        FROM my_follows mf
        JOIN "CommunityMember" cm ON cm."userId" = mf."id"
      ),
      friends_arm AS (
        SELECT fm."id"
        FROM follow_members fm
        JOIN eligible e ON e."id" = fm."id"
        WHERE e."isPrivate" = false
        GROUP BY fm."id"
        ORDER BY COUNT(*) DESC
        LIMIT ${POOL}
      ),
      interest_arm AS (
        SELECT e."id" FROM eligible e, me
        WHERE cardinality(me."interests") > 0
          AND EXISTS (
            SELECT 1 FROM unnest(me."interests") i
            WHERE e."name" ILIKE '%' || i || '%'
               OR e."description" ILIKE '%' || i || '%'
          )
        ORDER BY e."memberCount" DESC
        LIMIT ${POOL}
      ),
      -- Posts in the window per eligible community: read once, used by the
      -- active arm and by the per-candidate recentPosts signal below.
      recent_posts AS (
        SELECT p."communityId" AS "id", COUNT(*)::int AS "recentPosts"
        FROM "Post" p
        JOIN eligible e ON e."id" = p."communityId"
        WHERE p."deletedAt" IS NULL AND p."createdAt" >= ${since}
        GROUP BY p."communityId"
      ),
      active_arm AS (
        SELECT rp."id" FROM recent_posts rp
        ORDER BY rp."recentPosts" DESC
        LIMIT ${POOL}
      ),
      popular_arm AS (
        SELECT e."id" FROM eligible e
        ORDER BY e."memberCount" DESC
        LIMIT ${POOL}
      ),
      pool AS (
        SELECT "id" FROM friends_arm
        UNION SELECT "id" FROM interest_arm
        UNION SELECT "id" FROM active_arm
        UNION SELECT "id" FROM popular_arm
      ),
      pool_rows AS (
        SELECT e."id", e."memberCount", e."isPrivate", e."name", e."description",
          e."createdAt"
        FROM pool JOIN eligible e ON e."id" = pool."id"
      ),
      -- The per-candidate aggregates are grouped once over the whole pool and
      -- joined below. As correlated subqueries in the select list they ran once
      -- per candidate, each pass re-reading the viewer's follows, the
      -- candidate's members and CollegeAffiliation. Private communities are
      -- filtered out of the membership-derived ones here (see above), so their
      -- rows are never read at all.
      friend_rows AS (
        SELECT fm."id", fm."friendId", fm."joinedAt"
        FROM follow_members fm
        JOIN pool_rows pr ON pr."id" = fm."id"
        WHERE pr."isPrivate" = false
      ),
      friend_counts AS (
        SELECT fr."id", COUNT(*)::int AS "friendCount"
        FROM friend_rows fr
        GROUP BY fr."id"
      ),
      -- The most recently joined friend, by display name. Members who joined in
      -- the same instant (a bulk import) are ordered by id so the pick is stable.
      friend_sample AS (
        SELECT DISTINCT ON (fr."id") fr."id", u."displayName"
        FROM friend_rows fr
        JOIN "User" u ON u."id" = fr."friendId"
        ORDER BY fr."id", fr."joinedAt" DESC, fr."friendId"
      ),
      campus_counts AS (
        -- Verified members of the viewer's campus (active affiliation).
        SELECT cm."communityId" AS "id", COUNT(*)::int AS "campusMemberCount"
        FROM me
        JOIN "CollegeAffiliation" ca
          ON ca."collegeId" = me."collegeId" AND ca."revokedAt" IS NULL
        JOIN "CommunityMember" cm ON cm."userId" = ca."userId"
        JOIN pool_rows pr ON pr."id" = cm."communityId"
        WHERE pr."isPrivate" = false AND me."collegeId" IS NOT NULL
        GROUP BY cm."communityId"
      ),
      signals AS (
        SELECT
          e."id",
          e."memberCount",
          -- The three membership-derived signals stay blanked for private
          -- communities (see above), here as well as in the CTEs feeding them.
          CASE WHEN e."isPrivate" THEN 0
            ELSE COALESCE(fc."friendCount", 0) END AS "friendCount",
          CASE WHEN e."isPrivate" THEN NULL
            ELSE fs."displayName" END AS "friendSampleName",
          CASE WHEN e."isPrivate" OR me."collegeId" IS NULL THEN 0
            ELSE COALESCE(cc."campusMemberCount", 0) END AS "campusMemberCount",
          COALESCE(EXISTS (
            SELECT 1 FROM unnest(me."interests") i
            WHERE e."name" ILIKE '%' || i || '%'
               OR e."description" ILIKE '%' || i || '%'
          ), false) AS "interestMatch",
          COALESCE(rp."recentPosts", 0) AS "recentPosts",
          EXTRACT(EPOCH FROM (now() - e."createdAt")) / 86400.0 AS "ageDays"
        FROM pool_rows e
        CROSS JOIN me
        LEFT JOIN friend_counts fc ON fc."id" = e."id"
        LEFT JOIN friend_sample fs ON fs."id" = e."id"
        LEFT JOIN campus_counts cc ON cc."id" = e."id"
        LEFT JOIN recent_posts rp ON rp."id" = e."id"
      )
      SELECT
        s."id",
        s."friendCount",
        s."friendSampleName",
        s."campusMemberCount",
        s."interestMatch",
        s."recentPosts",
        (
          -- Friends inside is the strongest "worth joining" evidence there is.
          3.0 * ln(1 + s."friendCount")
          + CASE WHEN s."interestMatch" THEN 2.0 ELSE 0 END
          -- Local presence: the viewer's campus is in it.
          + 1.0 * ln(1 + s."campusMemberCount")
          -- Alive now, not just big. A community with no posts in the window
          -- gets nothing here, which is what lets a dormant giant sink.
          + 1.5 * ln(1 + s."recentPosts")
          + 0.4 * ln(1 + s."memberCount")
          -- A new community has had no time to gather members or posts;
          -- a small lift for its first two weeks gives it a chance to be seen.
          + CASE WHEN s."ageDays" < 14 THEN 0.5 ELSE 0 END
        )::float AS "score"
      FROM signals s
      ORDER BY "score" DESC, s."id"
      LIMIT ${sampleFrom}
    `;

    const picked = weightedSample(
      scored.map((r) => ({ ...r, score: Number(r.score) || 0 })),
      limit,
    );
    if (picked.length === 0) return [];

    const rows = await this.prisma.community.findMany({
      where: { id: { in: picked.map((p) => p.id) } },
    });
    const byId = new Map(rows.map((c) => [c.id, c]));

    // Every row is one the viewer is not in, so the membership fields are
    // known without asking. Emitted explicitly all the same, so the payload is
    // self-describing and no consumer has to infer state from a missing field.
    return picked.flatMap((p) => {
      const c = byId.get(p.id);
      if (!c) return [];
      const friendCount = Number(p.friendCount) || 0;
      return [
        {
          ...c,
          isJoined: false,
          userRole: null,
          // Additive: clients that predate these fields ignore them.
          reason: pickCommunityReason({
            friendCount,
            campusMemberCount: Number(p.campusMemberCount) || 0,
            interestMatch: !!p.interestMatch,
            recentPosts: Number(p.recentPosts) || 0,
          }),
          friendCount,
          friendSampleName: p.friendSampleName,
          campusMemberCount: Number(p.campusMemberCount) || 0,
        },
      ];
    });
  }

  async getCampusCommunities(
    userId: string,
    limit = 30,
    offset = 0,
    search?: string,
    // The caller's campus from their affiliation (CampusAccessService). Falls
    // back to the user row only for callers that do not pass it.
    affiliationCollegeId?: string,
  ) {
    if (!userId) return [];

    const collegeId =
      affiliationCollegeId ?? (await this.resolveCollegeId(userId));
    if (!collegeId) return [];

    const searchTerm = (search || '').trim();
    const searchWhere = searchTerm
      ? {
          OR: [
            { name: { contains: searchTerm, mode: 'insensitive' as const } },
            {
              description: {
                contains: searchTerm,
                mode: 'insensitive' as const,
              },
            },
          ],
        }
      : {};

    // Only the unfiltered first page at a common size is cached; see
    // communities-list-cache.ts.
    const cacheKey = searchTerm
      ? null
      : campusCommunitiesCacheKey(collegeId, limit, offset);
    let communities = cacheKey
      ? await this.getCachedList<CampusCommunityRow>(cacheKey)
      : null;
    if (!communities) {
      communities = await this.prisma.community.findMany({
        where: {
          deletedAt: null,
          isCampusCommunity: true,
          collegeId,
          ...searchWhere,
        },
        // Only what the campus surfaces render: the card (avatar, name,
        // description, member count, join button) and the sidebar's joined
        // list (id, name, ownerId, plus the membership fields computed below).
        //
        // The unprojected `findMany` this replaces returned every column,
        // including three that are constant for every row the query can
        // return — `deletedAt` is null, `isCampusCommunity` is true and
        // `collegeId` is the caller's, all by construction — plus `slug`,
        // `isPrivate`, `updatedAt`, `createdAt` and the two cover/media ids,
        // none of which any consumer of this endpoint reads.
        select: CAMPUS_LIST_SELECT,
        orderBy: { memberCount: 'desc' },
        take: limit,
        skip: offset,
      });
      if (cacheKey) await this.setCachedList(cacheKey, communities, 120);
    }

    if (communities.length === 0) return [];

    const userMemberships = await this.prisma.communityMember.findMany({
      where: { userId, communityId: { in: communities.map((c) => c.id) } },
      select: { communityId: true, role: true },
    });

    const membershipMap = new Map(
      userMemberships.map((m) => [m.communityId, m.role]),
    );

    return communities.map((c) => {
      const isOwner = Boolean(c.ownerId && c.ownerId === userId);
      const isMember = membershipMap.has(c.id);
      return {
        ...c,
        isJoined: isMember || isOwner,
        userRole: isOwner ? 'OWNER' : membershipMap.get(c.id) || null,
      };
    });
  }

  async getCommunityById(id: string, userId?: string) {
    // Check Redis first for a cached detail response
    let community = await this.getCachedCommunity<CommunityDetailRow>(id);
    if (!community) {
      community = await this.prisma.community.findUnique({
        where: { id },
        include: COMMUNITY_DETAIL_INCLUDE,
      });

      if (!community) {
        throw new NotFoundException('COMMUNITY_NOT_FOUND');
      }

      if (community.deletedAt) {
        throw new NotFoundException('COMMUNITY_DELETED');
      }

      const baseForCache = { ...community };
      await this.setCachedCommunity(id, baseForCache, 60);
    }

    const ownerId = community.ownerId;
    let members: StripMember[] = community.members;
    let ownerRow: StripMember | null = null;
    if (
      ownerId &&
      community.owner &&
      !members.some((m) => m.userId === ownerId)
    ) {
      ownerRow = {
        userId: community.owner.id,
        communityId: community.id,
        joinedAt: community.createdAt,
        role: 'OWNER',
        user: community.owner,
      };
      members = [ownerRow, ...members];
    }

    /**
     * The viewer's own membership.
     *
     * Taken from the loaded strip when the strip is complete — that is the
     * overwhelmingly common case and it costs nothing. The strip is capped at
     * MEMBER_STRIP_LIMIT, though, and when it comes back full it may be a
     * window onto a larger membership: a genuine member outside that window
     * was previously reported as `isJoined: false` with a null role, and shown
     * a Join button for a community they were already in. So when the strip is
     * full AND the viewer is not in it, and only then, ask the database.
     *
     * The row also carries the moderator-notice timestamps, so the notice
     * below costs no query of its own either way.
     *
     * Resolved ahead of the batch below rather than after it. The two are
     * independent and ran back to back before, so the page pays the same; what
     * it buys is that whether the viewer is in is known when the online count
     * is decided.
     */
    const rawMembers = members;
    let viewerMembership: {
      role: string;
      moderatorPromotedAt: Date | null;
      moderatorNoticeAckedAt: Date | null;
    } | null = null;

    if (userId) {
      const fromStrip = rawMembers.find((m) => m.userId === userId);
      if (fromStrip) {
        viewerMembership = {
          role: fromStrip.role,
          moderatorPromotedAt: fromStrip.moderatorPromotedAt ?? null,
          moderatorNoticeAckedAt: fromStrip.moderatorNoticeAckedAt ?? null,
        };
      } else if (rawMembers.length >= MEMBER_STRIP_LIMIT) {
        viewerMembership = await this.prisma.communityMember.findUnique({
          where: { userId_communityId: { userId, communityId: id } },
          select: {
            role: true,
            moderatorPromotedAt: true,
            moderatorNoticeAckedAt: true,
          },
        });
      }
    }

    const isOwner = Boolean(
      userId && community.ownerId && community.ownerId === userId,
    );
    const isJoined = !!viewerMembership || isOwner;

    /**
     * Everything this viewer needs on top of the shared community body.
     *
     * The reads below used to run strictly one after another — block list,
     * presence, the viewer's college — and the client
     * made a fifth HTTP request of its own for the moderator notice. None of
     * them depends on another, so the page paid the sum where it only ever
     * needed the slowest.
     *
     * The two viewer-membership reads are deliberately NOT in this batch.
     * Making them unconditional so they could join it measured SLOWER on the
     * common case (a small community whose viewer is already in the loaded
     * strip): it turns two reads that usually cost nothing into two the
     * database always serves. They are resolved separately, from the strip
     * when the strip can answer, and from the database only when it cannot.
     */
    const loadedMemberIds: string[] = members
      .map((m) => m.userId)
      .filter(Boolean);

    const needsCollege = Boolean(
      userId && community.isCampusCommunity && community.collegeId,
    );

    const [visibleIdList, presenceMap, viewerCollegeId] = await Promise.all([
      // Hide blocked members from this viewer only. Membership itself is
      // never touched by a block — both users stay in the community with
      // full access — so this filters the loaded strip and nothing else.
      // `_count.members` is left alone deliberately: the count must stay
      // accurate ("2,341 members") even though some of them are not
      // rendered for this viewer.
      //
      // Applied after the viewer-independent Redis cache is read, so one
      // cached community body can still serve every viewer with a different
      // block list.
      userId && loadedMemberIds.length
        ? this.blocksService.filterBlockedUsers(userId, loadedMemberIds)
        : Promise.resolve(null),
      // Fetched for every loaded member rather than only the unblocked ones,
      // which is what lets it run alongside the block query instead of after
      // it. The strip is capped, so this is at most a few dozen extra keys
      // in an MGET that was already being issued, and the entries for
      // filtered-out members are simply never read.
      loadedMemberIds.length
        ? this.presenceService.getPresenceMany(loadedMemberIds)
        : Promise.resolve(new Map<string, UserPresence>()),
      needsCollege ? this.resolveCollegeId(userId!) : Promise.resolve(null),
    ]);

    if (visibleIdList) {
      const visibleIds = new Set(visibleIdList);
      members = members.filter((m) => visibleIds.has(m.userId));
    }

    const userRole = isOwner ? 'OWNER' : viewerMembership?.role || null;

    // Eligibility check for Campus communities
    let isEligibleToJoin = true;
    let eligibilityMessage: string | null = null;

    if (community.isCampusCommunity && community.collegeId) {
      if (!viewerCollegeId || viewerCollegeId !== community.collegeId) {
        isEligibleToJoin = false;
        const collegeName = community.college?.name || 'this college';
        eligibilityMessage = `You're not eligible to join this community. This community is limited to people who verified ${collegeName}'s email.`;
      }
    }

    // Pending join request check for Private communities.
    //
    // Only for a non-member of a private community — the one case whose answer
    // can be anything but false. Issuing it unconditionally so it could join
    // the batch above meant every member of every private community paid for a
    // lookup whose result was thrown away.
    let hasPendingRequest = false;
    if (userId && community.isPrivate && !isJoined) {
      const pendingReq = await this.prisma.communityJoinRequest.findUnique({
        where: { communityId_userId: { communityId: id, userId } },
        select: { status: true },
      });
      hasPendingRequest = pendingReq?.status === 'PENDING';
    }

    /**
     * The pending "you're now a moderator" notice, carried on the community.
     *
     * The doc comment on `getModeratorNotice` has always claimed this travels
     * with the community "so opening it costs no extra round trip", but the
     * client had to ask a separate endpoint for it — with `staleTime: 0`, so
     * every mount and every window focus fired another request, for every
     * viewer, the overwhelming majority of whom are not moderators and get
     * `null`. The timestamps needed to answer it are already on the membership
     * row read above, so this now costs nothing and the request is gone.
     *
     * `GET :id/moderator-notice` is unchanged and still served, for any client
     * that has not been updated.
     */
    const moderatorNotice = this.pendingModeratorNotice(viewerMembership);

    const canViewPosts = isJoined || (!community.isPrivate && isEligibleToJoin);

    // What the viewer may see of the roster. A community the viewer cannot read
    // (private and not joined, or a campus they are not eligible for) shows
    // no member list and no online count at all: the strip carried usernames,
    // avatars, roles and live presence, which is exactly what a join-request
    // landing page does not need and an outsider must not get.
    const memberIdsShown = canViewPosts ? members.map((m) => m.userId) : [];
    // The viewer's own row rides in the same read: their `showOnlineStatus`
    // decides whether they see anyone online, and was a second query.
    const memberSettings = memberIdsShown.length
      ? await this.prisma.userSettings.findMany({
          where: {
            userId: {
              in: userId
                ? [...new Set([...memberIdsShown, userId])]
                : memberIdsShown,
            },
          },
          select: {
            userId: true,
            showOnlineStatus: true,
            whoCanSeeOnline: true,
          },
        })
      : [];
    const settingsById = new Map(memberSettings.map((st) => [st.userId, st]));
    // Each member's own presence rules, blocks and the viewer's own status
    // apply; `isOnline` and `lastActive` are masked together.
    const maskedPresence = await maskPresenceForViewer(
      userId,
      memberIdsShown.map((memberId) => ({
        userId: memberId,
        rule: settingsById.get(memberId)?.whoCanSeeOnline || 'everyone',
        isEnabled: settingsById.get(memberId)?.showOnlineStatus !== false,
      })),
      presenceMap,
      this.prisma,
      this.blocksService,
      userId
        ? { viewerShowsOnline: showsOnline(settingsById.get(userId)) }
        : {},
    );

    // Built as new objects: the rows may be the ones just written to the
    // viewer-independent cache, and presence is per request.
    const presentedMembers = canViewPosts
      ? members.map((m) => {
          const { isOnline, lastActive } = maskedPresence.get(m.userId) ?? {
            isOnline: false,
            lastActive: null,
          };
          return {
            ...m,
            role: ownerId && m.userId === ownerId ? ('OWNER' as const) : m.role,
            isOnline,
            online: isOnline,
            user: m.user
              ? {
                  ...m.user,
                  isOnline,
                  online: isOnline,
                  lastActive,
                }
              : m.user,
          };
        })
      : [];

    // The synthesised owner row used to share its `user` object with
    // `community.owner`, and the presence fields were written onto it in place,
    // so the response's `owner` carried them too whenever that row was shown.
    // Kept as it was.
    const ownerIndex =
      ownerRow && canViewPosts ? members.indexOf(ownerRow) : -1;

    return {
      ...community,
      owner:
        ownerIndex >= 0 ? presentedMembers[ownerIndex].user : community.owner,
      members: presentedMembers,
      isJoined,
      // The community "active now" count is gone (owner, 2026-11-14): it read
      // every member's id and presence on each view, and the app no longer
      // shows it. Still sent, as 0, because installed builds read the fields.
      online: 0,
      onlineCount: 0,
      userRole,
      isEligibleToJoin,
      eligibilityMessage,
      canViewPosts,
      hasPendingRequest,
      moderatorNotice,
    };
  }

  async joinCommunity(communityId: string, userId: string) {
    // Joining is NOT selfie-gated (docs/FEATURES_AND_FLOWS.md: only creating
    // a community is). A campus community still requires the active
    // affiliation to its college, checked below.
    const community = await this.prisma.community.findUnique({
      where: { id: communityId },
      select: {
        deletedAt: true,
        isPrivate: true,
        isCampusCommunity: true,
        collegeId: true,
        ownerId: true,
        memberCount: true,
        college: { select: { name: true } },
      },
    });
    if (!community || community.deletedAt)
      throw new NotFoundException('Community not found');

    // 1. Campus Eligibility Check
    if (community.isCampusCommunity && community.collegeId) {
      const userCollegeId = await this.resolveCollegeId(userId);
      if (!userCollegeId || userCollegeId !== community.collegeId) {
        const collegeName = community.college?.name || 'this college';
        throw new ForbiddenException(
          `You're not eligible to join this community. This community is limited to people who verified ${collegeName}'s email.`,
        );
      }
    }

    // 2. Private Community Join Request Workflow
    if (community.isPrivate) {
      const existingMember = await this.prisma.communityMember.findUnique({
        where: { userId_communityId: { userId, communityId } },
      });
      if (existingMember)
        return { success: true, status: 'MEMBER', isJoined: true };

      const previous = await this.prisma.communityJoinRequest.findUnique({
        where: { communityId_userId: { communityId, userId } },
        select: { status: true },
      });
      await this.prisma.communityJoinRequest.upsert({
        where: { communityId_userId: { communityId, userId } },
        create: { communityId, userId, status: 'PENDING' },
        update: { status: 'PENDING' },
      });
      // Only a request that was not already waiting notifies: tapping Join
      // again on a pending request must not re-alert the moderators.
      if (previous?.status !== 'PENDING') {
        this.notifyCommunityReviewers(communityId, userId, 'requested');
      }

      if (community.ownerId) {
        void this.domainEventService.emit('community.joinRequested', {
          communityId,
          userId,
          ownerId: community.ownerId,
        });
      }

      return {
        success: true,
        status: 'PENDING',
        hasPendingRequest: true,
        message: 'Join request submitted to moderators.',
      };
    }

    // 3. Public or Campus Community -> Direct Instant Join
    const lockKey = `toggle:join:${userId}:${communityId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      let newCount = community.memberCount;
      const joined = await this.prisma.$transaction(async (tx) => {
        const existing = await tx.communityMember.findUnique({
          where: { userId_communityId: { userId, communityId } },
        });
        if (existing) return false;

        await tx.communityMember.create({
          data: { userId, communityId, role: 'MEMBER' },
        });
        const updated = await tx.community.update({
          where: { id: communityId },
          data: { memberCount: { increment: 1 } },
          select: { memberCount: true },
        });
        newCount = updated.memberCount;
        return true;
      });

      if (joined) {
        void this.domainEventService.emit('community.memberJoined', {
          communityId,
          userId,
          memberCount: newCount,
        });
        await this.invalidateCommunityCache(
          communityId,
          community.collegeId ?? undefined,
        );
        // Campus communities are joined by a whole college as routine; only
        // communities someone created and runs tell their admins.
        if (!community.isCampusCommunity) {
          this.notifyCommunityReviewers(communityId, userId, 'joined');
        }
      }

      return { success: true, status: 'MEMBER', isJoined: true };
    });
  }

  /**
   * Tells the people who run a community that someone joined it, or asked to.
   *
   * Runs after the join (or the request) has committed, detached, so a
   * notification failure can never fail the join. Recipients are the owner and
   * the moderators whose role may review join requests - the same capability
   * table the requests screen enforces.
   *
   * The fan-out is bounded by JOIN_NOTIFY_REVIEWER_CEILING, but the bound is
   * applied in the query to reviewers only, in a stable order (longest-serving
   * first), and overflowing it is logged. It used to be `take: 50` over every
   * OWNER/MODERATOR row in no order, then a second `slice(0, 25)`, so on a
   * team larger than 25 an arbitrary, different subset was told each time
   * and nothing recorded that anyone had been skipped.
   */
  private notifyCommunityReviewers(
    communityId: string,
    actorId: string,
    kind: 'joined' | 'requested',
  ): void {
    detach('community join notification', async () => {
      // The actor is read through the row the join just wrote, which is
      // also proof the join (or request) is really there.
      const actorSelect = {
        select: { id: true, username: true, displayName: true, avatar: true },
      };
      const [community, joinRow, staff] = await Promise.all([
        this.prisma.community.findUnique({
          where: { id: communityId },
          select: { id: true, name: true, avatarKey: true, ownerId: true },
        }),
        kind === 'joined'
          ? this.prisma.communityMember.findUnique({
              where: { userId_communityId: { userId: actorId, communityId } },
              select: { user: actorSelect },
            })
          : this.prisma.communityJoinRequest.findUnique({
              where: { communityId_userId: { communityId, userId: actorId } },
              select: { user: actorSelect },
            }),
        this.prisma.communityMember.findMany({
          where: {
            communityId,
            role: { in: COMMUNITY_CAPABILITIES.REVIEW_JOIN_REQUESTS.roles },
          },
          select: { userId: true, role: true },
          orderBy: [{ joinedAt: 'asc' }, { userId: 'asc' }],
          // One past the ceiling, so overflowing it is observable.
          take: JOIN_NOTIFY_REVIEWER_CEILING + 1,
        }),
      ]);
      const actor = joinRow?.user;
      if (!community || !actor) return;
      const recipients = new Set<string>();
      if (community.ownerId) recipients.add(community.ownerId);
      for (const m of staff.slice(0, JOIN_NOTIFY_REVIEWER_CEILING)) {
        if (roleCan(m.role, 'REVIEW_JOIN_REQUESTS')) recipients.add(m.userId);
      }
      recipients.delete(actorId);
      if (staff.length > JOIN_NOTIFY_REVIEWER_CEILING) {
        this.logger.warn(
          `Community ${communityId} has more than ${JOIN_NOTIFY_REVIEWER_CEILING} join reviewers; ` +
            `only the longest-serving ${JOIN_NOTIFY_REVIEWER_CEILING} were told about this ${kind === 'joined' ? 'join' : 'request'}.`,
        );
      }
      for (const recipientId of recipients) {
        const dto = this.notificationFactory.createCommunityJoin(
          actor,
          {
            id: community.id,
            name: community.name,
            avatar: community.avatarKey,
          },
          recipientId,
          kind,
        );
        if (dto) await this.notificationsService.createNotification(dto);
      }
    });
  }

  async getPendingRequests(communityId: string, requestingUserId: string) {
    // Two independent lookups, previously awaited one after the other for
    // every request that only needed to know whether the caller may act.
    const [member, community] = await Promise.all([
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: { ownerId: true },
      }),
    ]);

    const isOwnerOrMod =
      community?.ownerId === requestingUserId ||
      roleCan(member?.role, 'REVIEW_JOIN_REQUESTS');
    if (!isOwnerOrMod) {
      throw new ForbiddenException(
        'Only community owners or moderators can view join requests',
      );
    }

    return this.prisma.communityJoinRequest.findMany({
      where: {
        communityId,
        status: 'PENDING',
        // Deleted / suspended accounts are not people a moderator can admit.
        user: { deletedAt: null, accountStatus: 'ACTIVE' },
      },
      orderBy: { createdAt: 'desc' },
      include: {
        user: {
          select: {
            id: true,
            username: true,
            displayName: true,
            avatar: true,
          },
        },
      },
    });
  }

  async acceptJoinRequest(
    communityId: string,
    requestId: string,
    requestingUserId: string,
  ) {
    // Two independent lookups, previously awaited one after the other for
    // every request that only needed to know whether the caller may act.
    const [member, community] = await Promise.all([
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: {
          ownerId: true,
          collegeId: true,
          isCampusCommunity: true,
          name: true,
        },
      }),
    ]);

    const isOwnerOrMod =
      community?.ownerId === requestingUserId ||
      roleCan(member?.role, 'REVIEW_JOIN_REQUESTS');
    if (!isOwnerOrMod) {
      throw new ForbiddenException(
        'Only community owners or moderators can manage join requests',
      );
    }

    const joinReq = await this.prisma.communityJoinRequest.findUnique({
      where: { id: requestId },
    });
    if (!joinReq || joinReq.communityId !== communityId) {
      throw new NotFoundException('Join request not found');
    }

    // Joining is not selfie-gated, so neither is approving a request. A
    // campus community does require the requester's ACTIVE affiliation to its
    // college at approval time: the email may have been removed or revoked
    // since the request was made.
    if (community?.isCampusCommunity && community.collegeId) {
      const requesterCollegeId = await this.resolveCollegeId(joinReq.userId);
      if (requesterCollegeId !== community.collegeId) {
        throw new ForbiddenException(
          "The requesting user no longer holds this college's verified email",
        );
      }
    }

    // Already answered: a repeat accept is a harmless no-op, but an accept of
    // a request that was declined must not quietly admit the user.
    if (joinReq.status !== 'PENDING') {
      if (joinReq.status === 'ACCEPTED') return { success: true };
      throw new BadRequestException('This request has already been handled');
    }

    let newMemberCount = 0;
    let claimed = false;
    await this.prisma.$transaction(async (tx) => {
      // Only one caller can move the request off PENDING; a concurrent or
      // repeated accept sees count 0 and changes nothing.
      const moved = await tx.communityJoinRequest.updateMany({
        where: { id: requestId, status: 'PENDING' },
        data: { status: 'ACCEPTED' },
      });
      if (moved.count === 0) return;
      claimed = true;
      // The counter moves only when this call actually created the member row
      // (the user may already be a member by another route).
      const added = await tx.communityMember.createMany({
        data: [{ userId: joinReq.userId, communityId, role: 'MEMBER' }],
        skipDuplicates: true,
      });
      const updated =
        added.count > 0
          ? await tx.community.update({
              where: { id: communityId },
              data: { memberCount: { increment: added.count } },
              select: { memberCount: true },
            })
          : await tx.community.findUnique({
              where: { id: communityId },
              select: { memberCount: true },
            });
      newMemberCount = updated?.memberCount ?? 0;
    });
    if (!claimed) return { success: true };

    await this.invalidateCommunityCache(
      communityId,
      community?.collegeId ?? undefined,
    );
    void this.domainEventService.emit('community.requestAccepted', {
      communityId,
      userId: joinReq.userId,
      memberCount: newMemberCount,
      // For the applicant's "you're in" notice.
      communityName: community?.name ?? null,
    });
    return { success: true };
  }

  async declineJoinRequest(
    communityId: string,
    requestId: string,
    requestingUserId: string,
  ) {
    // Two independent lookups, previously awaited one after the other for
    // every request that only needed to know whether the caller may act.
    const [member, community] = await Promise.all([
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: { ownerId: true, name: true },
      }),
    ]);

    const isOwnerOrMod =
      community?.ownerId === requestingUserId ||
      roleCan(member?.role, 'REVIEW_JOIN_REQUESTS');
    if (!isOwnerOrMod) {
      throw new ForbiddenException(
        'Only community owners or moderators can manage join requests',
      );
    }

    const joinReq = await this.prisma.communityJoinRequest.findUnique({
      where: { id: requestId },
    });
    if (!joinReq || joinReq.communityId !== communityId) {
      throw new NotFoundException('Join request not found');
    }

    if (joinReq.status !== 'PENDING') {
      if (joinReq.status === 'DECLINED') return { success: true };
      throw new BadRequestException('This request has already been handled');
    }

    // Conditional on PENDING so a request accepted a moment ago (by another
    // moderator) is not flipped to DECLINED while its member row stays.
    const moved = await this.prisma.communityJoinRequest.updateMany({
      where: { id: requestId, status: 'PENDING' },
      data: { status: 'DECLINED' },
    });
    if (moved.count === 0) return { success: true };

    // The applicant is told (their Requested button resets to Request to
    // Join, which on its own looked like the request had been lost).
    void this.domainEventService.emit('community.requestDeclined', {
      communityId,
      userId: joinReq.userId,
      communityName: community?.name ?? null,
    });
    return { success: true };
  }

  async leaveCommunity(communityId: string, userId: string) {
    const community = await this.prisma.community.findUnique({
      where: { id: communityId },
      select: {
        deletedAt: true,
        ownerId: true,
        collegeId: true,
        memberCount: true,
      },
    });
    if (!community || community.deletedAt)
      throw new NotFoundException('Community not found');

    if (community.ownerId === userId) {
      throw new ForbiddenException(
        'Community owner cannot leave without transferring ownership',
      );
    }

    const lockKey = `toggle:join:${userId}:${communityId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      let newCount = community.memberCount;
      const left = await this.prisma.$transaction(async (tx) => {
        const existing = await tx.communityMember.findUnique({
          where: { userId_communityId: { userId, communityId } },
        });
        if (!existing) return false;

        await tx.communityMember.delete({
          where: { userId_communityId: { userId, communityId } },
        });
        const updated = await tx.community.update({
          where: { id: communityId },
          data: { memberCount: { decrement: 1 } },
          select: { memberCount: true },
        });
        newCount = Math.max(0, updated.memberCount);
        return true;
      });

      if (left) {
        await this.afterMemberLeft(
          communityId,
          userId,
          newCount,
          community.collegeId ?? undefined,
        );
      }

      return { success: true };
    });
  }

  /**
   * What every committed leave does next: tell the room and the person who
   * left (open clients drop the community and refresh its count), then drop
   * the cached lists and the community's cached detail.
   */
  private async afterMemberLeft(
    communityId: string,
    userId: string,
    memberCount: number,
    collegeId?: string,
  ): Promise<void> {
    void this.domainEventService.emit('community.memberLeft', {
      communityId,
      userId,
      memberCount,
    });
    await this.invalidateCommunityCache(communityId, collegeId);
  }

  /**
   * Cache and realtime follow-up to a campus exit
   * (`leaveCampusCommunities`), which the campus-affiliation service runs in
   * the same transaction as the affiliation change. Called after that commits.
   * Each removal goes through the same path as a normal leave; each handover
   * is announced exactly as `transferOwnership` announces one.
   */
  async announceCampusExit(
    userId: string,
    collegeId: string,
    exit: CampusCommunityExit,
  ): Promise<void> {
    for (const removed of exit.removed) {
      await this.afterMemberLeft(
        removed.communityId,
        userId,
        removed.memberCount,
        collegeId,
      );
    }
    for (const transfer of exit.transfers) {
      await this.afterOwnershipTransferred({
        communityId: transfer.communityId,
        communityName: transfer.communityName,
        newOwnerId: transfer.newOwnerId,
        previousOwnerId: userId,
        collegeId,
      });
    }
  }

  private async afterOwnershipTransferred(args: {
    communityId: string;
    communityName: string;
    newOwnerId: string;
    previousOwnerId: string;
    collegeId?: string;
  }): Promise<void> {
    await this.invalidateCommunityCache(args.communityId, args.collegeId);
    void this.domainEventService.emit(
      'community.ownershipTransferred',
      {
        communityId: args.communityId,
        newOwnerId: args.newOwnerId,
        previousOwnerId: args.previousOwnerId,
        communityName: args.communityName,
      },
      [args.newOwnerId, args.previousOwnerId],
    );
  }

  /**
   * Accepts only values that can actually resolve to an image, and drops
   * anything else.
   *
   * The create form used to seed this field with the community's initial letter
   * when no picture was chosen, so rows were persisted with avatarKey "H" / "J".
   * The client renders a bare string as /api/media/<value>, so every paint fired
   * a request the media route rejected as a malformed key. A placeholder initial
   * is presentation and is derived from the name at render time; it must never be
   * stored here.
   *
   * Valid shapes: a storage object key ("communities/ab12.webp"), an
   * /api/media/... path, or an absolute http(s) URL for external avatars.
   */
  private sanitizeMediaRef(value: unknown): string | null {
    if (typeof value !== 'string') return null;
    const v = value.trim();
    if (!v) return null;
    if (/^https?:\/\//i.test(v)) return v;
    if (v.startsWith('/api/media/')) return v;
    if (/^[a-zA-Z0-9_-]+\/[a-zA-Z0-9._-]+$/.test(v)) return v;
    return null;
  }

  async createCommunity(data: CreateCommunityDto, creatorId: string) {
    const rawSlug = (data.name || 'community')
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, '-')
      .replace(/(^-|-$)/g, '');
    const slug = rawSlug || `community-${Date.now()}`;
    const wantsCampus = Boolean(
      data.isCampusCommunity || data.privacy === 'campus',
    );

    // The three reads are independent, so they run in one round of parallel
    // queries rather than three sequential ones. The verification check is
    // still decided before anything is written; the other two are plain reads
    // whose results are simply discarded when it fails.
    const [creator, existing, creatorCollegeId] = await Promise.all([
      this.prisma.user.findUnique({
        where: { id: creatorId },
        select: { verificationStatus: true },
      }),
      this.prisma.community.findUnique({
        where: { slug },
        select: { id: true },
      }),
      // A campus community belongs to the creator's ACTIVE affiliation
      // college, never the `User.collegeId` mirror: a removed or revoked
      // college email must not let anyone found a community for that campus.
      wantsCampus
        ? this.resolveCollegeId(creatorId)
        : Promise.resolve<string | null>(null),
    ]);
    if (!creator || creator.verificationStatus !== 'VERIFIED') {
      throw new ForbiddenException('Verify your account to create communities');
    }
    // Asking for Campus without an active college affiliation used to fall
    // through to an ordinary public community: the creator was promised
    // "visible only to students in your college" and got one anyone can read.
    if (wantsCampus && !creatorCollegeId) {
      throw new BadRequestException(
        'Add your college email to create a campus community.',
      );
    }
    const finalSlug = existing ? `${slug}-${Date.now()}` : slug;

    // Every new community starts with the platform defaults, stored on the
    // row exactly like an upload would be. Not a render-time fallback: the
    // record genuinely carries an image reference from the moment it exists,
    // so the community looks finished everywhere immediately and the admin
    // can replace it through the ordinary crop-and-upload flow.
    const avatarVal =
      this.sanitizeMediaRef(data.avatarKey) ??
      this.defaultAssets.refFor('community-avatar');
    // Cover starts as null — the frontend renders the theme-aware empty cover
    // state via CSS (--empty-cover-bg) when no image has been uploaded.
    const coverVal = this.sanitizeMediaRef(data.coverKey) ?? null;
    // `desc`, `avatar` and `coverImage` were also read here as aliases. None is
    // on CreateCommunityDto, and the global ValidationPipe refuses unlisted
    // fields, so they could never arrive.
    // The DTO already normalised it; repeated here for callers that skip the
    // HTTP pipe (scripts, other services).
    const descVal =
      (typeof data.description === 'string'
        ? normalizeMultilineText(data.description)
        : '') || undefined;

    // Only images the creator uploaded (or shared platform defaults) may be
    // attached; another user's media key is refused.
    await assertMediaRefsOwnedBy(this.prisma, creatorId, [avatarVal, coverVal]);

    const screening = await this.screenCommunityText(
      { name: data.name, description: descVal },
      creatorId,
    );

    const createData: Prisma.CommunityCreateInput = {
      name: data.name,
      description: descVal,
      avatarKey: avatarVal,
      coverKey: coverVal,
      slug: finalSlug,
      memberCount: 1,
      owner: { connect: { id: creatorId } },
      isPrivate:
        data.isPrivate !== undefined
          ? Boolean(data.isPrivate)
          : data.privacy === 'private',
      // The colour picked at creation. It was never written, so every community
      // fell back to the theme primary wherever it was drawn without a picture,
      // and the palette choice made in the create dialog was silently discarded.
      color:
        typeof data.color === 'string' && data.color.trim()
          ? data.color.trim().slice(0, 200)
          : null,
      members: {
        create: [{ userId: creatorId, role: 'OWNER' }],
      },
    };

    if (wantsCampus && creatorCollegeId) {
      createData.isCampusCommunity = true;
      createData.college = { connect: { id: creatorCollegeId } };
    }

    if (avatarVal && typeof avatarVal === 'string') {
      if (avatarVal.startsWith('/api/media/')) {
        createData.avatarMedia = {
          connect: { objectKey: avatarVal.replace('/api/media/', '') },
        };
      } else if (avatarVal.startsWith('http')) {
        createData.avatarMedia = {
          connectOrCreate: {
            where: { objectKey: avatarVal },
            create: {
              provider: 'external',
              bucket: 'external',
              objectKey: avatarVal,
              mimeType: 'image/jpeg',
              fileSize: 0,
              ownerId: creatorId,
            },
          },
        };
      }
    }

    if (coverVal && typeof coverVal === 'string') {
      if (coverVal.startsWith('/api/media/')) {
        createData.coverMedia = {
          connect: { objectKey: coverVal.replace('/api/media/', '') },
        };
      } else if (coverVal.startsWith('http')) {
        createData.coverMedia = {
          connectOrCreate: {
            where: { objectKey: coverVal },
            create: {
              provider: 'external',
              bucket: 'external',
              objectKey: coverVal,
              mimeType: 'image/jpeg',
              fileSize: 0,
              ownerId: creatorId,
            },
          },
        };
      }
    }

    let created;
    try {
      created = await this.prisma.community.create({
        data: createData,
        include: {
          members: {
            include: {
              user: {
                select: {
                  id: true,
                  username: true,
                  displayName: true,
                  avatar: true,
                },
              },
            },
          },
          _count: {
            select: { members: true, posts: true },
          },
        },
      });
    } catch (err) {
      if (avatarVal) {
        this.mediaCleanupService
          ?.discardFailedNewUpload(avatarVal, creatorId)
          .catch(() => {});
      }
      if (coverVal) {
        this.mediaCleanupService
          ?.discardFailedNewUpload(coverVal, creatorId)
          .catch(() => {});
      }
      throw err;
    }

    void this.domainEventService.emit('community.created', {
      communityId: created.id,
      creatorId,
      community: created,
    });
    // The community is committed: a cache failure must not fail the request,
    // or the idempotency interceptor releases the key and a retry creates a
    // second community.
    try {
      await this.invalidateCommunityCache(created.id);
    } catch (err: unknown) {
      this.logger.warn(
        `createCommunity: cache invalidation failed for ${created.id}: ${errorMessage(err)}`,
      );
    }
    await this.settleCommunityScreening(created.id, creatorId, screening, {
      avatar: avatarVal,
      cover: coverVal,
    });
    return created;
  }

  async updateCommunity(
    communityId: string,
    data: UpdateCommunityDto,
    requestingUserId: string,
  ) {
    const [community, member] = await Promise.all([
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: {
          ownerId: true,
          avatarKey: true,
          coverKey: true,
          // For content moderation: only a changed name or description is
          // checked again.
          name: true,
          description: true,
        },
      }),
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
    ]);
    if (!community) throw new NotFoundException('Community not found');

    const isOwner =
      community.ownerId === requestingUserId || member?.role === 'OWNER';

    if (!isOwner) {
      throw new ForbiddenException(
        'Only the community owner can update community info',
      );
    }

    // Every media change goes through the relation (checked) input — never the
    // raw `avatarMediaId` / `coverMediaId` columns. Prisma rejects a mix of the
    // two in one update, and the edit modal always sends both images: a
    // community with the default avatar and no cover produced exactly that mix,
    // so every save to one failed (pending item A16).
    const updateData: Prisma.CommunityUpdateInput = {};
    if (data.name !== undefined) updateData.name = data.name;
    // An empty description clears it. `undefined` would tell Prisma to leave
    // the column alone, so erasing the text saved "successfully" and the old
    // description came back on the next load.
    if (data.description !== undefined) {
      const description =
        typeof data.description === 'string'
          ? normalizeMultilineText(data.description)
          : '';
      updateData.description = description || null;
    }
    if (data.isPrivate !== undefined) {
      updateData.isPrivate = Boolean(data.isPrivate);
    }

    // Attaching another user's uploaded image is refused; re-saving the image
    // the community already has is always fine.
    await assertMediaRefsOwnedBy(
      this.prisma,
      requestingUserId,
      [
        this.sanitizeMediaRef(data.avatarKey),
        typeof data.coverKey === 'string' ? data.coverKey : null,
      ],
      [community.avatarKey, community.coverKey],
    );

    const rawAvatarInput = data.avatarKey;
    // Clearing the avatar is an explicit action (sending null or empty string);
    // only a non-empty value that cannot be a media reference is discarded.
    const avatarInput =
      rawAvatarInput === null || rawAvatarInput === ''
        ? null
        : this.sanitizeMediaRef(rawAvatarInput);

    if (rawAvatarInput !== undefined) {
      updateData.avatarKey = avatarInput;
      const link = avatarInput
        ? communityMediaLink(avatarInput, requestingUserId)
        : undefined;
      if (link) updateData.avatarMedia = link;
      else if (!avatarInput) updateData.avatarMedia = { disconnect: true };
    }

    const coverInput = data.coverKey;
    if (coverInput !== undefined) {
      updateData.coverKey = coverInput || null;
      const link = coverInput
        ? communityMediaLink(coverInput, requestingUserId)
        : undefined;
      if (link) updateData.coverMedia = link;
      else if (!coverInput) updateData.coverMedia = { disconnect: true };
    }

    const screening = await this.screenCommunityText(
      changedFields(
        {
          name:
            typeof updateData.name === 'string' ? updateData.name : undefined,
          description:
            updateData.description === undefined
              ? undefined
              : typeof updateData.description === 'string'
                ? updateData.description
                : null,
        },
        community,
      ),
      requestingUserId,
    );

    let updated: Community;
    try {
      updated = await this.prisma.community.update({
        where: { id: communityId },
        data: updateData,
      });
    } catch (err) {
      if (avatarInput) {
        this.mediaCleanupService
          ?.discardFailedNewUpload(avatarInput, requestingUserId)
          .catch(() => {});
      }
      if (coverInput) {
        this.mediaCleanupService
          ?.discardFailedNewUpload(coverInput, requestingUserId)
          .catch(() => {});
      }
      throw err;
    }

    this.mediaCleanupService?.replaceEntityMedia({
      entityType: 'COMMUNITY_AVATAR',
      entityId: communityId,
      previous: community.avatarKey,
      next: updated.avatarKey,
      ownerId: requestingUserId,
      submitted: rawAvatarInput !== undefined,
    });

    this.mediaCleanupService?.replaceEntityMedia({
      entityType: 'COMMUNITY_COVER',
      entityId: communityId,
      previous: community.coverKey,
      next: updated.coverKey,
      ownerId: requestingUserId,
      submitted: coverInput !== undefined,
    });

    void this.domainEventService.emit('community.updated', {
      communityId,
      community: updated,
    });
    await this.invalidateCommunityCache(communityId);
    // Only images that actually changed are checked again.
    await this.settleCommunityScreening(
      communityId,
      requestingUserId,
      screening,
      {
        avatar:
          updated.avatarKey !== community.avatarKey ? updated.avatarKey : null,
        cover:
          updated.coverKey !== community.coverKey ? updated.coverKey : null,
      },
    );
    return updated;
  }

  /**
   * Tell a new moderator they have been promoted.
   *
   * Fire-and-forget: the role change has already committed, and a notification
   * failure must not surface to the owner as a failed promotion they retry.
   */
  private notifyModeratorPromotion(
    communityId: string,
    memberId: string,
    actorId: string,
  ): void {
    (async () => {
      const [actor, community] = await Promise.all([
        this.prisma.user.findUnique({
          where: { id: actorId },
          select: { id: true, username: true, displayName: true, avatar: true },
        }),
        this.prisma.community.findUnique({
          where: { id: communityId },
          select: { id: true, name: true, avatarKey: true },
        }),
      ]);

      const dto = this.notificationFactory.createModeratorPromotion(actor, {
        recipientId: memberId,
        communityId,
        communityName: community?.name ?? null,
        communityAvatar: community?.avatarKey ?? null,
      });
      if (dto) await this.notificationsService.createNotification(dto);
    })().catch((err) =>
      this.logger.warn('Failed to send moderator promotion notification', err),
    );
  }

  /**
   * The pending welcome notice for this viewer, or null.
   *
   * Returned with the community so opening it costs no extra round trip — the
   * modal has to appear on the next open, and a second request would let the
   * page paint first and pop the modal in afterwards.
   */
  async getModeratorNotice(communityId: string, userId: string) {
    if (!userId) return null;
    const member = await this.prisma.communityMember.findUnique({
      where: { userId_communityId: { userId, communityId } },
      select: {
        role: true,
        moderatorPromotedAt: true,
        moderatorNoticeAckedAt: true,
      },
    });
    return this.pendingModeratorNotice(member);
  }

  /**
   * Acknowledge the welcome notice. Idempotent — a double tap, or two tabs,
   * simply stamps a later time on an already-acknowledged notice.
   */
  async acknowledgeModeratorNotice(communityId: string, userId: string) {
    const member = await this.prisma.communityMember.findUnique({
      where: { userId_communityId: { userId, communityId } },
      select: { role: true },
    });
    if (!member) throw new NotFoundException('Member not found in community');

    await this.prisma.communityMember.update({
      where: { userId_communityId: { userId, communityId } },
      data: { moderatorNoticeAckedAt: new Date() },
    });
    return { success: true };
  }

  /**
   * Hands the community to another member. The previous owner stays on as a
   * moderator, so they keep moderation powers and can then leave if they want.
   *
   * Before this existed an owner could never leave (leaveCommunity refuses
   * them and tells them to transfer first) and the only way out was deleting
   * the community for everyone.
   *
   * Only the current `ownerId` may transfer — a stray OWNER member row is not
   * enough. The write is conditional on that ownerId, so two transfers racing
   * from the same owner cannot both succeed.
   */
  async transferOwnership(
    communityId: string,
    newOwnerId: string,
    requestingUserId: string,
  ): Promise<{ success: true; ownerId: string }> {
    if (newOwnerId === requestingUserId) {
      throw new BadRequestException('You already own this community');
    }

    const [community, target] = await Promise.all([
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: {
          ownerId: true,
          deletedAt: true,
          collegeId: true,
          isCampusCommunity: true,
          name: true,
        },
      }),
      this.prisma.communityMember.findUnique({
        where: { userId_communityId: { userId: newOwnerId, communityId } },
        select: {
          role: true,
          user: {
            select: {
              deletedAt: true,
              accountStatus: true,
              verificationStatus: true,
            },
          },
        },
      }),
    ]);
    if (!community || community.deletedAt) {
      throw new NotFoundException('Community not found');
    }
    if (community.ownerId !== requestingUserId) {
      throw new ForbiddenException(
        'Only the community owner can transfer ownership',
      );
    }
    if (!target || target.user.deletedAt) {
      throw new NotFoundException('Member not found in community');
    }
    if (target.user.accountStatus !== 'ACTIVE') {
      throw new BadRequestException(
        'This member cannot take over the community right now',
      );
    }
    // Owning a community is gated like creating one: a transfer must not be
    // a way to put an unverified account in charge.
    if (target.user.verificationStatus !== 'VERIFIED') {
      throw new BadRequestException(
        'Only a verified member can become the owner',
      );
    }
    // A campus community stays with someone who is still at that campus.
    if (community.isCampusCommunity && community.collegeId) {
      const targetCollegeId = await this.resolveCollegeId(newOwnerId);
      if (targetCollegeId !== community.collegeId) {
        throw new BadRequestException(
          'The new owner must have an active email from this college',
        );
      }
    }

    await this.prisma.$transaction(async (tx) => {
      const moved = await tx.community.updateMany({
        where: { id: communityId, ownerId: requestingUserId, deletedAt: null },
        data: { ownerId: newOwnerId },
      });
      if (moved.count === 0) {
        throw new ForbiddenException(
          'Only the community owner can transfer ownership',
        );
      }
      // Conditional, so a member who left a moment ago rolls the whole
      // transfer back with a clear answer instead of a database error.
      const promoted = await tx.communityMember.updateMany({
        where: { userId: newOwnerId, communityId },
        data: { role: 'OWNER' },
      });
      if (promoted.count === 0) {
        throw new NotFoundException('Member not found in community');
      }
      // The previous owner normally has a member row; `updateMany` keeps this
      // from failing for one created before rows were written for owners.
      await tx.communityMember.updateMany({
        where: { userId: requestingUserId, communityId },
        data: { role: 'MODERATOR' },
      });
    });

    await this.afterOwnershipTransferred({
      communityId,
      communityName: community.name,
      newOwnerId,
      previousOwnerId: requestingUserId,
      collegeId: community.collegeId ?? undefined,
    });
    return { success: true, ownerId: newOwnerId };
  }

  async updateMemberRole(
    communityId: string,
    memberId: string,
    newRole: 'MODERATOR' | 'MEMBER',
    requestingUserId: string,
  ) {
    // Re-checked here, not just in the DTO. This endpoint must never be able
    // to grant ownership: an OWNER row satisfies every owner check in this
    // service, so accepting it would hand over the community. The value was
    // previously cast with `as any` straight into the update.
    if (newRole !== 'MODERATOR' && newRole !== 'MEMBER') {
      throw new ForbiddenException('Role must be MODERATOR or MEMBER');
    }

    // The community, the caller's role and the target's row are all
    // independent reads; they were three sequential round trips.
    const [community, requesterMember, targetMember] = await Promise.all([
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: { ownerId: true },
      }),
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
      this.prisma.communityMember.findUnique({
        where: { userId_communityId: { userId: memberId, communityId } },
        select: { role: true },
      }),
    ]);
    if (!community) throw new NotFoundException('Community not found');

    const isOwner =
      community.ownerId === requestingUserId ||
      requesterMember?.role === 'OWNER';
    if (!isOwner) {
      throw new ForbiddenException(
        'Only the community owner can manage member roles',
      );
    }

    if (memberId === community.ownerId) {
      throw new ForbiddenException(
        'Cannot modify the role of the community owner',
      );
    }

    if (!targetMember)
      throw new NotFoundException('Member not found in community');

    // A promotion is only a promotion if the role actually changes, and that
    // has to be decided by the WRITE, not by the read above: two requests that
    // both read MEMBER would otherwise both promote, stamp the timestamp twice
    // and notify twice. The update only matches a row whose role differs, so
    // exactly one caller changes it (count 1); a repeat or retry changes
    // nothing (count 0) and so neither re-arms the welcome modal nor notifies.
    const changed = await this.prisma.communityMember.updateMany({
      where: {
        userId: memberId,
        communityId,
        role: { not: newRole },
      },
      data: {
        role: newRole,
        // Stamped at the moment of promotion. The welcome modal is pending
        // while this is newer than the acknowledgement, so a later demote +
        // re-promote correctly shows it again.
        ...(newRole === 'MODERATOR' ? { moderatorPromotedAt: new Date() } : {}),
      },
    });
    const isPromotion = newRole === 'MODERATOR' && changed.count > 0;

    const updated = await this.prisma.communityMember.findUnique({
      where: { userId_communityId: { userId: memberId, communityId } },
    });
    if (changed.count === 0) return updated;

    void this.domainEventService.emit('community.roleUpdated', {
      communityId,
      memberId,
      newRole,
    });
    await this.invalidateCommunityCache(communityId);

    // Told at the point of promotion, so it reaches them whether or not they
    // reopen the community. The in-community modal is the richer version of
    // the same news, not a replacement for it.
    if (isPromotion) {
      this.notifyModeratorPromotion(communityId, memberId, requestingUserId);

      // Pushed straight to the promoted member as well as written to their
      // notifications. If they have the community open right now, waiting for
      // them to close and reopen it before telling them they are a moderator
      // is a strange way to hand someone a job — and they are the likeliest
      // person to be looking at it, since the owner probably just told them.
      //
      // Targeted at them specifically rather than broadcast to the community
      // room: the welcome modal is theirs alone, and the room carries every
      // member. `community.roleUpdated` above still goes to the room for the
      // member-list refresh everyone needs.
      void this.domainEventService.emit(
        'community:moderator_promoted',
        { communityId },
        [memberId],
      );
    }

    return updated;
  }

  async removeMember(
    communityId: string,
    memberId: string,
    requestingUserId: string,
  ) {
    const [community, requester, memberToRemove] = await Promise.all([
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: { ownerId: true },
      }),
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
      this.prisma.communityMember.findUnique({
        where: { userId_communityId: { userId: memberId, communityId } },
        select: { role: true },
      }),
    ]);
    if (!community) throw new NotFoundException('Community not found');

    const isOwner =
      community.ownerId === requestingUserId || requester?.role === 'OWNER';
    const isMod = requester?.role === 'MODERATOR';

    // Asked against the capability table rather than the role name, so the
    // permission the owner was shown at promotion time is the permission
    // enforced here. See moderator-permissions.ts.
    if (!isOwner && !roleCan(requester?.role, 'REMOVE_MEMBERS')) {
      throw new ForbiddenException(
        'Only the owner or moderators can remove members',
      );
    }

    if (!memberToRemove) throw new NotFoundException('Member not found');

    if (memberId === community.ownerId || memberToRemove.role === 'OWNER') {
      throw new ForbiddenException('Cannot remove the community owner');
    }

    if (isMod && memberToRemove.role === 'MODERATOR') {
      throw new ForbiddenException('Moderators cannot remove other moderators');
    }

    let newCount = 0;
    await this.prisma.$transaction(async (tx) => {
      await tx.communityMember.delete({
        where: { userId_communityId: { userId: memberId, communityId } },
      });
      const updated = await tx.community.update({
        where: { id: communityId },
        data: { memberCount: { decrement: 1 } },
        select: { memberCount: true },
      });
      newCount = Math.max(0, updated.memberCount);
    });

    void this.domainEventService.emit('community.memberLeft', {
      communityId,
      userId: memberId,
      memberCount: newCount,
    });
    await this.invalidateCommunityCache(communityId);

    return { success: true };
  }

  async deleteCommunity(communityId: string, requestingUserId: string) {
    const [community, member] = await Promise.all([
      this.prisma.community.findUnique({
        where: { id: communityId },
        select: {
          ownerId: true,
          deletedAt: true,
          collegeId: true,
          avatarKey: true,
          coverKey: true,
        },
      }),
      this.prisma.communityMember.findUnique({
        where: {
          userId_communityId: { userId: requestingUserId, communityId },
        },
        select: { role: true },
      }),
    ]);

    if (!community || community.deletedAt) {
      throw new NotFoundException('COMMUNITY_NOT_FOUND');
    }

    const isOwner =
      community.ownerId === requestingUserId || member?.role === 'OWNER';

    if (!isOwner) {
      throw new ForbiddenException(
        'Only the community owner can delete this community',
      );
    }

    const now = new Date();

    // 1. Find all post IDs (and media keys) BEFORE the transaction so we have
    //    them for R2 cleanup after commit without doing extra I/O inside the tx.
    const communityPosts = await this.prisma.post.findMany({
      where: { communityId },
      select: { id: true },
    });
    const postIds = communityPosts.map((p) => p.id);

    // Collect media object keys for every post so we can delete R2 files after.
    const postMediaRows =
      postIds.length > 0
        ? await this.prisma.media.findMany({
            where: { postId: { in: postIds } },
            select: { objectKey: true },
          })
        : [];
    const postMediaKeys = postMediaRows.map((m) => m.objectKey);

    await this.prisma.$transaction(async (tx) => {
      // ✅ 1. Soft-delete the community record
      await tx.community.update({
        where: { id: communityId },
        data: { deletedAt: now, memberCount: 0 },
      });

      if (postIds.length > 0) {
        // ✅ 2. Soft-delete all community posts
        await tx.post.updateMany({
          where: { id: { in: postIds } },
          data: { deletedAt: now },
        });

        // ✅ 3. Fully scrub all comments on community posts — same behaviour
        //       as a direct comment deletion so no original text survives in DB.
        await tx.comment.updateMany({
          where: { postId: { in: postIds } },
          data: {
            deletedAt: now,
            isDeleted: true,
            text: '',
            mentions: Prisma.DbNull,
            likeCount: 0,
          },
        });

        // Collect comment IDs for CommentLike + comment Mention cleanup.
        const commentRows = await tx.comment.findMany({
          where: { postId: { in: postIds } },
          select: { id: true },
        });
        const commentIds = commentRows.map((c) => c.id);

        // ✅ 4. Clean up likes, bookmarks, shares, hashtags, mentions, poll
        //       votes, comment likes, and join requests for those posts.
        await tx.postLike.deleteMany({
          where: { postId: { in: postIds } },
        });

        await tx.postBookmark.deleteMany({
          where: { postId: { in: postIds } },
        });

        await tx.postShare.deleteMany({
          where: { postId: { in: postIds } },
        });

        await tx.postHashtag.deleteMany({
          where: { postId: { in: postIds } },
        });

        // Post-source mentions (sourceId = postId)
        await tx.mention.deleteMany({
          where: { sourceId: { in: postIds }, sourceType: 'POST' },
        });

        if (commentIds.length > 0) {
          // Comment-source mentions (sourceId = commentId)
          await tx.mention.deleteMany({
            where: { sourceId: { in: commentIds }, sourceType: 'COMMENT' },
          });
          // CommentLike rows
          await tx.commentLike.deleteMany({
            where: { commentId: { in: commentIds } },
          });
        }

        await tx.pollVote.deleteMany({
          where: { postId: { in: postIds } },
        });

        await tx.pollOption.deleteMany({
          where: { postId: { in: postIds } },
        });

        // Remove post Media rows — R2 files deleted after transaction commits.
        if (postMediaKeys.length > 0) {
          await tx.media.deleteMany({
            where: { objectKey: { in: postMediaKeys } },
          });
        }

        // ✅ 5. Clean up notifications related to these posts
        await tx.notification.deleteMany({
          where: { entityId: { in: postIds } },
        });
      }

      // ✅ 6. Resolve reports related to community or its posts
      await tx.report.updateMany({
        where: {
          targetId: { in: [communityId, ...postIds] },
        },
        data: { status: 'RESOLVED', actionTaken: 'Community deleted' },
      });

      // ✅ 7. Remove all community membership records
      await tx.communityMember.deleteMany({
        where: { communityId },
      });

      // ✅ 8. Remove all community join requests
      await tx.communityJoinRequest.deleteMany({
        where: { communityId },
      });
    });

    // ✅ 9. Queue physical R2 objects for durable deletion AFTER commit.
    const mediaKeysToClean = [
      community.avatarKey,
      community.coverKey,
      ...postMediaKeys,
    ].filter(Boolean) as string[];

    if (mediaKeysToClean.length > 0 && this.mediaCleanupService) {
      void this.mediaCleanupService.queueMediaDeletion(mediaKeysToClean);
    }

    // ✅ 10. Invalidate all relevant Redis & local memory caches
    await this.invalidateCommunityCache(
      communityId,
      community.collegeId ?? undefined,
    );

    /**
     * One targeted delete, where there used to be two full keyspace scans.
     *
     * This block ran `KEYS 'posts:*'` and `KEYS 'feed:*'`. `KEYS` is
     * O(total keyspace) and Redis is single-threaded, so each call stalls every
     * other client for its duration — and this deployment shares Redis with the
     * session store and the job queues, so the blast radius was the whole app,
     * not this cache.
     *
     * Both patterns were also dead: no code path in this repository writes or
     * reads a `posts:*` or `feed:*` key, so the scans walked the entire
     * keyspace to build a list that was always empty. `community-posts:<id>` is
     * the only key the block ever actually named, so that is all that is
     * deleted now. It is unconditional and O(1); `DEL` on a missing key is a
     * no-op, which is cheaper than any scan that could discover its absence.
     */
    const redis = this.redisService.getClient();
    if (redis) {
      try {
        await redis.del(`community-posts:${communityId}`);
      } catch (err) {
        this.logger.warn(
          `Failed clearing Redis post keys for community ${communityId}: ${errorMessage(err)}`,
        );
      }
    }

    // ✅ 11. Emit real-time domain event so WebSockets notify all clients immediately
    void this.domainEventService.emit('community.deleted', {
      communityId,
      deletedAt: now.toISOString(),
    });

    return { success: true, communityId };
  }

  /**
   * Gracefully handles communities owned by a deleting user.
   * If other members exist: reassigns ownership to the oldest moderator/member.
   * If user was sole member: soft-deletes the community and its resources.
   * Runs as part of the user deletion database transaction.
   */
  async reassignOrDeleteForUser(
    userId: string,
    tx: Prisma.TransactionClient,
    now = new Date(),
  ): Promise<{ mediaKeysToClean: string[] }> {
    const mediaKeysToClean: string[] = [];

    const ownedCommunities = await tx.community.findMany({
      where: { ownerId: userId, deletedAt: null },
      select: { id: true, name: true, avatarKey: true, coverKey: true },
    });

    for (const comm of ownedCommunities) {
      // Find candidate successors, prioritizing MODERATOR first, then oldest MEMBER.
      const candidates = await tx.communityMember.findMany({
        where: { communityId: comm.id, userId: { not: userId } },
        orderBy: [{ role: 'asc' }, { joinedAt: 'asc' }],
        select: { userId: true, role: true },
        take: 1,
      });

      if (candidates.length > 0) {
        const successor = candidates[0];
        // Transfer ownership
        await tx.community.update({
          where: { id: comm.id },
          data: { ownerId: successor.userId },
        });
        await tx.communityMember.update({
          where: {
            userId_communityId: {
              userId: successor.userId,
              communityId: comm.id,
            },
          },
          data: { role: 'OWNER' },
        });
        this.logger.log(
          `Transferred ownership of community ${comm.id} (${comm.name}) from ${userId} to ${successor.userId}`,
        );
      } else {
        // No other members: soft-delete the empty community and its posts
        await tx.community.update({
          where: { id: comm.id },
          data: { deletedAt: now, memberCount: 0, ownerId: null },
        });

        // Find community posts to clean
        const postRows = await tx.post.findMany({
          where: { communityId: comm.id },
          select: { id: true },
        });
        const postIds = postRows.map((p) => p.id);

        if (postIds.length > 0) {
          await tx.post.updateMany({
            where: { id: { in: postIds } },
            data: { deletedAt: now },
          });
          await tx.comment.updateMany({
            where: { postId: { in: postIds } },
            data: {
              deletedAt: now,
              isDeleted: true,
              text: '',
              mentions: Prisma.DbNull,
              likeCount: 0,
            },
          });
          await tx.postLike.deleteMany({ where: { postId: { in: postIds } } });
          await tx.postBookmark.deleteMany({
            where: { postId: { in: postIds } },
          });
          await tx.postShare.deleteMany({ where: { postId: { in: postIds } } });
          await tx.postHashtag.deleteMany({
            where: { postId: { in: postIds } },
          });
          await tx.mention.deleteMany({
            where: { sourceId: { in: postIds }, sourceType: 'POST' },
          });
          await tx.pollVote.deleteMany({ where: { postId: { in: postIds } } });
          await tx.pollOption.deleteMany({
            where: { postId: { in: postIds } },
          });
          await tx.notification.deleteMany({
            where: { entityId: { in: postIds } },
          });

          const commPostMedia = await tx.media.findMany({
            where: { postId: { in: postIds } },
            select: { objectKey: true },
          });
          commPostMedia.forEach((m) => mediaKeysToClean.push(m.objectKey));
        }

        if (comm.avatarKey) mediaKeysToClean.push(comm.avatarKey);
        if (comm.coverKey) mediaKeysToClean.push(comm.coverKey);

        await tx.communityJoinRequest.deleteMany({
          where: { communityId: comm.id },
        });
        await tx.communityMember.deleteMany({
          where: { communityId: comm.id },
        });
      }
    }

    return { mediaKeysToClean };
  }
}
