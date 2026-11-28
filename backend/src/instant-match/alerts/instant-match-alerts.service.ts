import { Injectable, Logger, Optional } from '@nestjs/common';
import { InjectQueue } from '@nestjs/bullmq';
import { Queue } from 'bullmq';
import { AccountStatus } from '@prisma/client';
import { PrismaService } from '../../prisma/prisma.service';
import { RedisService } from '../../redis/redis.service';
import { BlocksService } from '../../users/blocks.service';
import { VerificationAccessService } from '../../common/verification/verification-access.service';
import {
  ACTIVE_AFFILIATION_SELECT,
  activeAffiliationCollegeId,
} from '../../common/campus/campus-access.service';
import { PushDispatcherService } from '../../push/push-dispatcher.service';
import { instantMatchAlertText } from '../../push/push-payload';
import { InstantMatchAlertPushJob } from '../../push/push.types';
import { errorMessage } from '../../common/utils/error.util';
import { INSTANT_MATCH_QUEUE, JOB_SEARCH_ALERT } from '../instant-match.queue';
import { ALERTS } from './alerts.config';

/** Who an alert is about, from the recipient's side. */
export type InstantMatchAlertKind = 'following' | 'college';

/** What the app receives as `instant_match:alert` (foreground). */
export interface InstantMatchAlertPayload {
  kind: InstantMatchAlertKind;
  /** The sentence to show, the same one the push carries. */
  text: string;
  activity: string;
  /** Only for `following`: the college form never names anyone. */
  searcher: {
    username: string;
    displayName: string;
    avatar: string | null;
  } | null;
  /** ms epoch the search started. */
  searchStartedAt: number;
}

export interface InstantMatchAlertEmitter {
  emitInstantMatchAlert(
    userIds: string[],
    payload: InstantMatchAlertPayload,
  ): void;
}

/** Set by RealtimeGateway.afterInit, like the Instant Match emitter. */
let alertEmitterRef: InstantMatchAlertEmitter | null = null;
export function setInstantMatchAlertEmitter(
  ref: InstantMatchAlertEmitter | null,
) {
  alertEmitterRef = ref;
}

export interface SearchAlertJob {
  searcherId: string;
  searchStartedAt: number;
}

/**
 * Both throttles for one recipient, checked and taken in one step: the
 * per-kind key (this pair for `following`, the recipient's college slot for
 * `college`) and the recipient's "any alert" key. Either already held → 0 and
 * nothing is written, so a recipient refused by the global cap does not also
 * lose their per-pair slot.
 */
const TAKE_SLOTS = `
if redis.call('EXISTS', KEYS[1]) == 1 or redis.call('EXISTS', KEYS[2]) == 1 then
  return 0
end
redis.call('SET', KEYS[1], '1', 'EX', ARGV[1])
redis.call('SET', KEYS[2], '1', 'EX', ARGV[2])
return 1
`;

/**
 * "Someone is looking for an Instant Match": the alerts that bring people in
 * while a search is on.
 *
 * - Followers of the searcher are told who: "Aarav is looking for an Instant
 *   Match!". Searching already lists you, by name, on the roster every
 *   verified member can open, so this tells a follower nothing that member
 *   could not already see; it only saves them looking.
 * - Recently active members of the searcher's verified college are told only
 *   that someone is: no name, no profile.
 *
 * Nothing is written to the notifications list. The alert is true only while
 * the search lasts, and a row would go on saying "is looking" long after the
 * person was matched or gave up. In the foreground it is a socket event the
 * app shows as an island; in the background it is a push, re-checked at send
 * time (PushAudienceService.forInstantMatchAlert). The app ignores pushes
 * while it is open, so a recipient never sees both.
 *
 * Duplicates are stopped at three levels, all in Redis and all failing closed
 * (no Redis, no alerts: these are optional, spam is not):
 *  - a search alerts at most once per searcher per `searcherCooldownSecs`,
 *    however often they cancel and start again;
 *  - a recipient hears about the same person at most once per
 *    `pairCooldownSecs`, and gets at most one college alert per
 *    `collegeCooldownSecs`;
 *  - a recipient gets at most one alert of either kind per `anyCooldownSecs`.
 */
@Injectable()
export class InstantMatchAlertsService {
  private readonly logger = new Logger(InstantMatchAlertsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly blocksService: BlocksService,
    private readonly verificationAccess: VerificationAccessService,
    @Optional() private readonly redisService?: RedisService,
    @Optional() private readonly pushDispatcher?: PushDispatcherService,
    @Optional()
    @InjectQueue(INSTANT_MATCH_QUEUE)
    private readonly queue?: Queue,
  ) {}

  /**
   * A new search started. Scheduled, never awaited by the join: the alert
   * goes out `ALERTS.delayMs` later, and only if the search is still on, so a
   * search matched straight away tells nobody.
   */
  searchStarted(searcherId: string, searchStartedAt: number): void {
    if (!ALERTS.enabled || !this.queue) return;
    const data: SearchAlertJob = { searcherId, searchStartedAt };
    this.queue
      .add(JOB_SEARCH_ALERT, data, {
        delay: ALERTS.delayMs,
        jobId: `${JOB_SEARCH_ALERT}-${searcherId}-${searchStartedAt}`,
        removeOnComplete: true,
        removeOnFail: 50,
      })
      .catch((err: unknown) =>
        this.logger.warn(
          `Could not schedule the search alert for ${searcherId}: ${errorMessage(err)}`,
        ),
      );
  }

  /** Runs one scheduled alert. Returns how many people were told. */
  async fanOut(job: SearchAlertJob): Promise<{
    following: number;
    college: number;
  }> {
    const none = { following: 0, college: 0 };
    const redis = this.redisService?.getClient() ?? null;
    if (!redis) return none;

    const now = new Date();
    const entry = await this.prisma.matchQueueEntry.findUnique({
      where: { userId: job.searcherId },
      select: { joinedAt: true, expiresAt: true, activity: true },
    });
    // Still searching, under this search or a continuation of it (a re-queue
    // after a pass moves joinedAt forward; a cancel removes the row).
    if (
      !entry ||
      entry.expiresAt <= now ||
      entry.joinedAt.getTime() < job.searchStartedAt
    ) {
      return none;
    }
    // Matched in the meantime: the search is over even if a stale row is not.
    if (await this.holdsLiveSession(job.searcherId, now)) return none;

    const searcher = await this.prisma.user.findUnique({
      where: { id: job.searcherId },
      select: {
        username: true,
        displayName: true,
        avatar: true,
        deletedAt: true,
        accountStatus: true,
        collegeAffiliation: { select: ACTIVE_AFFILIATION_SELECT },
      },
    });
    if (
      !searcher ||
      searcher.deletedAt ||
      searcher.accountStatus !== AccountStatus.ACTIVE
    ) {
      return none;
    }

    // One alert per searcher per cooldown. Taken here, after the checks, so a
    // search that ended before its alert ran does not use up the next one.
    const claimed = await redis
      .set(
        `im:alert:searcher:${job.searcherId}`,
        '1',
        'EX',
        ALERTS.searcherCooldownSecs,
        'NX',
      )
      .catch(() => null);
    if (claimed !== 'OK') return none;

    const collegeId = activeAffiliationCollegeId(searcher.collegeAffiliation);
    const activeSince = new Date(now.getTime() - ALERTS.collegeActiveWithinMs);

    const [followerRows, collegeRows, excluded] = await Promise.all([
      this.prisma.follow.findMany({
        where: {
          followingId: job.searcherId,
          follower: { deletedAt: null, accountStatus: AccountStatus.ACTIVE },
        },
        select: { followerId: true },
        // The most recently active first, so the cap drops the dormant.
        orderBy: { follower: { lastSeenAt: { sort: 'desc', nulls: 'last' } } },
        take: ALERTS.followerLimit,
      }),
      collegeId
        ? this.prisma.collegeAffiliation.findMany({
            where: {
              collegeId,
              revokedAt: null,
              userId: { not: job.searcherId },
              user: {
                deletedAt: null,
                accountStatus: AccountStatus.ACTIVE,
                lastSeenAt: { gte: activeSince },
              },
            },
            select: { userId: true },
            orderBy: { user: { lastSeenAt: 'desc' } },
            take: ALERTS.collegeLimit,
          })
        : Promise.resolve([] as Array<{ userId: string }>),
      this.blocksService.getExcludedUserIds(job.searcherId),
    ]);

    const blocked = new Set(excluded);
    const following = new Set(
      followerRows
        .map((r) => r.followerId)
        .filter((id) => id !== job.searcherId && !blocked.has(id)),
    );
    // A follower is told by name, once: never also by the college alert.
    const college = new Set(
      collegeRows
        .map((r) => r.userId)
        .filter((id) => !following.has(id) && !blocked.has(id)),
    );
    const everyone = [...following, ...college];
    if (everyone.length === 0) return none;

    const [eligibility, busy, prefs] = await Promise.all([
      this.verificationAccess.getEligibilityMap(everyone),
      this.busyAmong(everyone, now),
      this.prisma.notificationPreferences.findMany({
        where: { userId: { in: everyone } },
        select: {
          userId: true,
          instantMatchFollowing: true,
          instantMatchCollege: true,
        },
      }),
    ]);
    const prefsBy = new Map(prefs.map((p) => [p.userId, p]));
    const wants = (id: string, kind: InstantMatchAlertKind) => {
      // Instant Match is for verified members only: an alert to anyone else
      // would invite them to something they cannot open.
      if (eligibility.get(id) !== true) return false;
      if (busy.has(id)) return false;
      const p = prefsBy.get(id);
      if (!p) return true;
      return kind === 'following'
        ? p.instantMatchFollowing
        : p.instantMatchCollege;
    };

    const toFollowing = await this.takeSlots(
      redis,
      [...following].filter((id) => wants(id, 'following')),
      (id) => `im:alert:pair:${id}:${job.searcherId}`,
      ALERTS.pairCooldownSecs,
    );
    const toCollege = await this.takeSlots(
      redis,
      [...college].filter((id) => wants(id, 'college')),
      (id) => `im:alert:college:${id}`,
      ALERTS.collegeCooldownSecs,
    );

    const name = searcher.displayName || searcher.username;
    const base = {
      activity: entry.activity,
      searchStartedAt: job.searchStartedAt,
    };
    if (toFollowing.length > 0) {
      alertEmitterRef?.emitInstantMatchAlert(toFollowing, {
        ...base,
        kind: 'following',
        text: instantMatchAlertText({ kind: 'following', searcherName: name }),
        searcher: {
          username: searcher.username,
          displayName: searcher.displayName,
          avatar: searcher.avatar,
        },
      });
    }
    if (toCollege.length > 0) {
      alertEmitterRef?.emitInstantMatchAlert(toCollege, {
        ...base,
        kind: 'college',
        text: instantMatchAlertText({ kind: 'college', searcherName: name }),
        searcher: null,
      });
    }

    const pushes: InstantMatchAlertPushJob[] = [
      ...toFollowing.map((recipientId) => ({
        recipientId,
        searcherId: job.searcherId,
        kind: 'following' as const,
        searchStartedAt: job.searchStartedAt,
      })),
      ...toCollege.map((recipientId) => ({
        recipientId,
        searcherId: job.searcherId,
        kind: 'college' as const,
        searchStartedAt: job.searchStartedAt,
      })),
    ];
    this.pushDispatcher?.enqueueForInstantMatchAlerts(pushes);

    this.logger.log(
      `im:alert searcher=${job.searcherId} following=${toFollowing.length}/${following.size} ` +
        `college=${toCollege.length}/${college.size}`,
    );
    return { following: toFollowing.length, college: toCollege.length };
  }

  /** The recipients whose slots were free, with both slots now taken. */
  private async takeSlots(
    redis: NonNullable<ReturnType<RedisService['getClient']>>,
    ids: string[],
    kindKey: (id: string) => string,
    kindTtlSecs: number,
  ): Promise<string[]> {
    if (ids.length === 0) return [];
    const pipeline = redis.pipeline();
    for (const id of ids) {
      pipeline.eval(
        TAKE_SLOTS,
        2,
        kindKey(id),
        `im:alert:any:${id}`,
        String(kindTtlSecs),
        String(ALERTS.anyCooldownSecs),
      );
    }
    try {
      const replies = (await pipeline.exec()) ?? [];
      return ids.filter((_, i) => {
        const [err, value] = replies[i] ?? [null, 0];
        return !err && value === 1;
      });
    } catch (err) {
      this.logger.warn(`im:alert throttles unavailable: ${errorMessage(err)}`);
      return [];
    }
  }

  /** People already searching or in a match: they do not need telling. */
  private async busyAmong(ids: string[], now: Date): Promise<Set<string>> {
    const [queued, sessions] = await Promise.all([
      this.prisma.matchQueueEntry.findMany({
        where: { userId: { in: ids }, expiresAt: { gt: now } },
        select: { userId: true },
      }),
      this.prisma.matchSession.findMany({
        where: {
          AND: [
            { OR: [{ userAId: { in: ids } }, { userBId: { in: ids } }] },
            this.liveSessionWhere(now),
          ],
        },
        select: { userAId: true, userBId: true },
      }),
    ]);
    const busy = new Set(queued.map((q) => q.userId));
    for (const s of sessions) {
      busy.add(s.userAId);
      busy.add(s.userBId);
    }
    return busy;
  }

  private async holdsLiveSession(userId: string, now: Date): Promise<boolean> {
    const live = await this.prisma.matchSession.findFirst({
      where: {
        AND: [
          { OR: [{ userAId: userId }, { userBId: userId }] },
          this.liveSessionWhere(now),
        ],
      },
      select: { id: true },
    });
    return live !== null;
  }

  private liveSessionWhere(now: Date) {
    return {
      OR: [
        { status: 'PENDING' as const, expiresAt: { gt: now } },
        {
          status: 'ACCEPTED' as const,
          chatStatus: 'ACTIVE' as const,
          OR: [{ chatExpiresAt: null }, { chatExpiresAt: { gt: now } }],
        },
      ],
    };
  }
}
