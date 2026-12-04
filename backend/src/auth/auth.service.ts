import {
  Injectable,
  OnModuleInit,
  OnModuleDestroy,
  UnauthorizedException,
  ForbiddenException,
  ConflictException,
  InternalServerErrorException,
  BadRequestException,
  Logger,
  Optional,
} from '@nestjs/common';
import { config } from '../config';
import { PrismaService } from '../prisma/prisma.service';
import { resolveSignInEligibility } from './sign-in-eligibility';
import {
  isReservedUsername,
  RESERVED_USERNAME_MESSAGE,
} from '../common/users/reserved-usernames';
import { isConfessionHandle } from '../common/users/confession-handle';
import { SupabaseService } from '../supabase/supabase.service';
import { DefaultAssetsService } from '../uploads/default-assets.service';
import { DomainValidatorService } from '../common/services/domain-validator.service';
import { RedisService } from '../redis/redis.service';
import { LruCache } from '../common/utils/lru-cache.util';
import { validateBirthday } from '../common/utils/birthday-validation.util';
import { errorMessage } from '../common/utils/error.util';
import {
  checkEmailFormat,
  EmailFormat,
  normalizeEmail,
} from '../common/validation/email-format.util';
import type { AuthenticatedUser } from '../common/types/authenticated-request';
import { randomInt } from 'crypto';
import { Gender, NotificationType } from '@prisma/client';
import {
  isAuthRetryableFetchError,
  type SupabaseClient,
} from '@supabase/supabase-js';
import {
  presentAffiliation,
  profileCompletion,
  isProfilePromptSnoozed,
  type ProfilePromptSnooze,
} from '../common/campus/campus-affiliation.util';
import { deriveBatchYearForStorage } from '../common/student-year/batch-year.util';
import { LegalConsentService } from '../common/legal/legal-consent.service';
import { stripTags } from '../common/utils/strip-tags.util';

/**
 * Bounded LRU cache for auth sync results.
 * Max 10,000 entries (≈ 10K concurrent active users). 60-second TTL per entry.
 * Automatically evicts the least-recently-used entry when the cap is reached,
 * preventing unbounded memory growth that the previous plain Map caused.
 */
const syncCache = new LruCache<
  string,
  { data: SyncedProfile; timestamp: number }
>(10000, 60000);

/** Cross-instance cache-invalidation channel. Mirrors the block cache's. */
export const AUTH_SYNC_INVALIDATE_CHANNEL = 'meetifyy:auth_sync_invalidate';

/**
 * Publishes an invalidation to the other replicas. Installed by AuthService on
 * init, when Redis is available; null otherwise.
 *
 * A module-level hook rather than a parameter because `clearAuthSyncCache` is
 * called from four services that have no business knowing whether this cache
 * is replicated. They ask for the entry to be dropped; how far that reaches is
 * this module's problem.
 */
let syncCachePublisher: ((userId?: string) => void) | null = null;

/**
 * Guards the pub/sub wiring, which belongs to the module-level cache rather
 * than to any one service instance. Nest may construct AuthService more than
 * once across modules, and each construction would otherwise add another
 * 'message' handler to the shared subscriber connection — every one of them
 * doing identical work on the same Map.
 */
let syncCacheSubscribed = false;

export function setAuthSyncCachePublisher(
  publisher: ((userId?: string) => void) | null,
) {
  syncCachePublisher = publisher;
}

/**
 * Drop the entry in THIS process only.
 *
 * The pub/sub subscriber uses this rather than `clearAuthSyncCache` — handling
 * a remote invalidation by publishing another one would have every replica
 * echoing every other replica forever.
 */
export function clearAuthSyncCacheLocal(userId?: string) {
  if (userId) {
    syncCache.delete(userId);
  } else {
    syncCache.clear();
  }
}

/**
 * Drop a user's cached auth bootstrap everywhere.
 *
 * The cache is in-process, so on a multi-replica deployment clearing it
 * locally is only a third of the job: a follow handled by replica A left
 * replicas B and C serving a `followingList` from before the write for up to
 * the full 60-second TTL. The client overwrites `currentUser.followingList`
 * with whatever `/api/auth/sync` answers, so whether a just-followed account
 * reverted came down to which replica the next sync happened to land on.
 *
 * Local first, then the broadcast — so the caller's own request is correct
 * even if Redis is down, and the TTL remains the backstop for a dropped
 * message.
 */
export function clearAuthSyncCache(userId?: string) {
  clearAuthSyncCacheLocal(userId);
  syncCachePublisher?.(userId);
}

/**
 * One row of the profile bootstrap query below.
 *
 * `$queryRaw` is untyped by construction, so this restates the SELECT's column
 * list. It is the shape the whole sync path reads from — the aliases
 * (`college_id`, `settings_id`) and the JSON_AGG arrays included — and keeping
 * it next to the query is what makes a column rename show up as a type error
 * rather than as `undefined` at runtime.
 */
export interface ProfileSettings {
  id: string;
  userId: string;
  emailNotifs: boolean | null;
  pushNotifs: boolean | null;
  privateProfile: boolean | null;
  showOnlineStatus: boolean | null;
  showLastSeen: boolean | null;
  whoCanSeeOnline: string | null;
  whoCanSeeLastSeen: string | null;
  readReceipts: boolean | null;
  whoCanAddToGroups: string | null;
  whoCanInviteToActivities: string | null;
  whoCanMention: string | null;
}

interface ProfileRow {
  id: string;
  username: string | null;
  displayName: string | null;
  email: string | null;
  bio: string | null;
  course: string | null;
  branch: string | null;
  passingYear: number | null;
  batchYear: number | null;
  location: string | null;
  createdAt: Date;
  updatedAt: Date;
  avatar: string | null;
  avatarMediaId: string | null;
  collegeEmail: string | null;
  collegeId: string | null;
  cover: string | null;
  coverMediaId: string | null;
  verificationStatus: string | null;
  birthday: Date | null;
  profileCompleted: boolean | null;
  accountStatus: string | null;
  deletedAt: Date | null;
  role: string | null;
  canPost: boolean | null;
  canMessage: boolean | null;
  canActivity: boolean | null;
  isCampusRep: boolean | null;
  gender: string | null;
  profilePromptLaterAt: Date | null;
  profilePromptLaterSessionId: string | null;
  // The verified college email, LEFT JOINed; all null without one.
  aff_college_id: string | null;
  aff_email: string | null;
  aff_email_normalized: string | null;
  aff_method: string | null;
  aff_verified_at: Date | null;
  aff_revoked_at: Date | null;
  aff_college_name: string | null;
  aff_college_logo_key: string | null;
  aff_college_is_active: boolean | null;
  aff_college_status: string | null;
  aff_college_deleted_at: Date | null;
  college_id: string | null;
  college_name: string | null;
  settings_id: string | null;
  emailNotifs: boolean | null;
  pushNotifs: boolean | null;
  privateProfile: boolean | null;
  showOnlineStatus: boolean | null;
  showLastSeen: boolean | null;
  whoCanSeeOnline: string | null;
  whoCanSeeLastSeen: string | null;
  readReceipts: boolean | null;
  whoCanAddToGroups: string | null;
  whoCanInviteToActivities: string | null;
  whoCanMention: string | null;
  followingList: string[] | null;
  followersCount: number | null;
  followingCount: number | null;
  activityBookmarkIds: string[] | null;
  unreadNotifCount: number | null;
}

/** The `campusAffiliation` of a profile row, from its joined columns. */
function affiliationFromRow(row: ProfileRow) {
  if (!row.aff_college_id || !row.aff_email || !row.aff_verified_at) {
    return null;
  }
  return presentAffiliation({
    collegeId: row.aff_college_id,
    email: row.aff_email,
    method: row.aff_method ?? '',
    verifiedAt: row.aff_verified_at,
    revokedAt: row.aff_revoked_at ?? null,
    college: {
      name: row.aff_college_name ?? '',
      logoKey: row.aff_college_logo_key ?? null,
      isActive: row.aff_college_is_active ?? false,
      status: row.aff_college_status ?? '',
      deletedAt: row.aff_college_deleted_at ?? null,
    },
  });
}

/** A gender value from identity-provider metadata, if it is a real one. */
function metaGender(value: unknown): Gender | null {
  return typeof value === 'string' &&
    (Object.values(Gender) as string[]).includes(value)
    ? (value as Gender)
    : null;
}

/**
 * The profile `syncProfile` returns for an account that already has a row.
 * Built from the single raw query, so the shape is fixed here rather than by
 * whatever Prisma would return.
 */
function buildExistingProfile(
  row: ProfileRow,
  college: { id: string; name: string | null } | null,
  settings: ProfileSettings | null,
) {
  return {
    id: row.id,
    username: row.username,
    displayName: row.displayName,
    email: row.email,
    bio: row.bio,
    course: row.course,
    branch: row.branch,
    passingYear: row.passingYear,
    // The viewer's OWN batch (profile data only).
    batchYear: row.batchYear ?? null,
    // First-year isolation has been removed. Kept, always `false`, because
    // installed apps ship a frozen frontend that reads this marker; `false`
    // on every account means every pair is "compatible" to an old client.
    isFirstYearStudent: false,
    location: row.location,
    createdAt: row.createdAt,
    updatedAt: row.updatedAt,
    avatar: row.avatar,
    avatarMediaId: row.avatarMediaId,
    collegeEmail: row.collegeEmail,
    collegeId: row.college_id,
    cover: row.cover,
    coverMediaId: row.coverMediaId,
    verificationStatus: row.verificationStatus,
    birthday: row.birthday,
    profileCompleted: row.profileCompleted,
    accountStatus: row.accountStatus,
    role: row.role,
    canPost: row.canPost,
    canMessage: row.canMessage,
    canActivity: row.canActivity,
    isCampusRep: row.isCampusRep,
    gender: row.gender ?? null,
    // Null without a verified college email. See docs/FEATURES_AND_FLOWS.md.
    campusAffiliation: affiliationFromRow(row),
    profileCompletion: profileCompletion({
      email: row.email,
      gender: row.gender,
      affiliationEmailNormalized: row.aff_email_normalized ?? null,
    }),
    college,
    settings,
    followingList: row.followingList || [],
    // Counted, not listed (ID-16). The list of every follower's username grew
    // with the account (170 KB at 10,000 followers) on every session start,
    // and was only ever read for its length. Kept as an empty array because
    // installed builds read `followersList?.length` as the last fallback in
    // the header until their own profile loads.
    followersList: [] as string[],
    followersCount: Number(row.followersCount ?? 0),
    followingCount: Number(row.followingCount ?? 0),
    meta: {
      // Nothing has read this since 2026-09-20; builds before that fetched
      // 50 bookmarks when it was missing, so it stays, empty (ID-16).
      postBookmarkIds: [] as string[],
      activityBookmarkIds: row.activityBookmarkIds || [],
      unreadNotifCount: Number(row.unreadNotifCount || 0),
    },
  };
}

/** What `syncProfile` returns, for a new account and an existing one alike. */
export type SyncedProfile = ReturnType<typeof buildExistingProfile>;

/**
 * The stored "Later" press behind each cached profile.
 *
 * Kept beside the profile rather than in it: the profile object is the
 * response body, and a session id has no business in it. Keyed by the object
 * itself so a cached profile and its snooze can never drift apart, and an
 * evicted profile takes its entry with it.
 */
const profileSnoozes = new WeakMap<SyncedProfile, ProfilePromptSnooze>();

/**
 * The cached profile is shared by every session of the account for 60s, but
 * `promptSnoozed` depends on which session is asking. The cached copy always
 * carries `false`; this returns a per-caller copy with the real answer. With
 * no session id (a caller that cannot name one) the answer is `false`, which
 * can only make the prompt show again, never hide it wrongly.
 */
function forSession(
  profile: SyncedProfile,
  sessionId: string | null | undefined,
): SyncedProfile {
  const snoozed = isProfilePromptSnoozed(
    profileSnoozes.get(profile),
    sessionId,
  );
  if (!snoozed) return profile;
  return {
    ...profile,
    profileCompletion: { ...profile.profileCompletion, promptSnoozed: true },
  };
}

/** The fields of an AuthenticatedUser that `syncProfile` reads. */
export type SyncIdentity = Pick<AuthenticatedUser, 'id'> &
  Partial<
    Pick<
      AuthenticatedUser,
      'email' | 'user_metadata' | 'email_confirmed_at' | 'confirmed_at'
    >
  >;

/**
 * `user_metadata` is arbitrary JSON supplied by the identity provider, so a
 * value read from it is only usable once it has actually been checked to be a
 * non-empty string. Several of these flowed straight into the database — and
 * `birthday` into validateBirthday — without that check.
 */
function metaString(value: unknown): string | null {
  return typeof value === 'string' && value.trim().length > 0 ? value : null;
}

/**
 * The identity provider could not be reached or answered with a server error.
 * Distinct from a refusal: nothing is known about the token's validity.
 */
/** The handle assigned when no usable one exists: `user_` + 8 hex characters. */
const FALLBACK_HANDLE = /^user_[0-9a-f]{8}$/i;

export class ProviderRefreshUnavailableError extends Error {
  constructor() {
    super('The identity provider is temporarily unavailable.');
    this.name = 'ProviderRefreshUnavailableError';
  }
}

/**
 * Whether a Supabase auth error says "try again" rather than "no".
 *
 * Retryable fetch errors, errors carrying no HTTP status at all (the request
 * never completed), 5xx and 429 are transient. Every other 4xx — a revoked,
 * reused or malformed refresh token — is a definitive rejection.
 */
export function isTransientProviderError(error: unknown): boolean {
  if (isAuthRetryableFetchError(error)) return true;
  const status =
    typeof error === 'object' && error !== null && 'status' in error
      ? (error as { status?: unknown }).status
      : undefined;
  if (typeof status !== 'number' || status === 0) return true;
  return status >= 500 || status === 429;
}

/** How long after its code is confirmed a sign-up may still set its password. */
const SIGN_UP_HANDOVER_MS = 10 * 60 * 1000;

@Injectable()
export class AuthService implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(AuthService.name);
  // syncCache is the module-level bounded LruCache — not a per-instance field.
  private syncCache = syncCache;
  /** Coalesces concurrent syncProfile calls for the same user into one DB round-trip. */
  private syncInflight = new Map<string, Promise<SyncedProfile>>();

  clearSyncCache(userId?: string) {
    clearAuthSyncCache(userId);
  }

  /**
   * Wire the sync cache into Redis pub/sub so an invalidation on any replica
   * reaches all of them.
   *
   * Both halves are optional by design: with no Redis the cache degrades to
   * exactly what it was before — process-local, bounded by its 60s TTL — and
   * nothing here throws. Same guarantee, and the same channel-filtering
   * shape, as BlocksService.
   */
  onModuleInit() {
    if (syncCacheSubscribed) return;

    const pubClient = this.redisService?.getPubClient();
    if (pubClient) {
      setAuthSyncCachePublisher((userId?: string) => {
        // Fire-and-forget: the local entry is already gone, and a failed
        // broadcast must never fail the write that triggered it.
        pubClient
          .publish(
            AUTH_SYNC_INVALIDATE_CHANNEL,
            JSON.stringify({ userId: userId ?? null }),
          )
          .catch(() => {
            /* TTL remains the backstop */
          });
      });
    }

    const subClient = this.redisService?.getSubClient();
    if (!subClient) return;

    void subClient.subscribe(AUTH_SYNC_INVALIDATE_CHANNEL, () => {
      // Subscribe errors are non-fatal: the TTL still bounds staleness.
    });
    subClient.on('message', (channel: string, message: string) => {
      if (channel !== AUTH_SYNC_INVALIDATE_CHANNEL) return;
      try {
        const payload = JSON.parse(message) as { userId?: string | null };
        // Local-only — see clearAuthSyncCacheLocal.
        clearAuthSyncCacheLocal(payload?.userId ?? undefined);
      } catch {
        // Malformed payload — ignore.
      }
    });

    syncCacheSubscribed = true;
  }

  /**
   * The publisher holds a Redis client, and the client is closed when the
   * module tears down. Leaving the hook installed would let a later
   * invalidation publish through a dead connection.
   */
  onModuleDestroy() {
    setAuthSyncCachePublisher(null);
    syncCacheSubscribed = false;
  }

  constructor(
    private readonly prisma: PrismaService,
    private readonly supabaseService: SupabaseService,
    private readonly domainValidatorService: DomainValidatorService,
    private readonly defaultAssets: DefaultAssetsService,
    // Records what a new account agreed to at signup. Account creation is the
    // only moment that agreement happens, and it is the only place that can
    // write it down.
    private readonly legalConsent: LegalConsentService,
    @Optional() private readonly redisService?: RedisService,
  ) {}

  /**
   * `sessionId` is the caller's current session (web cookie `mf_sid`, or the
   * app's `x-session-id`). It only decides `profileCompletion.promptSnoozed`.
   * Omit it where the session is new or unknown (login, signup handover, a
   * background read): the answer is then `false`.
   */
  async syncProfile(
    user: SyncIdentity,
    sessionId?: string | null,
  ): Promise<SyncedProfile> {
    return forSession(await this.syncProfileShared(user), sessionId);
  }

  private async syncProfileShared(user: SyncIdentity): Promise<SyncedProfile> {
    if (!this.supabaseService.isConfigured) {
      throw new UnauthorizedException('Supabase is not configured');
    }

    // LruCache.get() already enforces the 60s TTL internally — returns undefined if stale.
    const cached = this.syncCache.get(user.id);
    if (cached) {
      return cached.data;
    }

    // If another request for this user is already in-flight, wait for it instead of querying DB again.
    const existing = this.syncInflight.get(user.id);
    if (existing) return existing;

    const promise = this._doSyncProfile(user).finally(() => {
      this.syncInflight.delete(user.id);
    });
    this.syncInflight.set(user.id, promise);
    return promise;
  }

  private async _doSyncProfile(user: SyncIdentity): Promise<SyncedProfile> {
    const existing = await this.queryProfileRow(user.id);
    if (existing) return this.existingAccountProfile(existing, user);
    return this.createAccountProfile(user);
  }

  /** The one-query profile row for a user, or undefined if none exists. */
  private async queryProfileRow(
    userId: string,
  ): Promise<ProfileRow | undefined> {
    const rows = await this.prisma.$queryRaw<ProfileRow[]>`
      SELECT 
        u."id",
        u."username",
        u."displayName",
        u."email",
        u."bio",
        u."course",
        u."branch",
        u."passingYear",
        u."batchYear",
        u."location",
        u."createdAt",
        u."updatedAt",
        u."avatar",
        u."avatarMediaId",
        u."collegeEmail",
        u."collegeId",
        u."cover",
        u."coverMediaId",
        u."verificationStatus",
        u."birthday",
        u."profileCompleted",
        u."accountStatus",
        u."deletedAt",
        u."role",
        u."canPost",
        u."canMessage",
        u."canActivity",
        u."isCampusRep",
        u."gender",
        u."profilePromptLaterAt",
        u."profilePromptLaterSessionId",
        ca."collegeId" AS "aff_college_id",
        ca."email" AS "aff_email",
        ca."emailNormalized" AS "aff_email_normalized",
        ca."method" AS "aff_method",
        ca."verifiedAt" AS "aff_verified_at",
        ca."revokedAt" AS "aff_revoked_at",
        cac."name" AS "aff_college_name",
        cac."logoKey" AS "aff_college_logo_key",
        cac."isActive" AS "aff_college_is_active",
        cac."status" AS "aff_college_status",
        cac."deletedAt" AS "aff_college_deleted_at",
        c."id" AS "college_id",
        c."name" AS "college_name",
        s."id" AS "settings_id",
        s."emailNotifs",
        s."pushNotifs",
        s."privateProfile",
        s."showOnlineStatus",
        s."showLastSeen",
        s."whoCanSeeOnline",
        s."whoCanSeeLastSeen",
        s."readReceipts",
        s."whoCanAddToGroups",
        s."whoCanInviteToActivities",
        s."whoCanMention",
        COALESCE(
          (SELECT JSON_AGG(u_fol."username") 
           FROM "Follow" f 
           JOIN "User" u_fol ON f."followingId" = u_fol."id" 
           WHERE f."followerId" = u."id"),
          '[]'::json
        ) AS "followingList",
        -- Counted by the same rules as the profile page's own counts
        -- (UsersService.getProfile): active, not deleted, no block either way.
        (SELECT COUNT(*)::int
         FROM "Follow" f
         JOIN "User" fu ON fu."id" = f."followerId"
         WHERE f."followingId" = u."id"
           AND fu."deletedAt" IS NULL
           AND fu."accountStatus" = 'ACTIVE'
           AND NOT EXISTS (
             SELECT 1 FROM "Block" b
             WHERE (b."blockerId" = u."id" AND b."blockedId" = fu."id")
                OR (b."blockerId" = fu."id" AND b."blockedId" = u."id")
           )
        ) AS "followersCount",
        (SELECT COUNT(*)::int
         FROM "Follow" f
         JOIN "User" fu ON fu."id" = f."followingId"
         WHERE f."followerId" = u."id"
           AND fu."deletedAt" IS NULL
           AND fu."accountStatus" = 'ACTIVE'
           AND NOT EXISTS (
             SELECT 1 FROM "Block" b
             WHERE (b."blockerId" = u."id" AND b."blockedId" = fu."id")
                OR (b."blockerId" = fu."id" AND b."blockedId" = u."id")
           )
        ) AS "followingCount",
        COALESCE(
          (SELECT JSON_AGG(ab."activityId") 
           FROM "ActivityBookmark" ab 
           WHERE ab."userId" = u."id"),
          '[]'::json
        ) AS "activityBookmarkIds",
        (SELECT COUNT(*)::int 
         FROM "Notification" n 
         WHERE n."recipientId" = u."id" AND n."readAt" IS NULL AND n."deletedAt" IS NULL AND n."type" != 'MESSAGE'::"NotificationType"
           -- Mirrors NotificationsService.AVAILABLE_ACTOR. This count feeds the
           -- bell badge, and the list it is counting excludes notifications
           -- whose actor has deleted their account — so without the same clause
           -- the badge shows a number the list can never clear.
           AND (n."actorId" IS NULL OR EXISTS (
             SELECT 1 FROM "User" au WHERE au."id" = n."actorId" AND au."deletedAt" IS NULL
           ))) AS "unreadNotifCount"
      FROM "User" u
      LEFT JOIN "College" c ON u."collegeId" = c."id"
      LEFT JOIN "UserSettings" s ON s."userId" = u."id"
      LEFT JOIN "CollegeAffiliation" ca ON ca."userId" = u."id"
      LEFT JOIN "College" cac ON cac."id" = ca."collegeId"
      WHERE u."id" = ${userId}
      LIMIT 1;
    `;
    return rows?.[0];
  }

  /**
   * The profile of an account that has a row, after the per-sign-in checks
   * and repairs. Every sync response is built here, including the first one
   * after an account is created.
   */
  private async existingAccountProfile(
    row: ProfileRow,
    user: SyncIdentity,
  ): Promise<SyncedProfile> {
    // A permanently deleted account is gone and stays gone. An account
    // inside its 30-day window is NOT: `deletedAt` is stamped the moment
    // deletion is requested (that is what hides it from everyone else), so
    // the plain `row.deletedAt` test used to lock the owner out of the only
    // screen that can undo it. Sign-in is deliberately allowed for
    // PENDING_DELETION; `JwtGuard` then refuses every route except the
    // recovery flow, so the session that comes back can do nothing else.
    const eligibility = resolveSignInEligibility(row);
    if (!eligibility.allowed) {
      if (eligibility.reason === 'BANNED') {
        // A ban is terminal and not appealable through the app.
        throw new ForbiddenException('Account has been banned');
      }
      throw new UnauthorizedException('Account has been deleted');
    }
    // A suspension deliberately does NOT block sign-in. The account needs a
    // working session to be told what happened and to request a review; every
    // route other than that flow is refused by JwtGuard, so letting the
    // session exist does not let a suspended user use the product.
    // `accountStatus` travels in the payload below, which is what the client
    // keys the suspension screen off.

    // No college is derived from the sign-in address any more: campus
    // membership comes only from a verified college email (CollegeAffiliation),
    // whose service maintains `collegeId` on the row. See
    // docs/FEATURES_AND_FLOWS.md.

    const settings: ProfileSettings | null = row.settings_id
      ? {
          id: row.settings_id,
          userId: row.id,
          emailNotifs: row.emailNotifs,
          pushNotifs: row.pushNotifs,
          privateProfile: row.privateProfile,
          showOnlineStatus: row.showOnlineStatus,
          showLastSeen: row.showLastSeen,
          whoCanSeeOnline: row.whoCanSeeOnline,
          whoCanSeeLastSeen: row.whoCanSeeLastSeen,
          readReceipts: row.readReceipts,
          whoCanAddToGroups: row.whoCanAddToGroups,
          whoCanInviteToActivities: row.whoCanInviteToActivities,
          whoCanMention: row.whoCanMention,
        }
      : null;

    const college = row.college_id
      ? { id: row.college_id, name: row.college_name }
      : null;

    // Auto-heal `batchYear` from the verified institutional address.
    //
    // Sign-in is the right place for this: the column is only ever a cache
    // of `extractBatchYearFromEmail(email)`, and this is the one path that
    // runs for every account, holds the address, and is already touching the
    // row. It covers accounts created before the backfill, accounts whose
    // address an admin corrected, and any row the backfill's SQL and the
    // TypeScript parser would disagree about -- the parser wins.
    //
    // Fire-and-forget, and only when the value actually differs, so the
    // normal login pays nothing.
    // Only from the verified college address. Without one the stored value
    // is left alone: a personal sign-in address says nothing about a batch.
    const derivedBatchYear = row.aff_email
      ? deriveBatchYearForStorage(row.aff_email)
      : (row.batchYear ?? null);
    if (derivedBatchYear !== (row.batchYear ?? null)) {
      row.batchYear = derivedBatchYear;
      this.prisma.user
        .update({
          where: { id: row.id },
          data: { batchYear: derivedBatchYear },
        })
        .catch((err) =>
          this.logger.error(`Failed to heal batchYear: ${errorMessage(err)}`),
        );
    }

    // Auto-heal legacy / fallback usernames or displayNames starting with user_
    // Only the exact fallback shape (`user_` + 8 hex of the id). A chosen
    // handle that merely starts with `user_` (e.g. `user_manager`) is the
    // user's own and must not be overwritten.
    const isRandomUsername =
      typeof row.username === 'string' && FALLBACK_HANDLE.test(row.username);
    const isRandomDisplayName =
      typeof row.displayName === 'string' &&
      FALLBACK_HANDLE.test(row.displayName);

    if (isRandomUsername || isRandomDisplayName) {
      try {
        let meta = user.user_metadata || {};
        const {
          data: { user: adminUser },
        } = await this.supabaseService.client.auth.admin
          .getUserById(user.id)
          .catch(() => ({ data: { user: null } }));
        if (adminUser?.user_metadata) {
          meta = { ...adminUser.user_metadata, ...meta };
        }

        let healUsername = row.username;
        let healDisplayName = row.displayName;

        if (isRandomUsername) {
          const candidate =
            metaString(meta.username) ||
            (row.email && !row.email.endsWith('@meetifyy.user')
              ? row.email.split('@')[0]
              : null) ||
            (row.collegeEmail ? row.collegeEmail.split('@')[0] : null) ||
            (user.email && !user.email.endsWith('@meetifyy.user')
              ? user.email.split('@')[0]
              : null);

          if (candidate) {
            let clean = candidate
              .trim()
              .toLowerCase()
              .replace(/[^a-z0-9_.]/g, '_');
            if (
              clean.length >= 3 &&
              !isReservedUsername(clean) &&
              !(await isConfessionHandle(this.prisma, clean.slice(0, 30)))
            ) {
              clean = clean.slice(0, 30);
              const existing = await this.prisma.user.findUnique({
                where: { username: clean },
              });
              if (!existing || existing.id === row.id) {
                healUsername = clean;
              }
            }
          }
        }

        if (isRandomDisplayName || healDisplayName === row.username) {
          const rawTargetName =
            metaString(meta.displayName) ||
            (metaString(meta.firstName)
              ? `${metaString(meta.firstName)} ${metaString(meta.lastName) ?? ''}`.trim()
              : null) ||
            (healUsername && !healUsername.startsWith('user_')
              ? healUsername
              : null) ||
            (row.email && !row.email.endsWith('@meetifyy.user')
              ? row.email.split('@')[0]
              : null);

          if (rawTargetName && !rawTargetName.startsWith('user_')) {
            healDisplayName = rawTargetName
              .replace(/[._]/g, ' ')
              .split(' ')
              .map((w: string) => w.charAt(0).toUpperCase() + w.slice(1))
              .join(' ')
              .slice(0, 30);
          }
        }

        if (
          healUsername !== row.username ||
          healDisplayName !== row.displayName
        ) {
          await this.prisma.user.update({
            where: { id: row.id },
            data: {
              ...(healUsername !== null ? { username: healUsername } : {}),
              ...(healDisplayName !== null
                ? { displayName: healDisplayName }
                : {}),
            },
          });
          row.username = healUsername;
          row.displayName = healDisplayName;
          this.syncCache.delete(row.id);
          this.logger.log(
            `Auto-healed user handle for userId=${row.id}: username="${healUsername}", displayName="${healDisplayName}"`,
          );
        }
      } catch (healErr) {
        this.logger.warn(
          `Auto-heal failed for userId=${row.id}: ${errorMessage(healErr)}`,
        );
      }
    }

    const result = buildExistingProfile(row, college, settings);
    profileSnoozes.set(result, {
      laterAt: row.profilePromptLaterAt,
      laterSessionId: row.profilePromptLaterSessionId,
    });
    this.syncCache.set(user.id, { data: result, timestamp: Date.now() });
    return result;
  }

  /**
   * Creates the row for a verified account that has none yet, then answers
   * with the same profile every later sync returns.
   */
  private async createAccountProfile(
    user: SyncIdentity,
  ): Promise<SyncedProfile> {
    // ─── SECURITY GATE ────────────────────────────────────────────────────────
    // Only create a new Prisma user record when the email has been verified via
    // OTP. This blocks the password-reset-creates-account exploit: a reset link
    // creates a Supabase session but the email is never marked confirmed through
    // the OTP flow, so this gate prevents the upsert from running.
    //
    // email_confirmed_at is set by Supabase when the user verifies their OTP.
    // confirmed_at is an alias kept for older Supabase versions.
    // ─────────────────────────────────────────────────────────────────────────
    let emailConfirmedAt = user.email_confirmed_at || user.confirmed_at;
    if (!emailConfirmedAt && this.supabaseService.isConfigured) {
      // When the API verifies JWTs locally (SUPABASE_JWT_SECRET set), the token
      // payload doesn't carry email_confirmed_at. Resolve it authoritatively via
      // the admin API before blocking. This only runs on the new-account path
      // (no Prisma row yet), so it's off the hot request route.
      try {
        const { data } =
          await this.supabaseService.client.auth.admin.getUserById(user.id);
        emailConfirmedAt =
          data?.user?.email_confirmed_at || data?.user?.confirmed_at;
      } catch {
        // Admin lookup failed — fall through to the block below (fail safe).
      }
    }
    if (!emailConfirmedAt) {
      this.logger.warn(
        `Blocked account creation for unverified session userId=${user.id}`,
      );
      throw new UnauthorizedException(
        'Email verification required. Please complete the OTP verification step to create your account.',
      );
    }

    // Fetch full user metadata from Supabase Admin API if username or user_metadata is missing from payload
    let sbUser = user;
    if ((!sbUser.user_metadata?.username || !sbUser.email) && sbUser.id) {
      try {
        const {
          data: { user: adminUser },
          error,
        } = await this.supabaseService.client.auth.admin.getUserById(user.id);
        if (!error && adminUser) {
          sbUser = {
            ...sbUser,
            ...adminUser,
            user_metadata: {
              ...(sbUser.user_metadata || {}),
              ...(adminUser.user_metadata || {}),
            },
          };
        }
      } catch {
        // Fallback admin lookup failed; proceed with whatever info we have from JwtGuard
      }
    }

    if (!sbUser || (!sbUser.user_metadata && !sbUser.email)) {
      throw new UnauthorizedException('Could not retrieve Supabase user info');
    }

    const rawUsername =
      metaString(sbUser.user_metadata?.username) ||
      sbUser.email?.split('@')[0] ||
      `user_${user.id.slice(0, 8)}`;
    let username = rawUsername
      .trim()
      .toLowerCase()
      .replace(/[^a-z0-9_.]/g, '_');
    if (username.length < 3) {
      username = `user_${user.id.slice(0, 8)}`;
    }
    username = username.slice(0, 30);
    // A handle the platform reserves (`admin`, `support`, `deleted_*`…) is not
    // refused: the email is already confirmed, so rejecting would strand a
    // real account with no profile row. It gets the neutral fallback instead,
    // which the healer below will not "upgrade" back to a reserved name.
    // The same for somebody's confession handle (FEAT-11): taking its name
    // would make its confessions look like this person's.
    if (
      isReservedUsername(username) ||
      (await isConfessionHandle(this.prisma, username))
    ) {
      username = `user_${user.id.slice(0, 8)}`;
    }

    const metaFirstName = metaString(sbUser.user_metadata?.firstName);
    const displayName =
      metaString(sbUser.user_metadata?.displayName) ??
      (metaFirstName
        ? `${metaFirstName} ${metaString(sbUser.user_metadata?.lastName) ?? ''}`.trim()
        : username);

    const email = sbUser.email || '';
    // Any confirmed address may sign up. The sign-in address never grants a
    // college, even on a college domain: campus access comes only from
    // verifying a college email on the Campus page (CollegeAffiliation).
    const gender = metaGender(sbUser.user_metadata?.gender);

    // Run email and username conflict checks in parallel — they are independent queries
    const [existingUserByEmail, existingUserByUsername] = await Promise.all([
      this.prisma.user.findUnique({ where: { email } }),
      this.prisma.user.findUnique({ where: { username } }),
    ]);

    // Resolve email/ID conflicts (especially with mock/seed users).
    //
    // SAFETY: Never delete an existing account here. This code runs on the
    // ordinary login/sync path, and a legitimate user may simply have no posts
    // yet — the old "delete if 0 posts" heuristic could destroy a real account.
    // Instead we free up the (unique) email by moving the stale/duplicate record
    // to a legacy address so the upsert below can claim it. Any actual account
    // removal belongs in an explicit, audited admin flow, not silent sync.
    if (existingUserByEmail && existingUserByEmail.id !== user.id) {
      this.logger.warn(
        `Email conflict on sync email=${email} staleId=${existingUserByEmail.id} — renaming stale record`,
      );
      await this.prisma.user
        .update({
          where: { id: existingUserByEmail.id },
          data: { email: `legacy_${Date.now()}_${existingUserByEmail.email}` },
        })
        .catch((err) =>
          this.logger.error(
            `Failed to rename conflicting email record: ${errorMessage(err)}`,
          ),
        );
    }

    // Resolve username conflict (if another user has the same username but a different email)
    let finalUsername = username;
    if (existingUserByUsername && existingUserByUsername.id !== user.id) {
      // randomInt, not Math.random: a predictable suffix lets an attacker who
      // knows a colliding username guess the handle the next signup will be
      // given, which is enough to squat it first.
      finalUsername = `${username}_${randomInt(100, 1000)}`;
    }

    const userBirthday = metaString(sbUser.user_metadata?.birthday);
    if (!userBirthday) {
      this.logger.warn(
        `Account creation rejected for ${email}: Date of birth is required.`,
      );
      throw new BadRequestException('Date of birth is required.');
    }
    validateBirthday(userBirthday);

    let userRecord: { id: string; username: string } | null;
    try {
      userRecord = await this.prisma.user.upsert({
        where: { id: user.id },
        update: {
          email: email,
          birthday: userBirthday,
        },
        create: {
          id: user.id,
          username: finalUsername,
          displayName,
          email: email,
          // Every new profile starts with the platform avatar default written
          // onto the row. Cover starts as null — the frontend renders the
          // theme-aware empty cover state via CSS (--empty-cover-bg).
          avatar:
            metaString(sbUser.user_metadata?.avatar) ??
            this.defaultAssets.refFor('profile-avatar'),
          cover: null,
          ...(gender ? { gender } : {}),
          birthday: userBirthday,
          settings: {
            create: {},
          },
          notificationPrefs: {
            create: {},
          },
        },
        select: { id: true, username: true },
      });
    } catch (err) {
      userRecord = await this.prisma.user.findUnique({
        where: { id: user.id },
        select: { id: true, username: true },
      });
      if (!userRecord) {
        throw err;
      }
    }

    // The signup form required agreement to the Terms and Privacy Policy before
    // it would proceed, so the account exists BECAUSE that agreement was given.
    // Recorded here rather than trusted from the client: the client tells us a
    // box was ticked, the server decides which versions that ticking applied to.
    //
    // Not awaited — a consent row is not worth delaying the first screen for,
    // and the method swallows its own failures. It is idempotent, so the sync
    // that runs on every subsequent sign-in adds nothing.
    void this.legalConsent.recordSignupConsent(userRecord.id);

    this.logger.log(`User login ${userRecord.username}`);

    // Read back through the same query and builder an existing account uses.
    // This call used to return the Prisma row itself: every column (purge
    // bookkeeping included) and none of `meta`, so a new account was drawn
    // differently until the next sync.
    const created = await this.queryProfileRow(userRecord.id);
    if (!created) {
      throw new InternalServerErrorException(
        'The account was created but could not be read back.',
      );
    }
    return this.existingAccountProfile(created, user);
  }

  /**
   * Server-side login proxy.
   *
   * Performance: at most ONE DB query (username→email resolution, skipped when an
   * email is supplied) plus ONE Supabase auth call. No profile fetch, no extra
   * reads. Profile hydration happens later via the client's SIGNED_IN → sync.
   *
   * Security:
   *  - The resolved email is never returned to the client (closes the
   *    username→email disclosure).
   *  - A missing username and a wrong password return the SAME generic error, so
   *    neither username nor email existence can be probed.
   *  - Brute-force throttling is enforced by LoginRateLimitGuard on the route.
   */
  async login(
    identifier: string,
    password: string,
  ): Promise<{
    session: {
      access_token: string;
      refresh_token: string;
      expires_at?: number;
      expires_in?: number;
      token_type?: string;
    };
    user: { id: string; email: string; displayName?: string };
  }> {
    if (!this.supabaseService.isConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    const raw = (identifier || '').trim();
    if (!raw || !password) {
      throw new UnauthorizedException('Invalid username/email or password.');
    }

    let email = raw.toLowerCase();
    // Resolve username → email internally. Never reveal whether it exists.
    if (!raw.includes('@')) {
      const found = await this.prisma.user.findUnique({
        where: { username: email },
        select: { email: true },
      });
      if (!found) {
        throw new UnauthorizedException('Invalid username/email or password.');
      }
      email = found.email;
    }

    const { data, error } = await this.supabaseService
      .sessionClient()
      .auth.signInWithPassword({
        email,
        password,
      });

    if (error || !data?.session || !data?.user) {
      throw new UnauthorizedException('Invalid username/email or password.');
    }

    const { session, user } = data;
    return {
      session: {
        access_token: session.access_token,
        refresh_token: session.refresh_token,
        expires_at: session.expires_at,
        expires_in: session.expires_in,
        token_type: session.token_type,
      },
      user: {
        id: user.id,
        email: user.email || email,
        displayName: metaString(user.user_metadata?.displayName) ?? undefined,
      },
    };
  }

  /**
   * The email address a login identifier stands for, normalised like every
   * other account-keyed budget, or null when it names no account.
   *
   * Used only on the FAILURE path of `login`, so the username and the email it
   * resolves to can be charged to one rate-limit bucket. Never returned to a
   * client.
   */
  async canonicalLoginEmail(identifier: string): Promise<string | null> {
    const raw = (identifier || '').trim();
    if (!raw) return null;
    if (raw.includes('@')) return normalizeEmail(raw) || null;

    const found = await this.prisma.user.findUnique({
      where: { username: raw.toLowerCase() },
      select: { email: true },
    });
    return found?.email ? normalizeEmail(found.email) || null : null;
  }

  /**
   * Exchanges a stored provider refresh token for a fresh access token.
   *
   * This is what makes HttpOnly cookies possible without re-architecting
   * identity: Supabase remains the token authority, but its refresh token lives
   * in our session row instead of the browser, so the client never holds a
   * credential that can mint access tokens.
   *
   * Returns null when the provider DEFINITIVELY refuses the token (a 4xx: it
   * was revoked, reused or expired) — the caller clears the cookies and the
   * user signs in again. A TRANSIENT failure (a timeout, a network error, a
   * retryable fetch error, a 5xx or 429) is not a verdict on the token, so it
   * throws `ProviderRefreshUnavailableError` instead: treating a Supabase blip
   * as "session expired" logged users out for an outage that was not theirs.
   */
  async refreshProviderSession(providerRefreshToken: string): Promise<{
    access_token: string;
    refresh_token: string;
    expires_in?: number;
    /** Whose tokens these are. The caller checks it before using them. */
    userId: string;
  } | null> {
    if (!this.supabaseService.isConfigured) return null;

    let result: Awaited<ReturnType<SupabaseClient['auth']['refreshSession']>>;
    try {
      result = await this.supabaseService.sessionClient().auth.refreshSession({
        refresh_token: providerRefreshToken,
      });
    } catch {
      // The client threw rather than returning an error: no response at all.
      throw new ProviderRefreshUnavailableError();
    }

    const { data, error } = result;
    if (error) {
      if (isTransientProviderError(error)) {
        throw new ProviderRefreshUnavailableError();
      }
      return null;
    }
    if (!data?.session?.access_token || !data.session.user) return null;

    return {
      userId: data.session.user.id,
      access_token: data.session.access_token,
      refresh_token: data.session.refresh_token,
      expires_in: data.session.expires_in,
    };
  }

  /**
   * Confirms a password belongs to the calling account, without handing back a
   * session.
   *
   * The change-password screen has to prove the person at the keyboard knows
   * the current password before it will set a new one. It used to do that with
   * `supabase.auth.signInWithPassword` straight from the browser, which is
   * correct as a check and wrong as a place to put it: the call never reached
   * this backend, so `auth.login.account` — the budget whose entire job is to
   * bound guesses against one account — was never spent. Anyone holding a
   * stolen session could work through a password list in the settings panel and
   * trip nothing on our side. Behind this route it spends
   * `auth.verifypassword.user` on every attempt.
   *
   * It also removes a side effect of doing it client-side: signing in again
   * replaced the browser's session with a fresh one mid-flow, which is what the
   * client then had to suppress auth events to hide.
   *
   * Returns a boolean rather than throwing on a wrong password — the caller is
   * already authenticated, so "wrong password" is an answer to their question,
   * not an authorization failure, and 401 is the status the client's own
   * interceptor treats as a dead session and signs the user out over.
   */
  /**
   * Changes the caller's password, server-side.
   *
   * This used to be `supabase.auth.updateUser` from the browser, which stopped
   * working the moment the session moved out of localStorage: the provider's
   * client keeps its session in memory now, so after any reload there was no
   * session for it to update with and the change failed — silently, on a form
   * that reported success.
   *
   * Doing it here is also the better place for it. The current password is
   * verified against a per-user budget rather than trusted from the client,
   * and the whole operation is one call the server can meter and audit.
   */
  async changePassword(
    user: AuthenticatedUser,
    currentPassword: string,
    newPassword: string,
  ): Promise<{ success: true }> {
    if (!this.supabaseService.isConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    if (!newPassword || newPassword.length < 8) {
      throw new BadRequestException(
        'New password must be at least 8 characters.',
      );
    }

    if (currentPassword === newPassword) {
      throw new BadRequestException(
        'New password must be different from your current password.',
      );
    }

    // Proof the person at the keyboard knows the existing password, so a
    // stolen session alone cannot change it and lock the owner out.
    const { valid } = await this.verifyPassword(user, currentPassword);
    if (!valid) {
      throw new UnauthorizedException('Current password is incorrect.');
    }

    const { error } =
      await this.supabaseService.client.auth.admin.updateUserById(user.id, {
        password: newPassword,
      });

    if (error) {
      // The provider's message can be shown — it carries its own password
      // policy failures, which the user can act on. It never contains the
      // password itself.
      throw new BadRequestException(
        error.message || "Couldn't update your password.",
      );
    }

    return { success: true };
  }

  /**
   * The address the account signs in with right now: the auth provider's
   * record first (it is what `signInWithPassword` checks against), then the
   * user row, and the token's claim only when neither can be read.
   */
  private async currentSignInEmail(user: AuthenticatedUser): Promise<string> {
    try {
      const { data } = await this.supabaseService.client.auth.admin.getUserById(
        user.id,
      );
      if (data?.user?.email) return data.user.email;
    } catch {
      // Fall through to the row.
    }
    try {
      const row = await this.prisma.user.findUnique({
        where: { id: user.id },
        select: { email: true },
      });
      if (row?.email) return row.email;
    } catch {
      // Fall through to the token.
    }
    return user?.email || '';
  }

  async verifyPassword(
    user: AuthenticatedUser,
    password: string,
    /**
     * The sign-in address, when the caller has just read it from Supabase
     * Auth itself (ReauthService does). Saves the lookup; never the token's
     * claim and never a value from a request.
     */
    signInEmail?: string,
  ): Promise<{ valid: boolean }> {
    if (!this.supabaseService.isConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    // The CURRENT sign-in address, never the token's claim: after a
    // personal-email change (/api/account/email) a live token still carries
    // the previous address until it refreshes, and checking against it would
    // fail every password check in between.
    const email = (signInEmail ?? (await this.currentSignInEmail(user)))
      .trim()
      .toLowerCase();
    // A placeholder address means the account has no password identity to
    // verify against; treating that as "wrong password" is the safe answer.
    if (!email || email.endsWith('@meetifyy.user') || !password) {
      return { valid: false };
    }

    const { data, error } = await this.supabaseService
      .sessionClient()
      .auth.signInWithPassword({
        email,
        password,
      });

    if (error || !data?.session) {
      return { valid: false };
    }

    // The session this check just minted is an artefact of the check, not
    // something anyone asked for. Left alone, every password change would
    // strand a live refresh token that neither the browser nor the user knows
    // exists. Revoked with `local` scope so it takes only itself down and not
    // the caller's real session.
    try {
      await this.supabaseService.client.auth.admin.signOut(
        data.session.access_token,
        'local',
      );
    } catch {
      // Best effort. Requires the service-role key; on a deployment running
      // with the anon key the orphan simply expires on its own, and failing a
      // password change over it would be far worse.
    }

    return { valid: true };
  }

  /**
   * Creates the Supabase auth user and triggers the confirmation code.
   *
   * Proxied rather than called from the browser for the same reason login is:
   * a call the client makes directly is a call this backend cannot limit. Both
   * this and `resendSignupOtp` send mail, and they draw on the same shared
   * per-project Supabase budget as every OTP in the app — so an unmetered
   * signup endpoint is not just an account-spam problem, it is a way to stop
   * every other student receiving their code during registration week.
   * `auth.signup.ip` and `auth.signup.account` are enforced on the route.
   *
   * No session comes back and none is expected: the project runs with
   * `mailer_autoconfirm: false`, so Supabase creates an unconfirmed user and
   * emails a code. The browser establishes its session later, by verifying that
   * code with `verifyOtp` — which stays client-side because it is the call that
   * mints the session the browser then holds.
   *
   * The metadata written here is the same set the client used to send, minus
   * academic details: Prisma owns those, and `user_metadata` is writable by the
   * user it belongs to, so a copy here could disagree with the validated record.
   */
  async signUpWithEmail(input: {
    email: string;
    password: string;
    displayName?: string;
    username?: string;
    birthday?: string;
    firstName?: string;
    lastName?: string;
    gender?: Gender;
  }): Promise<{ pending: boolean }> {
    if (!this.supabaseService.isAnonConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    const email = normalizeEmail(input.email || '');
    if (!email || !input.password) {
      throw new BadRequestException('Email and password are required.');
    }

    // Refused up front, while the user is still on the form. Both used to be
    // accepted by Supabase, mail a code, and only fail at account creation
    // after the code was confirmed — stranding a verified address with no
    // profile. The birthday stays optional for older clients that omit it.
    if (input.birthday) validateBirthday(input.birthday);
    if (
      input.username &&
      (isReservedUsername(input.username) ||
        (await isConfessionHandle(this.prisma, input.username)))
    ) {
      throw new BadRequestException(RESERVED_USERNAME_MESSAGE);
    }

    await this.claimUnfinishedSignUp(email, input.password);

    // anonClient, not client. With the service-role key GoTrue treats this as
    // an admin creating a user: the account comes back already confirmed and no
    // code is sent, which would hand out verified accounts to anyone who can
    // type an address. See SupabaseService.
    const { data, error } = await this.supabaseService.anonClient.auth.signUp({
      email,
      password: input.password,
      options: {
        data: {
          displayName: input.displayName,
          username: input.username,
          birthday: input.birthday,
          firstName: input.firstName,
          lastName: input.lastName,
          // Validated against the enum by SignUpDto; re-checked on read.
          gender: input.gender,
        },
      },
    });

    if (error) {
      // Surfaced as a 400 with Supabase's own wording — it is the only thing
      // that can explain a weak password or a malformed address usefully, and
      // it says nothing this caller did not already supply.
      throw new BadRequestException(
        error.message || 'Signup failed. Please try again.',
      );
    }

    // Supabase answers a signup for an address that already exists — but has
    // never been confirmed — with a user carrying an empty `identities` array,
    // and no error. Without this check the client saw a success and moved to a
    // code-entry screen for a code that was never sent.
    //
    // Deliberately NOT treated as an enumeration leak to close: reaching it
    // costs a full signup attempt against both budgets on this route, and the
    // alternative is stranding every user who closes the tab and starts again.
    if (data?.user && (data.user.identities?.length ?? 0) === 0) {
      throw new ConflictException(
        'A signup is already pending for this email. Check your inbox for the verification code, or wait a moment and try again.',
      );
    }

    return { pending: true };
  }

  /**
   * Makes an unfinished sign-up for this address use the newest password.
   *
   * Supabase keeps the first one, so whoever typed the address first would
   * still know the password after its owner confirmed it. Before the code is
   * sent, because a password change cancels codes already sent.
   */
  private async claimUnfinishedSignUp(
    email: string,
    password: string,
  ): Promise<void> {
    const pending = await this.prisma.$queryRaw<{ id: string }[]>`
      SELECT id::text AS id FROM auth.users
      WHERE email = ${email} AND email_confirmed_at IS NULL`.catch(
      (err: unknown) => {
        // Never a reason to refuse every sign-up; `setSignUpPassword` follows.
        this.logger.error(`signup.pending_lookup_failed ${errorMessage(err)}`);
        return [];
      },
    );
    if (!pending[0]) return;
    const { error } =
      await this.supabaseService.client.auth.admin.updateUserById(
        pending[0].id,
        { password },
      );
    if (error) throw new BadRequestException(error.message);
  }

  /**
   * Sets the password typed at sign-up, once its emailed code is confirmed.
   *
   * Covers a sign-up by someone else between the owner's and the code. Only
   * for an address confirmed minutes ago: it must never become a way to change
   * the password of an account in use.
   */
  async setSignUpPassword(userId: string, password: string): Promise<void> {
    const { admin } = this.supabaseService.client.auth;
    const { data } = await admin.getUserById(userId);
    const confirmedAt = Date.parse(data?.user?.email_confirmed_at ?? '');
    if (!(Date.now() - confirmedAt < SIGN_UP_HANDOVER_MS)) {
      throw new UnauthorizedException('Session could not be verified');
    }
    const { error } = await admin.updateUserById(userId, { password });
    if (error) throw new BadRequestException(error.message);
  }

  /**
   * Re-sends the signup confirmation code.
   *
   * Split from `signUpWithEmail` only because the client calls it separately;
   * everything in that method's note about mail budgets and the anon client
   * applies here identically, and the route carries the same two policies.
   */
  async resendSignupOtp(email: string): Promise<{ sent: boolean }> {
    if (!this.supabaseService.isAnonConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    const trimmed = normalizeEmail(email || '');
    if (!trimmed) {
      throw new BadRequestException('Please enter a valid email address.');
    }

    const { error } = await this.supabaseService.anonClient.auth.resend({
      type: 'signup',
      email: trimmed,
    });

    if (error) {
      throw new BadRequestException(
        error.message || 'Failed to resend code. Please try again.',
      );
    }

    return { sent: true };
  }

  /**
   * Sends a password-reset link, and says whether an account was there to send
   * it to.
   *
   * One call where the forgot-password screen used to make two: an
   * `account-exists` probe to decide whether to say "No account found",
   * followed by `supabase.auth.resetPasswordForEmail` fired from the browser.
   * That second call never reached this backend, so the mail-sending half of
   * the flow was governed only by Supabase's per-project ceiling — which is
   * shared platform-wide, meaning one script pointed at one address could stop
   * every other user receiving a reset link. `auth.passwordreset.account` on
   * this route is the budget that was missing.
   *
   * `exists` is the same disclosure `accountExistsForEmail` already made, kept
   * deliberately (see that method) and rate-limited the same way.
   *
   * The redirect target is built from FRONTEND_URL and the configured reset
   * path rather than accepted from the caller: a client-supplied `redirectTo`
   * on a reset link is an open redirect that carries a recovery token in its
   * fragment.
   */
  async requestPasswordReset(
    email: string,
  ): Promise<{ exists: boolean; sent: boolean }> {
    const trimmed = normalizeEmail(email || '');
    if (!trimmed) return { exists: false, sent: false };

    const { exists } = await this.accountExistsForEmail(trimmed);
    if (!exists) return { exists: false, sent: false };

    if (!this.supabaseService.isAnonConfigured) {
      throw new UnauthorizedException('Authentication is not configured.');
    }

    // anonClient, not client — see SupabaseService. These calls have to look to
    // GoTrue exactly like the browser calls they replaced.
    const { error } =
      await this.supabaseService.anonClient.auth.resetPasswordForEmail(
        trimmed,
        { redirectTo: config.auth.redirects.resetPasswordUrl },
      );

    if (error) {
      // The account is known to exist, so this is a transport or upstream
      // failure rather than a wrong address. Reported as `sent: false` so the
      // screen can decide what to show; it is not something the user can act on.
      this.logger.warn(
        `password reset dispatch failed for a known account: ${error.message}`,
      );
      return { exists: true, sent: false };
    }

    return { exists: true, sent: true };
  }

  async checkUsernameAvailability(
    username: string,
  ): Promise<{ available: boolean; reason?: string }> {
    const trimmed = (username || '').trim().toLowerCase();
    const usernameRegex = /^[a-z0-9_.]{3,30}$/;
    if (!usernameRegex.test(trimmed)) {
      return {
        available: false,
        reason:
          'Must be 3-30 characters with lowercase letters, numbers, _, or .',
      };
    }

    // Shared with the profile-rename path, which used to skip this check
    // entirely — see common/users/reserved-usernames.ts.
    if (
      isReservedUsername(trimmed) ||
      (await isConfessionHandle(this.prisma, trimmed))
    ) {
      return { available: false, reason: RESERVED_USERNAME_MESSAGE };
    }

    const existing = await this.prisma.user.findUnique({
      where: { username: trimmed },
      select: { id: true },
    });

    if (existing) {
      return { available: false, reason: 'Username not available' };
    }

    return { available: true };
  }

  async checkEmailAvailability(
    email: string,
    collegeId?: string,
  ): Promise<{
    available: boolean;
    /**
     * Why the answer is no, as a stable token. The client keys its UI state off
     * this rather than off `reason`, which is prose and may be reworded.
     *
     *   invalid_email  the string is not an address
     *   domain_not_allowed  a real address, but not on an approved college domain
     *   email_taken  already registered
     */
    code?: 'invalid_email' | 'domain_not_allowed' | 'email_taken';
    reason?: string;
    collegeName?: string;
    collegeId?: string | null;
  }> {
    // Cheapest check first — reject malformed input before any DB / domain work.
    //
    // Answered as a 200 with `available: false`, not thrown. A malformed address
    // is a legitimate answer to "can I register this?", and the client needs to
    // tell it apart from a transport failure. When this came back as a 400 the
    // client's catch block could not distinguish the two, called it a network
    // error, and offered to let the user continue anyway.
    const format = checkEmailFormat(email);
    if (!format.valid) {
      return {
        available: false,
        code: 'invalid_email',
        reason:
          format.code === EmailFormat.Required
            ? 'Email address is required.'
            : 'Please enter a valid email address.',
      };
    }
    const trimmed = normalizeEmail(email);

    // Signup (no college named): any well-formed address that is not already
    // someone's sign-in email. The signup email never grants a college, so the
    // domain is not a gate here; it is reported only as a hint. A personal
    // address equal to another account's verified college email is allowed
    // as a login (see docs/FEATURES_AND_FLOWS.md), hence `email` alone.
    if (!collegeId) {
      const taken = await this.prisma.user.findUnique({
        where: { email: trimmed },
        select: { id: true },
      });
      if (taken) {
        return {
          available: false,
          code: 'email_taken',
          reason: 'This email is already registered. Please sign in.',
        };
      }
      const hint = await this.domainValidatorService.validateDomain(trimmed);
      return {
        available: true,
        collegeId: hint.isValid ? (hint.info?.collegeId ?? null) : null,
        ...(hint.isValid && hint.info?.collegeName
          ? { collegeName: hint.info.collegeName }
          : {}),
      };
    }

    // If collegeId is provided, get target college name for clearer error messaging
    let targetCollegeName: string | undefined;
    if (collegeId) {
      const targetCollege = await this.prisma.college.findUnique({
        where: { id: collegeId },
        select: { name: true, shortName: true },
      });
      if (targetCollege) {
        targetCollegeName = targetCollege.shortName || targetCollege.name;
      }
    }

    // Domain gating (approved-college check) — served from an O(1) in-memory cache.
    const domainValidation =
      await this.domainValidatorService.validateDomain(trimmed);
    if (!domainValidation.isValid) {
      if (targetCollegeName) {
        return {
          available: false,
          code: 'domain_not_allowed',
          reason: `Please use your official ${targetCollegeName} email.`,
        };
      }
      return {
        available: false,
        code: 'domain_not_allowed',
        reason: 'Please select your college first.',
      };
    }

    // Check collegeId match if collegeId was provided
    if (collegeId && domainValidation.info?.collegeId !== collegeId) {
      const emailCollegeName =
        domainValidation.info?.collegeName || 'another institution';
      return {
        available: false,
        code: 'domain_not_allowed',
        reason: `This email belongs to ${emailCollegeName}. Please enter your official ${targetCollegeName || 'college'} email.`,
      };
    }

    // Existence check. Emails are stored already-lowercased (Supabase normalizes
    // them and we persist the normalized value), so an exact match lets Postgres
    // use the unique index on `email` and the index on `collegeEmail` instead of
    // a case-insensitive sequential scan over the whole User table.
    const existingPrismaUser = await this.prisma.user.findFirst({
      where: {
        OR: [{ email: trimmed }, { collegeEmail: trimmed }],
      },
      select: { id: true },
    });

    if (existingPrismaUser) {
      return {
        available: false,
        code: 'email_taken',
        reason: 'This email is already registered. Please sign in.',
      };
    }

    return {
      available: true,
      collegeId: domainValidation.info?.collegeId,
      collegeName: domainValidation.info?.collegeName,
    };
  }

  /**
   * Whether an account exists for this address, as a plain boolean.
   *
   * Deliberately a boolean and nothing more: the forgot-password screen only
   * needs to know whether to say "No account found", and returning the row
   * would hand an unauthenticated caller a display name and username for any
   * address they guessed. An earlier `findUserByEmail` did exactly that; it
   * had no callers left and was removed rather than left as a ready-made
   * disclosure for whoever next needed an email lookup.
   *
   * This does make account existence observable, which is a change from the
   * previous always-say-"check your email" behaviour. That was a deliberate
   * anti-enumeration measure and giving it up is a product decision, not an
   * oversight — the rate-limit guard on the route is what keeps it from being
   * a usable bulk oracle.
   */
  async accountExistsForEmail(email: string): Promise<{ exists: boolean }> {
    const trimmed = (email || '').trim().toLowerCase();
    if (!trimmed) return { exists: false };

    const user = await this.prisma.user.findFirst({
      where: {
        OR: [
          { email: { equals: trimmed, mode: 'insensitive' } },
          { collegeEmail: { equals: trimmed, mode: 'insensitive' } },
        ],
      },
      select: { id: true },
    });

    return { exists: Boolean(user) };
  }

  private async _getUnreadNotifCount(userId: string): Promise<number> {
    const redis = this.redisService?.getClient();
    const redisKey = `notifications:unread:v2:${userId}`;
    if (redis) {
      try {
        const cached = await redis.get(redisKey);
        if (cached !== null && cached !== undefined) {
          return parseInt(cached, 10);
        }
      } catch {
        // A cache miss and an unreachable Redis are the same thing here: fall through to the count query.
      }
    }

    const count = await this.prisma.notification
      .count({
        where: {
          recipientId: userId,
          readAt: null,
          deletedAt: null,
          type: { not: NotificationType.MESSAGE },
        },
      })
      .catch(() => 0);

    if (redis) {
      redis.set(redisKey, count.toString(), 'EX', 3600).catch(() => {});
    }
    return count;
  }

  async createCollegeRequest(dto: {
    name: string;
    collegeName: string;
    collegeEmail: string;
    personalEmail: string;
  }) {
    const sanitizeStr = (str: string) =>
      stripTags(str || '')
        // eslint-disable-next-line no-control-regex -- matching control characters is the point: this strips them from untrusted input
        .replace(/[\u200B-\u200D\uFEFF\u0000-\u001F\u007F-\u009F]/g, '')
        .trim();

    const name = sanitizeStr(dto.name);
    const collegeName = sanitizeStr(dto.collegeName);
    const collegeEmail = sanitizeStr(dto.collegeEmail).toLowerCase();
    const personalEmail = sanitizeStr(dto.personalEmail).toLowerCase();

    if (!name || name.length < 2 || name.length > 80) {
      throw new BadRequestException(
        'Please enter a valid full name (2-80 characters).',
      );
    }
    if (!collegeName || collegeName.length < 3 || collegeName.length > 120) {
      throw new BadRequestException(
        'Please enter a valid college name (3-120 characters).',
      );
    }
    if (
      !personalEmail ||
      !personalEmail.includes('@') ||
      personalEmail.length > 100
    ) {
      throw new BadRequestException(
        'Please enter a valid personal email address.',
      );
    }
    if (
      !collegeEmail ||
      !collegeEmail.includes('@') ||
      collegeEmail.length > 100
    ) {
      throw new BadRequestException(
        'Please enter a valid college email address.',
      );
    }

    return this.prisma.collegeRequest.create({
      data: {
        name,
        collegeName,
        collegeEmail,
        personalEmail,
        status: 'PENDING',
      },
    });
  }
}
