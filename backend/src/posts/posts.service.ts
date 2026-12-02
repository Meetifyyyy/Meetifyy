import {
  Injectable,
  NotFoundException,
  ForbiddenException,
  BadRequestException,
  Logger,
  Optional,
  PayloadTooLargeException,
} from '@nestjs/common';
import { activeAffiliationCollegeIdSql } from '../common/campus/campus-affiliation.sql';
import {
  ACTIVE_AFFILIATION_SELECT,
  activeAffiliationCollegeId,
} from '../common/campus/campus-access.service';
import {
  Prisma,
  MentionSource,
  ModerationTargetType,
  NotificationEntityType,
  PollOption,
  Comment,
  Media,
} from '@prisma/client';
import { isRecord } from '../common/utils/type-guards.util';
import { errorMessage } from '../common/utils/error.util';
import {
  buildPollView,
  sortPollOptions,
  withMediaUrl,
  type MediaLike,
  type PollOptionLike,
  type PollView,
} from './post-view';
import { PrismaService } from '../prisma/prisma.service';
import type { UserIdentityLike } from '../common/users/deleted-user';
import {
  isUnavailableUser,
  DELETED_USER_DISPLAY_NAME,
  DELETED_USER_USERNAME,
} from '../common/users/deleted-user';
import { NotificationsService } from '../notifications/notifications.service';
import { NotificationFactory } from '../notifications/notification.factory';
import { BlocksService } from '../users/blocks.service';
import { DomainEventService } from '../events/domain-event.service';
import { RedisService } from '../redis/redis.service';
import {
  MentionsService,
  type SanitizedMention,
} from '../mentions/mentions.service';
import { StorageService } from '../uploads/uploads.service';
import { MediaCleanupService } from '../uploads/media-cleanup.service';
import { isProtectedMediaKey } from '../uploads/media-ownership.util';
import { MentionDto } from '../common/dto/mention.dto';
import { ContentDeletionAuthorizer } from './content-deletion.authorizer';
import { randomUUID } from 'crypto';
import { extractHashtags } from './hashtags.util';
import {
  canViewCommunity,
  type CommunityVisibilityFields,
} from './community-visibility';
import {
  authorVisibilitySql,
  authorAudienceAmong,
  authorVisibilityWhere,
  authorPrivacySelect,
  accountContentVisibleTo,
  canSeeAuthorPosts,
} from './author-visibility';
import type Redis from 'ioredis';
import { config } from '../config';
import { VerificationAccessService } from '../common/verification/verification-access.service';
import {
  ContentModerationService,
  joinFields,
} from '../content-moderation/content-moderation.service';
import {
  arrangeRankedFeed,
  parseRankedCursor,
  rankedCursor,
} from './feed-ranking';

/**
 * The longest a single poll option may be.
 *
 * Enforced here rather than only in the composer's `maxLength`, which is a
 * client-side hint a request can simply not send. The value is named because
 * it was a literal in both the check and the truncation below, and the two
 * have to agree — a check at one number and a slice at another silently
 * stores something different from what was validated.
 */
const POLL_OPTION_MAX_LENGTH = 100;

/** A poll has between 2 and 10 options (the composer enforces the same). */
const POLL_MIN_OPTIONS = 2;
const POLL_MAX_OPTIONS = 10;

/** The folder the post composer uploads post media to. */
const POST_MEDIA_KEY_PREFIX = 'posts/';

/**
 * The create-post transaction is a handful of sequential round trips. The
 * default 5s timeout is too tight over a high-latency link to the database
 * (P2028 fails a post that was about to succeed), so it is widened, as the
 * account purge does.
 */
const CREATE_POST_TX_OPTIONS = { timeout: 15_000, maxWait: 5_000 } as const;

/**
 * A submitted poll option as text: a string trimmed, a number or boolean
 * stringified. Anything else (an object or array) is empty, and so dropped
 * with the blank options; it used to be stored as "[object Object]".
 */
function pollOptionText(opt: unknown): string {
  if (typeof opt === 'string') return opt.trim();
  if (typeof opt === 'number' || typeof opt === 'boolean') return String(opt);
  return '';
}

/** The post fields `formatPost` reads. */
interface FormattablePost {
  id: string;
  text: string;
  author?: unknown;
  likeCount?: number | null;
  commentCount?: number | null;
  media?: MediaLike[] | null;
  pollOptions?: PollOptionLike[] | null;
  /** Neither is a Post column; both are honoured if a caller supplies them. */
  poll?: PollView | null;
  userVotedOptionId?: string | null;
  pollVotes?: Array<{ optionId: string }> | null;
}

/** One row of the For You ranking query in `buildRankedSession`. */
interface RankedSqlRow {
  id: string;
  authorId: string;
  createdAt: Date;
  followsAuthor: boolean;
  isOwn: boolean;
  score: number;
}

/** A ranked order cached in Redis for one feed session. */
interface RankedSession {
  ids: string[];
  /** Chronological cursor the feed continues from after the last id. */
  continueFrom: string | null;
  /**
   * When the ranking was built (epoch ms). A first-page refetch reuses the
   * ranking only while no post has been created since; absent on rankings
   * cached before this field existed, which are therefore rebuilt.
   */
  builtAt?: number;
}

function parseRankedSession(raw: string): RankedSession | null {
  try {
    const value: unknown = JSON.parse(raw);
    if (
      isRecord(value) &&
      Array.isArray(value.ids) &&
      value.ids.every((id) => typeof id === 'string') &&
      (value.continueFrom === null || typeof value.continueFrom === 'string')
    ) {
      return {
        ids: value.ids,
        continueFrom: value.continueFrom,
        builtAt:
          typeof value.builtAt === 'number' && Number.isFinite(value.builtAt)
            ? value.builtAt
            : undefined,
      };
    }
  } catch {
    // Unreadable entry: treated as expired, a new ranking is built.
  }
  return null;
}

type FeedPage = Awaited<ReturnType<PostsService['getChronologicalFeed']>>;

/** One row of the raw-SQL feed query in `getFeed` (see its SELECT list). */
interface FeedSqlRow {
  id: string;
  authorId: string;
  communityId: string | null;
  text: string;
  mentions: Prisma.JsonValue | null;
  likeCount: number;
  commentCount: number;
  createdAt: Date;
  updatedAt: Date;
  author: {
    id: string;
    username: string;
    displayName: string | null;
    avatar: string | null;
    isCampusRep: boolean;
    collegeId: string | null;
    collegeName: string | null;
    college: { id: string; name: string } | null;
  };
  media: Array<{
    id: string;
    objectKey: string;
    width: number | null;
    height: number | null;
    mimeType: string;
    type: string;
    /** The blur-up placeholder; `withMediaUrl` re-validates it. */
    placeholder?: string | null;
    url?: string | null;
  }>;
  pollOptions: Array<{ id: string; text: string; voteCount: number }>;
  isLiked: boolean;
  isBookmarked: boolean;
  userVotedOptionId: string | null;
  community: Record<string, unknown> | null;
}

/**
 * The ordering stamp of a like/unlike, from `clock_timestamp()` inside the
 * statement that changed the counter.
 *
 * That UPDATE holds the row lock while it evaluates RETURNING, and every other
 * like or unlike of the same post (or comment) waits on that lock, so stamps
 * taken under it strictly increase in the order the changes happened. Clients
 * use it to drop a response or realtime event older than one already applied,
 * which is what stops counts jumping back when deliveries arrive out of order.
 * Microseconds since the epoch fit a JS number exactly (< 2^53).
 */
function likeVersion(raw: bigint | number | null | undefined): number | null {
  if (raw === null || raw === undefined) return null;
  const n = Number(raw);
  return Number.isFinite(n) ? n : null;
}

@Injectable()
export class PostsService {
  private readonly logger = new Logger('PostsService');

  constructor(
    private readonly prisma: PrismaService,
    private readonly notificationsService: NotificationsService,
    private readonly notificationFactory: NotificationFactory,
    private readonly blocksService: BlocksService,
    private readonly domainEventService: DomainEventService,
    private readonly redisService: RedisService,
    private readonly mentionsService: MentionsService,
    private readonly storageService: StorageService,
    private readonly contentDeletionAuthorizer: ContentDeletionAuthorizer,
    @Optional() private readonly mediaCleanupService?: MediaCleanupService,
    // Global module; optional only so specs that build the service by hand
    // keep working. Backs the service-level eligibility assert in createPost.
    @Optional()
    private readonly verificationAccess?: VerificationAccessService,
    // Global module; optional for the same reason. Screens what is posted.
    @Optional()
    private readonly contentModeration?: ContentModerationService,
  ) {}

  /**
   * The college a user is a campus member of: their ACTIVE affiliation
   * (same rule as CampusAccessService.getActiveCollegeId), never the
   * `User.collegeId` mirror, which survives removal and revocation.
   */
  private async activeCollegeId(
    userId: string | null | undefined,
  ): Promise<string | null> {
    if (!userId) return null;
    const row = await this.prisma.collegeAffiliation.findUnique({
      where: { userId },
      select: ACTIVE_AFFILIATION_SELECT,
    });
    return activeAffiliationCollegeId(row);
  }

  /**
   * The community fields access decisions need, plus the viewer's own
   * membership row (at most one) so a single query answers "may they see it".
   */
  private static communityAccessSelect(userId: string) {
    return {
      id: true,
      deletedAt: true,
      isPrivate: true,
      isCampusCommunity: true,
      collegeId: true,
      ownerId: true,
      members: {
        where: { userId: userId || '' },
        select: { userId: true },
        take: 1,
      },
    } satisfies Prisma.CommunitySelect;
  }

  /**
   * The one visibility rule for a post that sits in a community. It is the
   * rule `getChronologicalFeed` and `createPost` already apply:
   *  - a deleted community is gone;
   *  - a campus community is limited to its college's verified members;
   *  - a private community is limited to its owner and members.
   *
   * Every single-post route funnels through this (via
   * `assertCanViewPost`), so holding a post id is never enough to read
   * or interact with a post you could not see in the feed.
   */
  private canViewCommunity(
    userId: string,
    community: CommunityVisibilityFields,
  ): Promise<boolean> {
    return canViewCommunity(userId, community, (id) =>
      this.activeCollegeId(id),
    );
  }

  /**
   * Throws 404 (not 403: do not confirm the post exists) unless the viewer may
   * see the post. A post in a community is decided by the community's rule
   * above; a post outside any community is the author's own, so a private
   * author's is limited to the author and their followers
   * (`author-visibility.ts`). The two never both apply, and either way the
   * refusal is the same not-found answer a missing post gets.
   */
  private async assertCanViewPost(
    userId: string,
    post: { communityId?: string | null; authorId: string },
  ): Promise<void> {
    if (!post.communityId) {
      if (!(await canSeeAuthorPosts(userId, post.authorId, this.prisma))) {
        throw new NotFoundException('Post not found');
      }
      return;
    }
    const community = await this.prisma.community.findUnique({
      where: { id: post.communityId },
      select: PostsService.communityAccessSelect(userId),
    });
    if (!community || !(await this.canViewCommunity(userId, community))) {
      throw new NotFoundException('Post not found');
    }
  }

  /**
   * The mentions whose target may open the post they are being told about.
   *
   * A private author's own post (or a comment under it) is closed to anyone
   * who does not follow them, so notifying a stranger would hand them a
   * notification whose link answers not-found. Those mentions are dropped,
   * not queued: the mention text stays on the post, only the ping is withheld.
   * A post in a community keeps that community's behaviour and is untouched.
   */
  private async mentionsWhoCanSeePost(
    mentions: SanitizedMention[],
    post: { authorId: string; communityId?: string | null },
  ): Promise<SanitizedMention[]> {
    if (post.communityId || mentions.length === 0) return mentions;
    const allowed = new Set(
      await authorAudienceAmong(
        post.authorId,
        mentions.map((m) => m.userId),
        this.prisma,
      ),
    );
    return mentions.filter((m) => allowed.has(m.userId));
  }

  /**
   * The list-query form of the same rule, for reads that cannot check one post
   * at a time (bookmarks): posts outside any community, or in one the viewer
   * may see.
   */
  private async communityVisibilityWhere(
    userId: string,
  ): Promise<Prisma.PostWhereInput> {
    const viewerCollegeId = await this.activeCollegeId(userId);
    return {
      OR: [
        { communityId: null },
        {
          community: {
            deletedAt: null,
            AND: [
              {
                OR: [
                  { isCampusCommunity: false },
                  { collegeId: null },
                  ...(viewerCollegeId ? [{ collegeId: viewerCollegeId }] : []),
                ],
              },
              {
                OR: [
                  { isPrivate: false },
                  { ownerId: userId },
                  { members: { some: { userId } } },
                ],
              },
            ],
          },
        },
      ],
    };
  }

  /**
   * Stamp `canDelete` on posts on their way to a client.
   *
   * Every path that returns posts must call this. `getFeed` alone had it, and
   * getFeed has an early-return branch for its raw-SQL query that skipped it —
   * so the flag was missing from the community feed, the post detail page,
   * profile posts and bookmarks, and owners and moderators saw no delete
   * control anywhere except one code path. The client falls back to
   * authorship when the field is absent, which fails closed and made the
   * omission silent rather than loud.
   *
   * Answered by the same authorizer the DELETE endpoint enforces with, so
   * what the UI offers and what the API allows cannot disagree.
   */
  private async attachCanDelete<
    T extends { authorId: string; communityId?: string | null },
  >(posts: T[], userId?: string): Promise<Array<T & { canDelete: boolean }>> {
    const flags = posts.length
      ? await this.contentDeletionAuthorizer.canDeleteEach(
          userId,
          posts.map((p) => ({
            authorId: p.authorId,
            communityId: p.communityId ?? null,
          })),
        )
      : [];
    // In place, as before: callers return the same array they passed in.
    return posts.map((p, i) => Object.assign(p, { canDelete: flags[i] }));
  }

  private formatPost<T extends FormattablePost>(
    rawPost: T,
    likedSet: Set<string>,
    bookmarkedSet: Set<string>,
    currentUserId?: string,
  ) {
    // Every list path shapes its rows here, so this is where the tombstone is
    // guaranteed. The queries above already exclude posts by unavailable
    // authors; this is the second layer, so that a future query which forgets
    // that filter leaks a post that should not be visible rather than a deleted
    // person's name and photograph.
    const post = PostsService.presentAuthor(rawPost);

    const isLiked = likedSet.has(post.id);
    const isBookmarked = bookmarkedSet.has(post.id);
    const likeCount = post.likeCount ?? 0;
    const commentCount = post.commentCount ?? 0;

    const media = Array.isArray(post.media) ? post.media.map(withMediaUrl) : [];

    const pollOptions = post.pollOptions || [];
    let poll = post.poll || null;
    if (!poll && pollOptions.length > 0) {
      poll = buildPollView(
        post.text,
        pollOptions,
        (opt) => Number(opt.voteCount ?? opt._count?.votes ?? 0),
        post.userVotedOptionId ||
          (Array.isArray(post.pollVotes) && post.pollVotes.length > 0
            ? post.pollVotes[0]?.optionId
            : null),
        currentUserId,
      );
    }

    return {
      ...post,
      media,
      pollOptions,
      poll,
      likeCount,
      likesCount: likeCount,
      commentCount,
      commentsCount: commentCount,
      hasLiked: isLiked,
      isLiked: isLiked,
      isLikedByMe: isLiked,
      hasBookmarked: isBookmarked,
      isBookmarked: isBookmarked,
    };
  }

  async createPost(
    authorId: string,
    text: string,
    mediaKey?: string,
    communityId?: string,
    poll?: unknown,
    mentions?: MentionDto[],
    mediaKeys?: string[],
  ) {
    // Defence in depth behind @VerifiedOnly: any other caller of this method
    // (and any route-guard ordering mistake) still cannot post unverified.
    await this.verificationAccess?.assertUsersEligible([authorId], authorId);

    if (communityId) {
      await this.assertCanPostInCommunity(authorId, communityId);
    }

    // Only checked to be an object by the DTO; `options` is read as untrusted.
    const pollInput: unknown[] =
      isRecord(poll) && Array.isArray(poll.options)
        ? (poll.options as unknown[])
        : [];
    if (pollInput.length > 0) {
      // Bounds on the poll itself: an unbounded array was stored as-is.
      if (pollInput.length > POLL_MAX_OPTIONS) {
        throw new BadRequestException(
          `A poll can have at most ${POLL_MAX_OPTIONS} options`,
        );
      }
      if (
        pollInput.filter((opt) => pollOptionText(opt) !== '').length <
        POLL_MIN_OPTIONS
      ) {
        throw new BadRequestException(
          `A poll needs at least ${POLL_MIN_OPTIONS} options`,
        );
      }
      for (const opt of pollInput) {
        const str = pollOptionText(opt);
        if (str.length > POLL_OPTION_MAX_LENGTH) {
          throw new BadRequestException(
            `Poll options cannot exceed ${POLL_OPTION_MAX_LENGTH} characters`,
          );
        }
      }
      // Two identical options split one answer's votes between two rows.
      const seen = new Set<string>();
      for (const opt of pollInput) {
        const key = pollOptionText(opt).toLocaleLowerCase();
        if (!key) continue;
        if (seen.has(key)) {
          throw new BadRequestException('Poll options must all be different');
        }
        seen.add(key);
      }
    }

    // Re-derive the true mention set from the actual text before it's ever
    // persisted — never trust client-claimed indices/usernames as-is.
    const sanitizedMentions = await this.mentionsService.sanitize(
      text,
      mentions,
      authorId,
    );

    // ── Safe media attach ──────────────────────────────────────────────────────
    const allMediaKeys =
      mediaKeys && mediaKeys.length > 0
        ? mediaKeys
        : mediaKey
          ? [mediaKey]
          : [];
    let mediaIdsToConnect: string[] = [];

    if (allMediaKeys.length > 0) {
      if (allMediaKeys.length > 6) {
        throw new BadRequestException(
          'A maximum of 6 media items can be attached to a post',
        );
      }

      const objectKeys = allMediaKeys.map((k) => k.replace('/api/media/', ''));
      // Only what the post composer produces (it uploads to `posts/`). A key
      // the caller owns in another folder (verification documents, chat
      // media, avatars) must not be attachable: it would then be deleted
      // with the post, and a verification document is not a post image.
      if (
        objectKeys.some(
          (k) => !k.startsWith(POST_MEDIA_KEY_PREFIX) || isProtectedMediaKey(k),
        )
      ) {
        throw new BadRequestException('One or more media items are not valid');
      }
      const mediaList = await this.prisma.media.findMany({
        where: { objectKey: { in: objectKeys } },
        select: {
          id: true,
          ownerId: true,
          postId: true,
          objectKey: true,
          mimeType: true,
        },
      });

      if (mediaList.length !== objectKeys.length) {
        this.logger.warn(
          `createPost: some media not found (author=${authorId})`,
        );
        throw new BadRequestException('One or more media items were not found');
      }

      for (const m of mediaList) {
        if (m.ownerId !== authorId) {
          throw new BadRequestException(
            'One or more media items are not owned by you',
          );
        }
        if (m.postId && m.postId !== '') {
          throw new BadRequestException(
            'One or more media items are already attached to a post',
          );
        }
      }

      // There, and within the post limits (25 MB a video, 5 MB an image),
      // measured from storage: the one HEAD per item this always made now
      // reads the size as well as the existence.
      const storedChecks = await Promise.all(
        objectKeys.map((k) =>
          this.storageService.checkStoredObject(
            k,
            mediaList.find((m) => m.objectKey === k)?.mimeType,
          ),
        ),
      );

      if (storedChecks.some((c) => c.state === 'missing')) {
        this.logger.warn(
          `createPost: one or more media objects missing from storage (author=${authorId})`,
        );
        throw new BadRequestException(
          'One or more image uploads did not finish. Please re-select the image and try again.',
        );
      }
      const oversized = storedChecks.find((c) => c.state === 'too_large');
      if (oversized?.state === 'too_large') {
        this.logger.warn(
          `createPost: refused over-limit media (author=${authorId})`,
        );
        throw new PayloadTooLargeException(oversized.message);
      }

      mediaIdsToConnect = objectKeys.map((key) => {
        return mediaList.find((m) => m.objectKey === key)!.id;
      });

      this.logger.log(
        `createPost: attaching ${mediaIdsToConnect.length} media items author=${authorId}`,
      );
    }

    const sanitizedPollOptions = pollInput
      .map((opt) => pollOptionText(opt).slice(0, POLL_OPTION_MAX_LENGTH))
      .filter(Boolean);

    // Last, after every validation, so a request refused for another reason
    // never waits on a classifier. May refuse the post (enforce mode only).
    const postText = joinFields({
      text,
      poll: sanitizedPollOptions.join('\n'),
    });
    const screening =
      this.contentModeration && postText
        ? await this.contentModeration.screen(
            {
              targetType: ModerationTargetType.POST,
              field: postText.field,
              authorId,
            },
            postText.text,
          )
        : null;

    // The post, its media order and its poll options commit together. They
    // used to be separate awaits after the insert, so a failure in one of them
    // threw from a request whose post already existed; the idempotency
    // interceptor then released the key and the client's retry created a
    // second post.
    const { post, createdPollOptions } = await this.prisma.$transaction(
      async (tx) => {
        const created = await tx.post.create({
          data: {
            authorId,
            text,
            communityId,
            mentions:
              sanitizedMentions.length > 0 ? sanitizedMentions : undefined,
          },
          include: {
            author: {
              select: {
                id: true,
                username: true,
                displayName: true,
                isCampusRep: true,
                avatar: true,
                collegeId: true,
                college: { select: { id: true, name: true } },
                // Required by `presentAuthor`. A select that omits these renders a
                // deleted author's real name and photo.
                accountStatus: true,
                deletedAt: true,
              },
            },
            community: {
              select: {
                id: true,
                name: true,
                deletedAt: true,
              },
            },
          },
        });

        // Attach the media and set its order in ONE statement, and only rows
        // that are still the author's and still unattached. The earlier
        // ownership check ran outside this transaction, so two concurrent
        // posts could both pass it and both claim the same image. A row that
        // lost that race (or was attached meanwhile) makes the count come up
        // short, and the throw rolls the post back with it.
        let media: Media[] = [];
        if (mediaIdsToConnect.length > 0) {
          const attached = await tx.$executeRaw(Prisma.sql`
            UPDATE "Media" AS m
            SET "postId" = ${created.id},
                "order" = v.o,
                "updatedAt" = now()
            FROM (VALUES ${Prisma.join(
              mediaIdsToConnect.map(
                (id, index) => Prisma.sql`(${id}::text, ${index}::int)`,
              ),
            )}) AS v(id, o)
            WHERE m."id" = v.id
              AND m."ownerId" = ${authorId}
              AND m."postId" IS NULL
          `);
          if (attached !== mediaIdsToConnect.length) {
            throw new BadRequestException(
              'One or more media items are already attached to a post',
            );
          }
          // Read after the update so the response carries the stored `order`,
          // in the order the client sent.
          media = await tx.media.findMany({
            where: { postId: created.id },
            orderBy: { order: 'asc' },
          });
        }

        let pollOptions: PollOption[] = [];
        if (sanitizedPollOptions.length > 0) {
          // `position` keeps the author's order. Without it every read
          // sorted the options by their random ids, so a poll came back
          // shuffled from the moment it was posted.
          await tx.pollOption.createMany({
            data: sanitizedPollOptions.map((optText: string, position) => ({
              postId: created.id,
              text: optText,
              position,
            })),
          });
          pollOptions = await tx.pollOption.findMany({
            where: { postId: created.id },
            orderBy: [{ position: 'asc' }, { id: 'asc' }],
          });
        }
        return { post: { ...created, media }, createdPollOptions: pollOptions };
      },
      CREATE_POST_TX_OPTIONS,
    );

    // The post is committed: hashtag indexing is best effort and must never
    // fail the request (see the transaction comment above for why).
    await this.saveHashtags(post.id, text).catch((err: unknown) =>
      this.logger.warn(
        `createPost: hashtag indexing failed for ${post.id}: ${errorMessage(err)}`,
      ),
    );

    // Committed: record or queue the check, and queue each image. Neither
    // throws.
    if (this.contentModeration) {
      if (screening) await this.contentModeration.settle(screening, post.id);
      for (const mediaId of mediaIdsToConnect) {
        await this.contentModeration.screenImage(
          {
            targetType: ModerationTargetType.POST,
            targetId: post.id,
            field: 'media',
            authorId,
            mediaId,
          },
          { mediaId },
        );
      }
    }

    const formattedMedia = (post.media || []).map(withMediaUrl);

    const formattedPost = {
      ...post,
      media: formattedMedia,
      pollOptions: createdPollOptions,
      poll:
        createdPollOptions.length > 0
          ? {
              question: post.text,
              options: createdPollOptions.map((o) => ({
                id: o.id,
                text: o.text,
                votes: 0,
              })),
              totalVotes: 0,
            }
          : null,
    };

    // Fire-and-forget: indexing + notifying mentioned users must never add
    // latency to the post-creation request or roll back the already-committed post.
    if (sanitizedMentions.length > 0 && post.author) {
      const author = post.author;
      this.mentionsWhoCanSeePost(sanitizedMentions, post)
        .then((mentions) =>
          this.mentionsService.persistAndNotify({
            mentions,
            sourceType: MentionSource.POST,
            sourceId: post.id,
            actor: author,
            entityType: NotificationEntityType.POST,
            entityId: post.id,
            contextText: text,
          }),
        )
        .catch((err) =>
          this.logger.warn('Failed to process post mentions', err),
        );
    }

    this.logger.log(
      `createPost: created post id=${post.id} author=${authorId} media=${formattedMedia.length} community=${post.communityId || 'none'}`,
    );
    void this.domainEventService.emit('post.created', {
      postId: post.id,
      authorId,
      communityId: post.communityId || undefined,
      post: formattedPost,
    });
    return formattedPost;
  }

  /**
   * The whole of a post deletion, as ONE statement.
   *
   * It used to be thirteen: a soft-delete, a comment scrub, seven `deleteMany`
   * calls, a read of the comment ids, two more deletes keyed on those ids, and
   * a read of the media keys — each `await`ed in turn inside an interactive
   * transaction. Every one of those is a separate round trip to Postgres, and
   * `Promise.all` cannot help: an interactive transaction is pinned to a single
   * connection, so concurrent Prisma calls inside it are queued and go out one
   * after another anyway.
   *
   * That is what made deletion feel slow, and it is why it felt slower for some
   * people than others: the cost is thirteen network latencies, so it scales
   * with the distance between the API and the database rather than with the
   * size of the post. Nothing here was ever slow because of the data — every
   * column touched below is indexed (see schema.prisma) and a post has at most
   * a few hundred rows hanging off it.
   *
   * As a single statement it is 1 round trip, and it needs no explicit
   * transaction: one statement in Postgres is already atomic, so the `BEGIN`
   * and `COMMIT` go too.
   *
   * Data-modifying CTEs all read the same snapshot — the state before the
   * statement — so none of the deletes below can be affected by the ordering of
   * the others. The one genuine dependency, the comment ids that
   * `commentLike`/`mention` need, is taken from the comment scrub's own
   * `RETURNING`, which is what makes this expressible as one statement at all.
   *
   * Returns the media object keys, exactly as before, for R2 cleanup after the
   * row-level work has committed.
   *
   * `tx` is a Prisma client or transaction client — the signature is unchanged
   * so a caller that already holds a transaction can still enlist this in it.
   */
  async deletePostInternal(
    tx: Pick<Prisma.TransactionClient, '$queryRaw'>,
    postId: string,
    now = new Date(),
  ): Promise<string[]> {
    const rows = await tx.$queryRaw<Array<{ objectKey: string }>>`
      WITH
        -- 1. Soft-delete the post itself.
        soft_deleted AS (
          UPDATE "Post" SET "deletedAt" = ${now}
          WHERE "id" = ${postId}
          RETURNING "id"
        ),
        -- 2. Scrub every comment. Not just tombstoned: the original text and
        --    mentions are removed from the row, so nothing survives in the
        --    database either. isDeleted is what every read path branches on
        --    (shapeComments, fetchCommentPage), so neither needs to consult
        --    deletedAt. The returned ids are the input to steps 3 and 4.
        scrubbed_comments AS (
          UPDATE "Comment"
          SET "deletedAt" = ${now},
              "isDeleted" = true,
              "text" = '',
              "mentions" = NULL,
              "likeCount" = 0
          WHERE "postId" = ${postId}
          RETURNING "id"
        ),
        -- 3. Likes on those comments.
        del_comment_likes AS (
          DELETE FROM "CommentLike"
          WHERE "commentId" IN (SELECT "id" FROM scrubbed_comments)
        ),
        -- 4. Mentions made inside those comments, and mentions of the post
        --    itself. Both are keyed by (sourceType, sourceId), which is indexed.
        del_comment_mentions AS (
          DELETE FROM "Mention"
          WHERE "sourceType" = 'COMMENT'::"MentionSource"
            AND "sourceId" IN (SELECT "id" FROM scrubbed_comments)
        ),
        del_post_mentions AS (
          DELETE FROM "Mention"
          WHERE "sourceType" = 'POST'::"MentionSource" AND "sourceId" = ${postId}
        ),
        -- 5. Disposable engagement relations. These have no independent
        --    user-facing meaning once the post is gone, and a database cascade
        --    cannot reach them because Post is soft-deleted rather than removed.
        del_likes AS (
          DELETE FROM "PostLike" WHERE "postId" = ${postId}
        ),
        del_bookmarks AS (
          DELETE FROM "PostBookmark" WHERE "postId" = ${postId}
        ),
        del_shares AS (
          DELETE FROM "PostShare" WHERE "postId" = ${postId}
        ),
        del_hashtags AS (
          DELETE FROM "PostHashtag" WHERE "postId" = ${postId}
        ),
        del_poll_votes AS (
          DELETE FROM "PollVote" WHERE "postId" = ${postId}
        ),
        del_poll_options AS (
          DELETE FROM "PollOption" WHERE "postId" = ${postId}
        )
      -- 6. The media keys, for object-storage cleanup once this has committed.
      --    The Media rows themselves are left alone, exactly as before: they
      --    are cleaned up by the storage pipeline, not here.
      SELECT "objectKey" FROM "Media" WHERE "postId" = ${postId};
    `;

    return rows.map((r: { objectKey: string }) => r.objectKey);
  }

  async deletePost(postId: string, userId: string) {
    // Only the columns authorization and the notification actually read.
    // This used to select every column of the row, including the post body,
    // for a decision that needs three fields.
    const post = await this.prisma.post.findUnique({
      where: { id: postId },
      select: {
        authorId: true,
        communityId: true,
        deletedAt: true,
        text: true,
      },
    });
    if (!post) throw new NotFoundException('Post not found');
    // Already deleted — treat as idempotent success so retries are safe.
    if (post.deletedAt) throw new NotFoundException('Post not found');

    // Server-side, on the one path every client shares. Hiding the delete
    // button is a courtesy; this is the rule.
    //
    // Costs nothing on the common path: an author deleting their own post is
    // decided from `actorId === authorId` without touching the database.
    const authority = await this.contentDeletionAuthorizer.assertCanDelete(
      {
        actorId: userId,
        authorId: post.authorId,
        communityId: post.communityId ?? null,
      },
      'post',
    );

    // No explicit transaction: deletePostInternal is a single statement, and a
    // single statement in Postgres is already atomic. Wrapping it added a
    // BEGIN and a COMMIT — two more round trips guarding nothing.
    const mediaKeys = await this.deletePostInternal(
      this.prisma,
      postId,
      new Date(),
    );

    // Queue physical R2 objects for durable deletion, now the row work has
    // committed.
    if (mediaKeys.length > 0) {
      if (this.mediaCleanupService) {
        void this.mediaCleanupService.queueMediaDeletion(mediaKeys);
      } else {
        const deleteMediaJobs = mediaKeys.map((key) =>
          this.storageService.delete(key).catch((err: unknown) => {
            this.logger.warn(
              `Post media cleanup failed for key=${key} post=${postId}: ${errorMessage(err)}`,
            );
          }),
        );
        Promise.all(deleteMediaJobs).catch(() => {});
      }
    }

    // Community posts already reach every member via the community_<id> room
    // (handled by the gateway's commId branch). For a personal post there's no
    // such room, so explicitly target the deleting user's OTHER devices/tabs —
    // this device already removed the post optimistically with no network
    // round-trip needed.
    void this.domainEventService.emit(
      'post.deleted',
      { postId, communityId: post.communityId || undefined },
      [userId],
    );

    // 7. Removed by someone else: the author is told. Fired here, at the point of
    //    deletion, so no caller can skip it by using a different entry point.
    if (authority !== 'author') {
      this.notifyContentRemoved({
        actorId: userId,
        authorId: post.authorId,
        authority,
        contentType: 'post',
        entityId: postId,
        postId,
        communityId: post.communityId ?? null,
        // No cast: the `select` above names `text`, so this is typed. It used
        // to read off an untyped whole-row fetch, which would have gone on
        // compiling if the column were ever dropped from the query.
        preview: post.text || '',
      });
    }

    return { success: true };
  }

  /**
   * Tell an author their content was removed by a moderator or the owner.
   *
   * Fire-and-forget: the deletion has already committed, and a notification
   * that fails to send must not turn a successful moderation action into an
   * error the moderator sees as "it didn't work" and retries.
   */
  private notifyContentRemoved(opts: {
    actorId: string;
    authorId: string;
    authority: 'owner' | 'moderator';
    contentType: 'post' | 'comment';
    entityId: string;
    postId: string | null;
    communityId: string | null;
    preview: string;
  }): void {
    (async () => {
      const [actor, community] = await Promise.all([
        this.prisma.user.findUnique({
          where: { id: opts.actorId },
          select: { id: true, username: true, displayName: true, avatar: true },
        }),
        opts.communityId
          ? this.prisma.community.findUnique({
              where: { id: opts.communityId },
              select: { name: true },
            })
          : Promise.resolve(null),
      ]);

      const dto = this.notificationFactory.createContentRemoved(actor, {
        recipientId: opts.authorId,
        contentType: opts.contentType,
        removedBy: opts.authority,
        entityId: opts.entityId,
        postId: opts.postId,
        communityId: opts.communityId,
        communityName: community?.name ?? null,
        contentPreview: opts.preview,
      });
      if (dto) await this.notificationsService.createNotification(dto);
    })().catch((err) =>
      this.logger.warn('Failed to send content-removed notification', err),
    );
  }

  /**
   * Authorizes writing a post into a community.
   *
   * This used to check only that the community existed and was not deleted.
   * Membership, privacy and campus eligibility were all enforced on the read
   * path and nowhere on the write path, so passing a communityId straight to
   * the API let anyone post into any community — including a private one they
   * could not open, or a campus community they were not eligible to join.
   * Their post would then be visible to that community's members while they
   * could not read the community themselves.
   *
   * The UI never offered it, which is why it went unnoticed; it was reachable
   * with a single API call regardless. The rules here deliberately mirror
   * getFeed's, so what a user may write into is exactly what they may read.
   */
  private async assertCanPostInCommunity(
    userId: string,
    communityId: string,
  ): Promise<void> {
    const community = await this.prisma.community.findUnique({
      where: { id: communityId },
      select: {
        id: true,
        deletedAt: true,
        isPrivate: true,
        isCampusCommunity: true,
        collegeId: true,
        ownerId: true,
      },
    });

    if (!community || community.deletedAt) {
      throw new NotFoundException('Community not found or has been deleted');
    }

    // The owner always may, whether or not a membership row exists for them —
    // the same allowance every other owner check in the app makes.
    if (community.ownerId && community.ownerId === userId) return;

    const membership = await this.prisma.communityMember.findUnique({
      where: { userId_communityId: { userId, communityId } },
      select: { role: true },
    });

    if (!membership) {
      throw new ForbiddenException('Join this community to post in it');
    }

    // Campus communities are restricted to their college even for members —
    // a membership row predating a college change must not grant access.
    if (community.isCampusCommunity && community.collegeId) {
      const viewerCollegeId = await this.activeCollegeId(userId);
      if (viewerCollegeId !== community.collegeId) {
        throw new ForbiddenException(
          "This community is limited to people who verified this college's email",
        );
      }
    }
  }

  /**
   * Indexes a new post's hashtags. Nothing wrote `PostHashtag` before this,
   * so the tables trending and hashtag search read were always empty.
   *
   * A failure here is logged, never thrown: the post is already committed,
   * and losing its tags is better than telling the author it failed.
   */
  private async saveHashtags(postId: string, text: string): Promise<void> {
    const names = extractHashtags(text);
    if (names.length === 0) return;
    try {
      await this.prisma.hashtag.createMany({
        data: names.map((name) => ({ name })),
        skipDuplicates: true,
      });
      const tags = await this.prisma.hashtag.findMany({
        where: { name: { in: names } },
        select: { id: true },
      });
      const ids = tags.map((t) => t.id);
      await this.prisma.$transaction([
        this.prisma.postHashtag.createMany({
          data: ids.map((hashtagId) => ({ postId, hashtagId })),
          skipDuplicates: true,
        }),
        this.prisma.hashtag.updateMany({
          where: { id: { in: ids } },
          data: { postCount: { increment: 1 } },
        }),
      ]);
    } catch (err: unknown) {
      this.logger.error(
        `saveHashtags failed for post ${postId}: ${errorMessage(err)}`,
      );
    }
  }

  /**
   * The home and community feeds.
   *
   * The home feed is ranked ("For You") when `config.features.feedRanking` is
   * on and Redis is reachable; every other case — a community feed, no
   * viewer, the flag off, Redis down, or a chronological cursor — is the
   * chronological feed, unchanged. The response shape is the same either way,
   * so an installed app needs no update to receive the ranked order.
   */
  async getFeed(
    userId: string,
    limit = 10,
    cursor?: string,
    communityId?: string,
  ): Promise<FeedPage> {
    const redis = this.redisService.getClient();
    const ranked = parseRankedCursor(cursor);
    if (
      !communityId &&
      userId &&
      redis &&
      config.features.feedRanking &&
      (cursor === undefined || cursor === '' || ranked)
    ) {
      return this.getRankedFeed(redis, userId, limit, ranked);
    }
    return this.getChronologicalFeed(userId, limit, cursor, communityId);
  }

  /**
   * How far back the ranked window reaches, and how many posts it may hold.
   * Past either bound the feed continues chronologically from the oldest
   * ranked post, so nothing in or beyond the window is skipped.
   */
  private static readonly RANK_WINDOW_DAYS = 7;
  private static readonly RANK_CANDIDATES = 300;
  /** How long a ranked order is kept for paging through. */
  private static readonly RANK_SESSION_TTL_S = 30 * 60;
  /** A first-page request this soon after the last one reuses its order, so
   *  React Query refetching every loaded page in sequence (page 1 with no
   *  cursor, then the stored ranked cursors) sees one consistent list. */
  private static readonly RANK_REUSE_TTL_S = 120;

  private async getRankedFeed(
    redis: Redis,
    userId: string,
    limit: number,
    cursor: { sessionId: string; offset: number } | null,
  ): Promise<FeedPage> {
    const pointerKey = `feed:ranked:v1:${userId}:current`;
    const sessionKey = (sid: string) => `feed:ranked:v1:${userId}:${sid}`;

    let sessionId = cursor?.sessionId;
    let offset = cursor?.offset ?? 0;
    let order: RankedSession | null = null;

    if (!sessionId) sessionId = (await redis.get(pointerKey)) ?? undefined;
    if (sessionId) {
      const raw = await redis.get(sessionKey(sessionId));
      order = raw ? parseRankedSession(raw) : null;
    }
    // A first-page request reuses the ranking only while it is still complete.
    // One built before a post was created cannot contain that post, and its
    // `continueFrom` points below its own window, so the new post would stay
    // hidden for as long as refetches kept renewing the reuse pointer: the
    // whole feed, if Home was opened while the window was empty. Mid-scroll
    // (a cursor) keeps walking the same ranking so pages stay consistent.
    if (order && !cursor && (await this.postedSince(order.builtAt))) {
      order = null;
      sessionId = undefined;
    }
    if (!order || !sessionId) {
      if (cursor) {
        // Mid-scroll, the session expired. Starting a new ranking here would
        // repeat what the viewer already saw, so continue chronologically
        // from the top of the window instead. Rare: the TTL is 30 minutes.
        return this.getChronologicalFeed(userId, limit, undefined, undefined);
      }
      order = await this.buildRankedSession(userId);
      sessionId = randomUUID();
      offset = 0;
      await redis.set(
        sessionKey(sessionId),
        JSON.stringify(order),
        'EX',
        PostsService.RANK_SESSION_TTL_S,
      );
    }
    const sid: string = sessionId;
    if (!cursor) {
      await redis.set(pointerKey, sid, 'EX', PostsService.RANK_REUSE_TTL_S);
    }

    const pageIds = order.ids.slice(offset, offset + limit);
    const nextOffset = offset + pageIds.length;
    let nextCursor: string | undefined;
    if (nextOffset < order.ids.length) {
      nextCursor = rankedCursor(sid, nextOffset);
    } else if (order.continueFrom) {
      // The chronological cursor format getChronologicalFeed parses.
      nextCursor = order.continueFrom;
    }

    if (pageIds.length === 0) {
      return nextCursor
        ? this.getChronologicalFeed(userId, limit, nextCursor, undefined)
        : { posts: [], nextCursor: undefined };
    }

    // Loaded through the chronological query restricted to these ids, so a
    // post deleted or hidden since the ranking was built simply drops out, and
    // every visibility rule is applied exactly as it is everywhere else.
    const page = await this.getChronologicalFeed(
      userId,
      pageIds.length,
      undefined,
      undefined,
      pageIds,
    );
    const position = new Map(pageIds.map((id, i) => [id, i]));
    page.posts.sort(
      (a, b) => (position.get(a.id) ?? 0) - (position.get(b.id) ?? 0),
    );
    return { posts: page.posts, nextCursor };
  }

  /**
   * Scores the viewer's ranked window in one query.
   *
   *   score = freshness × (1 + relationship + interest + engagement)
   *
   * Freshness multiplies rather than adds, so no amount of engagement keeps a
   * week-old post above today's. Engagement is log-damped so one viral post
   * cannot flood every feed. The candidate filters mirror the chronological
   * feed's; the page load re-applies them all regardless (see above).
   */
  /**
   * Whether any post has been created after `builtAt` (or the time is
   * unknown). Deliberately ignores who may see it: a needless rebuild costs one
   * ranking query, a missed one hides a post.
   */
  private async postedSince(builtAt: number | undefined): Promise<boolean> {
    if (builtAt === undefined) return true;
    const newer = await this.prisma.post.findFirst({
      where: { createdAt: { gt: new Date(builtAt) }, deletedAt: null },
      select: { id: true },
    });
    return newer !== null;
  }

  private async buildRankedSession(userId: string): Promise<RankedSession> {
    // Taken before the candidates are read, so a post created while the query
    // runs counts as "since" and triggers a rebuild rather than being missed.
    const builtAt = Date.now();
    const excludedUserIds = await this.blocksService.getExcludedUserIds(userId);
    const since = new Date(
      Date.now() - PostsService.RANK_WINDOW_DAYS * 24 * 60 * 60 * 1000,
    );
    const rows = await this.prisma.$queryRaw<RankedSqlRow[]>`
      WITH me AS (
        -- "collegeId" = the viewer's ACTIVE affiliation college, not the mirror.
        SELECT vu."id",
          ${activeAffiliationCollegeIdSql(Prisma.raw('vu."id"'))} AS "collegeId",
          ARRAY(SELECT DISTINCT lower(trim(i)) FROM unnest(vu."interests") i) AS "interests"
        FROM "User" vu WHERE vu."id" = ${userId} LIMIT 1
      ),
      candidates AS (
        SELECT p.id, p."authorId", p."communityId", p."createdAt",
               p."likeCount", p."commentCount", u."interests" AS "authorInterests"
        FROM "Post" p
        JOIN "User" u ON u.id = p."authorId"
        LEFT JOIN "Community" c ON c.id = p."communityId"
        WHERE p."deletedAt" IS NULL
          AND p."createdAt" >= ${since}
          AND u."deletedAt" IS NULL
          AND (p."communityId" IS NULL OR (
            c."deletedAt" IS NULL AND EXISTS (
              SELECT 1 FROM "CommunityMember" cm
              WHERE cm."communityId" = p."communityId" AND cm."userId" = ${userId}
            )
            -- A campus community belongs to its college, not to whoever still
            -- holds a membership row: the row outlives a revoked or changed
            -- affiliation. COALESCE makes a viewer with no active college (a
            -- NULL comparison) fail closed instead of slipping through.
            AND (
              c."isCampusCommunity" = false
              OR COALESCE(c."collegeId" = (SELECT me."collegeId" FROM me), false)
            )
          ))
          -- A private author's own posts reach only their followers; the home
          -- feed reads every active author's non-community posts, so this is
          -- where a private account's posts would otherwise leak.
          AND ${authorVisibilitySql(userId, 'p')}
          ${excludedUserIds.length > 0 ? Prisma.sql`AND p."authorId" NOT IN (${Prisma.join(excludedUserIds)})` : Prisma.empty}
        ORDER BY p."createdAt" DESC, p.id DESC
        LIMIT ${PostsService.RANK_CANDIDATES}
      ),
      -- The viewer's own rows, read through the (followerId) and (userId)
      -- index prefixes, so scoring never scans Follow or UserAffinity whole.
      -- Both keys are unique per target, so joining them cannot add rows.
      my_follows AS MATERIALIZED (
        SELECT f."followingId" FROM "Follow" f WHERE f."followerId" = ${userId}
      ),
      my_affinity AS MATERIALIZED (
        SELECT ua."targetId", ua."score"
        FROM "UserAffinity" ua WHERE ua."userId" = ${userId}
      ),
      -- Per distinct author rather than per post: an author with several posts
      -- in the window is looked up once. CollegeAffiliation.userId is unique.
      author_interests AS (
        -- The author's interests that the viewer shares, counted in one pass
        -- over all candidate authors. A NULL element equals a NULL element, as
        -- it did under INTERSECT, which this replaces.
        SELECT t."authorId", COUNT(*) AS "shared"
        FROM (
          SELECT DISTINCT ca."authorId", lower(trim(i)) AS v
          FROM candidates ca
          CROSS JOIN LATERAL unnest(ca."authorInterests") i
        ) t
        CROSS JOIN me
        WHERE t.v = ANY(me."interests")
          OR (t.v IS NULL AND array_position(me."interests", NULL) IS NOT NULL)
        GROUP BY t."authorId"
      ),
      author_signals AS (
        SELECT ca."authorId",
          -- Same campus: the author holds an active affiliation to it.
          (me."collegeId" IS NOT NULL AND aa."userId" IS NOT NULL) AS "sameCampus",
          COALESCE(ai."shared", 0) AS "sharedInterests"
        FROM (SELECT DISTINCT "authorId" FROM candidates) ca
        CROSS JOIN me
        LEFT JOIN "CollegeAffiliation" aa
          ON aa."userId" = ca."authorId" AND aa."revokedAt" IS NULL
          AND aa."collegeId" = me."collegeId"
        LEFT JOIN author_interests ai ON ai."authorId" = ca."authorId"
      ),
      -- The post's hashtags that match the viewer's interests, counted in one
      -- pass over the candidates' PostHashtag rows (primary key prefix).
      tag_hits AS (
        SELECT ph."postId", COUNT(*) AS "hits"
        FROM me
        CROSS JOIN candidates cd
        JOIN "PostHashtag" ph ON ph."postId" = cd.id
        JOIN "Hashtag" h ON h.id = ph."hashtagId"
        WHERE lower(h.name) = ANY(me."interests")
        GROUP BY ph."postId"
      )
      SELECT
        cd.id,
        cd."authorId",
        cd."createdAt",
        (mf."followingId" IS NOT NULL) AS "followsAuthor",
        (cd."authorId" = me.id) AS "isOwn",
        (
          1.0 / power(EXTRACT(EPOCH FROM (now() - cd."createdAt")) / 3600.0 + 2, 1.5)
        ) * (
          1
          -- Relationship: whose post it is.
          + CASE WHEN mf."followingId" IS NOT NULL THEN 3.0 ELSE 0 END
          + CASE WHEN cd."communityId" IS NOT NULL THEN 1.5 ELSE 0 END
          + CASE WHEN asg."sameCampus" THEN 1.0 ELSE 0 END
          -- How much the viewer actually interacts with the author (0..1,
          -- precomputed by the ranking worker). The close-friends signal: the
          -- people you like, comment on and message rise above the people you
          -- merely follow. Absent until the first rebuild, which is fine.
          + 3.0 * COALESCE(ua."score", 0)
          -- Interest: the post's hashtags against the viewer's interests,
          -- then the author's interests against the viewer's.
          + 1.5 * LEAST(COALESCE(th."hits", 0), 2) / 2.0
          + 1.0 * LEAST(asg."sharedInterests", 3) / 3.0
          -- Engagement, log-damped and capped; comments are worth more than
          -- likes. The cap is what keeps "friends first": no amount of
          -- popularity outweighs the 3.0 a close friend's post carries.
          + LEAST(0.35 * ln(1 + cd."likeCount" + 2 * cd."commentCount"), 1.5)
        ) * 100 AS "score"
      FROM candidates cd
      JOIN author_signals asg ON asg."authorId" = cd."authorId"
      CROSS JOIN me
      LEFT JOIN my_follows mf ON mf."followingId" = cd."authorId"
      LEFT JOIN my_affinity ua ON ua."targetId" = cd."authorId"
      LEFT JOIN tag_hits th ON th."postId" = cd.id
    `;

    const ids = arrangeRankedFeed(
      rows.map((r) => ({
        id: r.id,
        authorId: r.authorId,
        createdAt: new Date(r.createdAt),
        score: Number(r.score) || 0,
        followsAuthor: !!r.followsAuthor,
        isOwn: !!r.isOwn,
      })),
    );

    // Continue chronologically below the oldest candidate. When the window
    // was full that is its oldest post (nothing in the window is skipped);
    // otherwise it is the window's start.
    let continueFrom: string;
    if (rows.length >= PostsService.RANK_CANDIDATES) {
      const oldest = rows.reduce((a, b) =>
        new Date(a.createdAt) < new Date(b.createdAt) ||
        (new Date(a.createdAt).getTime() === new Date(b.createdAt).getTime() &&
          a.id < b.id)
          ? a
          : b,
      );
      continueFrom = `${new Date(oldest.createdAt).toISOString()}|${oldest.id}`;
    } else {
      continueFrom = `${since.toISOString()}|`;
    }
    return { ids, continueFrom, builtAt };
  }

  /** The chronological feed, and the loader the ranked feed pages through
   *  (`restrictToIds`). Public only so `FeedPage` can name its return type. */
  async getChronologicalFeed(
    userId: string,
    limit = 10,
    cursor?: string,
    communityId?: string,
    restrictToIds?: string[],
  ) {
    if (communityId) {
      const community = await this.prisma.community.findUnique({
        where: { id: communityId },
        select: {
          id: true,
          isPrivate: true,
          isCampusCommunity: true,
          collegeId: true,
          ownerId: true,
        },
      });
      if (community) {
        if (community.isCampusCommunity && community.collegeId) {
          const viewerCollegeId = await this.activeCollegeId(userId);
          if (viewerCollegeId !== community.collegeId) {
            return { posts: [], nextCursor: undefined };
          }
        }
        if (community.isPrivate) {
          const isOwner = userId && community.ownerId === userId;
          const isMember = userId
            ? await this.prisma.communityMember.findUnique({
                where: { userId_communityId: { userId, communityId } },
              })
            : null;
          if (!isOwner && !isMember) {
            return { posts: [], nextCursor: undefined };
          }
        }
      }
    }

    const excludedUserIds = userId
      ? await this.blocksService.getExcludedUserIds(userId)
      : [];

    // Compound keyset cursor: "<iso>__<postId>". The trailing post id is a
    // stable tiebreaker so two posts sharing an exact createdAt (same
    // millisecond) can never straddle a page boundary — one being skipped or
    // repeated. Legacy cursors (a bare ISO date, or a bare post id) still parse.
    let cursorDate: Date | undefined = undefined;
    let cursorId: string | undefined = undefined;
    if (typeof cursor === 'string' && cursor) {
      const delimiter = cursor.includes('|') ? '|' : '__';
      const [datePart, idPart] = cursor.split(delimiter);
      const parsed = new Date(datePart);
      if (!isNaN(parsed.getTime()) && datePart.includes('T')) {
        cursorDate = parsed;
        cursorId = idPart || undefined;
      } else {
        const cursorPost = await this.prisma.post.findUnique({
          where: { id: cursor },
          select: { createdAt: true, id: true },
        });
        if (cursorPost) {
          cursorDate = cursorPost.createdAt;
          cursorId = cursorPost.id;
        }
      }
    }

    const fetchLimit = limit + 1;

    const rawPosts = await this.prisma.$queryRaw<FeedSqlRow[]>`
      SELECT 
        p.id,
        p."authorId",
        p."communityId",
        p.text,
        p.mentions,
        p."likeCount",
        p."commentCount",
        p."createdAt",
        p."updatedAt",
        JSON_BUILD_OBJECT(
          'id', u.id,
          'username', u.username,
          'displayName', u."displayName",
          'avatar', u.avatar,
          'isCampusRep', u."isCampusRep",
          'collegeId', u."collegeId",
          'collegeName', col.name,
          'college', CASE WHEN col.id IS NOT NULL THEN JSON_BUILD_OBJECT('id', col.id, 'name', col.name) ELSE NULL END
        ) AS author,
        COALESCE(
          (
            SELECT JSON_AGG(
              JSON_BUILD_OBJECT(
                'id', m.id,
                'objectKey', m."objectKey",
                'width', m.width,
                'height', m.height,
                'mimeType', m."mimeType",
                'type', m.type,
                'placeholder', m.placeholder
              ) ORDER BY m."order" ASC, m."createdAt" ASC
            )
            FROM "Media" m 
            WHERE m."postId" = p.id
          ),
          '[]'::json
        ) AS media,
        COALESCE(
          (
            SELECT JSON_AGG(
              JSON_BUILD_OBJECT(
                'id', po.id,
                'text', po.text,
                'voteCount', po."voteCount",
                'position', po."position"
              )
              ORDER BY po."position", po.id
            )
            FROM "PollOption" po 
            WHERE po."postId" = p.id
          ),
          '[]'::json
        ) AS "pollOptions",
        CASE WHEN ${userId ? userId : ''}::text != '' THEN
          EXISTS(SELECT 1 FROM "PostLike" pl WHERE pl."userId" = ${userId || ''} AND pl."postId" = p.id)
        ELSE false END AS "isLiked",
        CASE WHEN ${userId ? userId : ''}::text != '' THEN
          EXISTS(SELECT 1 FROM "PostBookmark" pb WHERE pb."userId" = ${userId || ''} AND pb."postId" = p.id)
        ELSE false END AS "isBookmarked",
        CASE WHEN ${userId ? userId : ''}::text != '' THEN
          (SELECT pv."optionId" FROM "PollVote" pv WHERE pv."postId" = p.id AND pv."userId" = ${userId || ''} LIMIT 1)
        ELSE NULL END AS "userVotedOptionId",
        -- The community the post belongs to, taken from the join that was
        -- already here for the deleted-community filter. Without it the
        -- client had only a bare communityId and had to resolve the name
        -- against its own cached community list -- which is paginated to 30
        -- entries, so a post from the user's 31st community silently rendered
        -- with no tag at all. Now the tag travels with the post.
        CASE WHEN c.id IS NOT NULL THEN JSON_BUILD_OBJECT(
          'id', c.id,
          'name', c.name,
          'slug', c.slug,
          -- Both spellings: the column is avatarKey, but every community
          -- consumer on the client reads .avatar, so a row carrying only
          -- avatarKey rendered the letter placeholder instead of the picture.
          'avatar', c."avatarKey",
          'avatarKey', c."avatarKey",
          'color', c.color,
          'isPrivate', c."isPrivate",
          'isCampusCommunity', c."isCampusCommunity"
        ) ELSE NULL END AS community
      FROM "Post" p
      JOIN "User" u ON p."authorId" = u.id
      LEFT JOIN "College" col ON u."collegeId" = col.id
      LEFT JOIN "Community" c ON p."communityId" = c.id
      WHERE p."deletedAt" IS NULL
        -- The author must still be an available account. A user inside their
        -- 30-day deletion window is hidden from everyone, so their posts go
        -- with them; the posts themselves are deliberately NOT soft-deleted at
        -- request time, because recovery has to bring them back untouched.
        -- The join to "User" already exists, so this costs nothing extra.
        AND u."deletedAt" IS NULL
        AND (p."communityId" IS NULL OR c."deletedAt" IS NULL)
        ${
          communityId
            ? Prisma.sql`AND p."communityId" = ${communityId}`
            : userId
              ? Prisma.sql`AND (
                p."communityId" IS NULL 
                OR (
                  EXISTS (
                    SELECT 1 FROM "CommunityMember" cm 
                    WHERE cm."communityId" = p."communityId" 
                    AND cm."userId" = ${userId}
                  )
                  -- Same campus rule as the ranked feed and the read-time
                  -- checks: a membership row alone does not admit a campus
                  -- community's post once the viewer's affiliation has moved.
                  -- NULL (no active college) fails closed through COALESCE.
                  AND (
                    c."isCampusCommunity" = false
                    OR COALESCE(
                      c."collegeId" = ${activeAffiliationCollegeIdSql(Prisma.sql`${userId}`)},
                      false
                    )
                  )
                )
              )`
              : Prisma.sql`AND p."communityId" IS NULL`
        }
        ${
          cursorDate
            ? cursorId
              ? Prisma.sql`AND (p."createdAt" < ${cursorDate} OR (p."createdAt" = ${cursorDate} AND p.id < ${cursorId}))`
              : Prisma.sql`AND p."createdAt" < ${cursorDate}`
            : Prisma.empty
        }
        -- Also applies to the ranked feed's page loads (restrictToIds), so a
        -- post whose author turned private after the ranking was built drops
        -- out of the page rather than being served from the cached order.
        AND ${authorVisibilitySql(userId, 'p')}
        ${excludedUserIds.length > 0 ? Prisma.sql`AND p."authorId" NOT IN (${Prisma.join(excludedUserIds)})` : Prisma.empty}
        ${restrictToIds ? Prisma.sql`AND p.id IN (${Prisma.join(restrictToIds)})` : Prisma.empty}
      ORDER BY p."createdAt" DESC, p.id DESC
      LIMIT ${fetchLimit};
    `;

    let nextCursor: string | undefined = undefined;
    if (rawPosts.length > limit) {
      // Drop the look-ahead row, then continue from the LAST row returned:
      // the next page is strictly "after" its cursor, so a cursor taken from
      // the look-ahead row would skip that row forever.
      rawPosts.pop();
      const lastItem = rawPosts[rawPosts.length - 1];
      nextCursor = lastItem?.createdAt
        ? `${new Date(lastItem.createdAt).toISOString()}|${lastItem.id}`
        : undefined;
    }

    if (rawPosts.length === 0) {
      return { posts: [], nextCursor: undefined };
    }

    const formattedPosts = rawPosts.map((post) => {
      const isLiked = !!post.isLiked;
      const isBookmarked = !!post.isBookmarked;
      const likeCount = Number(post.likeCount ?? 0);
      const commentCount = Number(post.commentCount ?? 0);

      const media = (post.media || []).map(withMediaUrl);

      const pollOptions = post.pollOptions || [];
      const poll =
        pollOptions.length > 0
          ? buildPollView(
              post.text,
              pollOptions,
              (opt) => Number(opt.voteCount || 0),
              post.userVotedOptionId || null,
              userId,
            )
          : null;

      return {
        id: post.id,
        authorId: post.authorId,
        communityId: post.communityId,
        community: post.community || null,
        text: post.text,
        mentions: post.mentions || [],
        likeCount,
        likesCount: likeCount,
        commentCount,
        commentsCount: commentCount,
        createdAt: post.createdAt,
        updatedAt: post.updatedAt,
        author: post.author,
        media,
        pollOptions,
        poll,
        hasLiked: isLiked,
        isLiked: isLiked,
        isLikedByMe: isLiked,
        hasBookmarked: isBookmarked,
        isBookmarked: isBookmarked,
      };
    });

    await this.attachCanDelete(formattedPosts, userId);

    return {
      posts: formattedPosts,
      nextCursor,
    };
  }

  async getUserPosts(
    userId: string,
    username: string,
    limit = 10,
    cursor?: string,
  ) {
    const targetAuthor = await this.prisma.user.findUnique({
      where: { username: username.trim().toLowerCase() },
      select: { id: true },
    });
    if (!targetAuthor) return { posts: [], nextCursor: undefined };

    if (
      userId &&
      (await this.blocksService.isBlocked(userId, targetAuthor.id))
    ) {
      return { posts: [], nextCursor: undefined };
    }

    // Compound keyset cursor "<iso>__<postId>" — the id tiebreaker keeps posts
    // with an identical createdAt from straddling a page boundary. Legacy
    // bare-date / bare-id cursors still parse.
    let cursorDate: Date | undefined = undefined;
    let cursorId: string | undefined = undefined;
    if (typeof cursor === 'string' && cursor) {
      const delimiter = cursor.includes('|') ? '|' : '__';
      const [datePart, idPart] = cursor.split(delimiter);
      const parsed = new Date(datePart);
      if (!isNaN(parsed.getTime()) && datePart.includes('T')) {
        cursorDate = parsed;
        cursorId = idPart || undefined;
      } else {
        const cursorPost = await this.prisma.post.findUnique({
          where: { id: cursor },
          select: { createdAt: true, id: true },
        });
        if (cursorPost) {
          cursorDate = cursorPost.createdAt;
          cursorId = cursorPost.id;
        }
      }
    }

    const posts = await this.prisma.post.findMany({
      take: limit + 1,
      where: {
        deletedAt: null,
        authorId: targetAuthor.id,
        communityId: null, // STRICTLY ONLY PROFILE POSTS — NO COMMUNITY POSTS
        // A private author's profile shows nothing to a stranger: the same
        // empty page a user with no posts returns, so the client renders it
        // as it always has. (communityId is null here, so the rule reduces to
        // "author is public, the viewer, or followed by the viewer".)
        AND: [authorVisibilityWhere(userId)],
        ...(cursorDate
          ? cursorId
            ? {
                OR: [
                  { createdAt: { lt: cursorDate } },
                  { createdAt: cursorDate, id: { lt: cursorId } },
                ],
              }
            : { createdAt: { lt: cursorDate } }
          : {}),
      },
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      include: {
        author: {
          select: {
            id: true,
            username: true,
            displayName: true,
            isCampusRep: true,
            avatar: true,
            collegeId: true,
            college: { select: { id: true, name: true } },
            // Required by `presentAuthor`. A select that omits these renders a
            // deleted author's real name and photo.
            accountStatus: true,
            deletedAt: true,
          },
        },
        media: {
          orderBy: [{ order: 'asc' }, { id: 'asc' }],
          select: {
            id: true,
            objectKey: true,
            width: true,
            height: true,
            mimeType: true,
            type: true,
            placeholder: true,
          },
        },
        pollOptions: {
          orderBy: [{ position: 'asc' }, { id: 'asc' }],
          include: {
            _count: {
              select: { votes: true },
            },
          },
        },
        pollVotes: userId ? { where: { userId } } : false,
      },
    });

    let nextCursor: string | undefined = undefined;
    if (posts.length > limit) {
      // Continue from the last row actually returned, not the popped
      // look-ahead row (the next page is strictly after the cursor).
      posts.pop();
      const lastItem = posts[posts.length - 1];
      nextCursor = lastItem
        ? `${lastItem.createdAt.toISOString()}|${lastItem.id}`
        : undefined;
    }

    if (posts.length === 0) {
      return { posts: [], nextCursor: undefined };
    }

    const postIds = posts.map((p) => p.id);

    const [userLikes, userBookmarks] = await Promise.all([
      userId
        ? this.prisma.postLike.findMany({
            where: { userId, postId: { in: postIds } },
            select: { postId: true },
          })
        : [],
      userId
        ? this.prisma.postBookmark.findMany({
            where: { userId, postId: { in: postIds } },
            select: { postId: true },
          })
        : [],
    ]);

    const likedSet = new Set(userLikes.map((l) => l.postId));
    const bookmarkedSet = new Set(userBookmarks.map((b) => b.postId));

    const formattedPosts = posts.map((post) =>
      this.formatPost(post, likedSet, bookmarkedSet, userId),
    );

    await this.attachCanDelete(formattedPosts, userId);

    return {
      posts: formattedPosts,
      nextCursor,
    };
  }

  async likePost(postId: string, userId: string) {
    const [post, excludedUserIds] = await Promise.all([
      this.prisma.post.findUnique({ where: { id: postId } }),
      this.blocksService.getExcludedUserIds(userId),
    ]);
    if (!post || post.deletedAt || excludedUserIds.includes(post.authorId))
      throw new NotFoundException('Post not found');
    await this.assertCanViewPost(userId, post);

    const lockKey = `toggle:like:${userId}:${postId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      // Single round-trip: the INSERT ... ON CONFLICT and the counter increment
      // run as one atomic statement (a CTE), so we pay one backend↔DB round trip
      // instead of two. `inserted` reflects whether a new like row was created.
      const rows = await this.prisma.$queryRaw<
        Array<{ likeCount: number; inserted: number; version: bigint }>
      >`
        WITH ins AS (
          INSERT INTO "PostLike" ("userId", "postId", "createdAt")
          VALUES (${userId}, ${postId}, NOW())
          ON CONFLICT ("userId", "postId") DO NOTHING
          RETURNING 1
        )
        UPDATE "Post"
        SET "likeCount" = "likeCount" + (SELECT count(*)::int FROM ins)
        WHERE id = ${postId}
        RETURNING "likeCount", (SELECT count(*)::int FROM ins) AS inserted, (EXTRACT(EPOCH FROM clock_timestamp()) * 1000000)::bigint AS version
      `;
      const inserted = Number(rows?.[0]?.inserted ?? 0);
      const updatedCount = Number(rows?.[0]?.likeCount ?? post.likeCount);
      const version = likeVersion(rows?.[0]?.version);
      if (inserted === 1) {
        if (post.authorId !== userId) {
          this.prisma.user
            .findUnique({
              where: { id: userId },
              select: {
                id: true,
                displayName: true,
                username: true,
                avatar: true,
              },
            })
            .then((actor) => {
              if (actor) {
                const dto = this.notificationFactory.createLike(
                  actor,
                  post,
                  post.authorId,
                );
                this.notificationsService
                  .createNotification(dto)
                  .catch((err) => {
                    this.logger.warn('Failed to send like notification', err);
                  });
              }
            })
            .catch((err) => {
              this.logger.warn(
                'Failed to fetch actor for like notification',
                err,
              );
            });
        }

        // The liker is a target too, so their other signed-in devices
        // follow along; `liked` + `userId` let those devices update the heart,
        // and everyone else applies only the count.
        void this.domainEventService.emit(
          'post.liked',
          { postId, userId, liked: true, likeCount: updatedCount, version },
          [post.authorId, userId],
        );
      }

      return {
        success: true,
        postId,
        hasLiked: true,
        isLiked: true,
        isLikedByMe: true,
        likeCount: updatedCount,
        likesCount: updatedCount,
        version,
      };
    });
  }

  async unlikePost(postId: string, userId: string) {
    const post = await this.prisma.post.findUnique({ where: { id: postId } });
    if (!post || post.deletedAt)
      throw new NotFoundException('Post has been deleted');
    await this.assertCanViewPost(userId, post);

    // Share the SAME lock key as likePost so like/unlike for a given user+post
    // can never interleave. The decrement is tied to an atomic DELETE — it only
    // fires when this call actually removed a row, so concurrent/duplicate
    // unlikes can't double-decrement the counter, and the count is floored at 0.
    const lockKey = `toggle:like:${userId}:${postId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      // One atomic round-trip: DELETE the like and decrement the counter only if a
      // row was actually removed (floored at 0), via a single CTE statement.
      const rows = await this.prisma.$queryRaw<
        Array<{ likeCount: number; deleted: number; version: bigint }>
      >`
        WITH del AS (
          DELETE FROM "PostLike" WHERE "userId" = ${userId} AND "postId" = ${postId}
          RETURNING 1
        )
        UPDATE "Post"
        SET "likeCount" = GREATEST(0, "likeCount" - (SELECT count(*)::int FROM del))
        WHERE id = ${postId}
        RETURNING "likeCount", (SELECT count(*)::int FROM del) AS deleted, (EXTRACT(EPOCH FROM clock_timestamp()) * 1000000)::bigint AS version
      `;
      const deleted = Number(rows?.[0]?.deleted ?? 0);
      const updatedCount = Number(rows?.[0]?.likeCount ?? post.likeCount);
      const version = likeVersion(rows?.[0]?.version);
      if (deleted === 1) {
        void this.domainEventService.emit(
          'post.unliked',
          { postId, userId, liked: false, likeCount: updatedCount, version },
          [post.authorId, userId],
        );
      }

      return {
        success: true,
        postId,
        hasLiked: false,
        isLiked: false,
        isLikedByMe: false,
        likeCount: Math.max(0, updatedCount),
        likesCount: Math.max(0, updatedCount),
        version,
      };
    });
  }

  async deleteComment(commentId: string, userId: string) {
    const comment = await this.prisma.comment.findUnique({
      where: { id: commentId },
      include: {
        _count: { select: { replies: { where: { isDeleted: false } } } },
        // The comment's community is the community of the post it sits under —
        // comments carry no communityId of their own, so moderation rights have
        // to be resolved through the post.
        post: { select: { communityId: true } },
      },
    });

    if (!comment) throw new NotFoundException('Comment not found');
    if (comment.isDeleted)
      throw new NotFoundException('Comment already deleted');

    // Identical rule to posts, from the same authorizer — see its docblock.
    const authority = await this.contentDeletionAuthorizer.assertCanDelete(
      {
        actorId: userId,
        authorId: comment.authorId,
        communityId: comment.post?.communityId ?? null,
      },
      'comment',
    );

    // Captured before the update scrubs them.
    const originalAuthorId = comment.authorId;
    const originalText = comment.text || '';

    const hasActiveReplies = comment._count.replies > 0;

    await this.prisma.comment.update({
      where: { id: commentId },
      data: {
        isDeleted: true,
        deletedByUser: true,
        deletedAt: new Date(),
        // Scrub content and attribution — preserve only structural fields
        text: '',
        mentions: Prisma.DbNull,
        authorId: comment.authorId, // keep FK to avoid cascade issues
        likeCount: 0,
      },
    });

    // Always decrement. `addComment` increments unconditionally, so anything
    // conditional here drifts: deleting a comment that had replies used to leave
    // the count permanently one too high, while the client decremented anyway —
    // so the number changed on screen and then jumped back on the next refetch.
    //
    // A comment that survives as a structural placeholder is still not a comment
    // anyone wrote, and it is no longer rendered unless it is holding replies up,
    // so counting it would be wrong on its own terms.
    await this.prisma.post
      .update({
        where: { id: comment.postId },
        data: { commentCount: { decrement: 1 } },
      })
      .catch(() => {}); // best-effort — don't fail the whole operation

    // Remove all likes on this comment
    await this.prisma.commentLike
      .deleteMany({ where: { commentId } })
      .catch(() => {});

    void this.domainEventService.emit('comment.deleted', {
      commentId,
      postId: comment.postId,
      userId,
    });

    if (authority !== 'author') {
      this.notifyContentRemoved({
        actorId: userId,
        authorId: originalAuthorId,
        authority,
        contentType: 'comment',
        entityId: commentId,
        postId: comment.postId,
        communityId: comment.post?.communityId ?? null,
        preview: originalText,
      });
    }

    return { success: true, isDeleted: true, hasActiveReplies };
  }

  async likeComment(commentId: string, userId: string) {
    const comment = await this.prisma.comment.findUnique({
      where: { id: commentId },
    });
    if (!comment || comment.isDeleted)
      throw new NotFoundException('Comment has been deleted');

    const [post, excludedUserIds] = await Promise.all([
      this.prisma.post.findUnique({ where: { id: comment.postId } }),
      this.blocksService.getExcludedUserIds(userId),
    ]);
    if (!post || post.deletedAt)
      throw new NotFoundException('Post has been deleted');
    // Block in either direction with the comment's author or the post's author:
    // the comment (or the post under it) is invisible to this viewer.
    if (
      excludedUserIds.includes(post.authorId) ||
      (comment.authorId && excludedUserIds.includes(comment.authorId))
    ) {
      throw new NotFoundException('Comment has been deleted');
    }
    await this.assertCanViewPost(userId, post);

    const lockKey = `toggle:commentlike:${userId}:${commentId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      // One atomic round-trip: INSERT ... ON CONFLICT + increment via a single CTE
      // (never throws P2002, counter can't be double-incremented).
      const rows = await this.prisma.$queryRaw<
        Array<{ likeCount: number; inserted: number; version: bigint }>
      >`
        WITH ins AS (
          INSERT INTO "CommentLike" ("userId", "commentId", "createdAt")
          VALUES (${userId}, ${commentId}, NOW())
          ON CONFLICT ("userId", "commentId") DO NOTHING
          RETURNING 1
        )
        UPDATE "Comment"
        SET "likeCount" = "likeCount" + (SELECT count(*)::int FROM ins)
        WHERE id = ${commentId}
        RETURNING "likeCount", (SELECT count(*)::int FROM ins) AS inserted, (EXTRACT(EPOCH FROM clock_timestamp()) * 1000000)::bigint AS version
      `;
      const inserted = Number(rows?.[0]?.inserted ?? 0);
      const updated = {
        likeCount: Number(rows?.[0]?.likeCount ?? comment.likeCount),
      };
      const version = likeVersion(rows?.[0]?.version);

      if (inserted === 1) {
        if (comment.authorId !== userId) {
          this.prisma.user
            .findUnique({
              where: { id: userId },
              select: {
                id: true,
                displayName: true,
                username: true,
                avatar: true,
              },
            })
            .then((actor) => {
              if (actor) {
                const dto = this.notificationFactory.createCommentLike(
                  actor,
                  comment,
                  comment.authorId,
                );
                this.notificationsService
                  .createNotification(dto)
                  .catch((err) => {
                    this.logger.warn(
                      'Failed to send comment like notification',
                      err,
                    );
                  });
              }
            })
            .catch((err) => {
              this.logger.warn(
                'Failed to fetch actor for comment like notification',
                err,
              );
            });
        }

        // Carry the authoritative likeCount so post-room viewers apply an
        // absolute value (idempotent) rather than a relative bump.
        void this.domainEventService.emit('comment.liked', {
          commentId,
          postId: comment.postId,
          userId,
          liked: true,
          likeCount: updated.likeCount,
          version,
        });
      }

      // The count and version let the client reconcile from the response
      // instead of refetching the whole post (and its comment pages).
      return {
        success: true,
        commentId,
        hasLiked: true,
        isLiked: true,
        isLikedByMe: true,
        likeCount: updated.likeCount,
        likesCount: updated.likeCount,
        version,
      };
    });
  }

  async unlikeComment(commentId: string, userId: string) {
    const comment = await this.prisma.comment.findUnique({
      where: { id: commentId },
      include: { post: { select: { communityId: true, authorId: true } } },
    });
    if (!comment || comment.isDeleted)
      throw new NotFoundException('Comment has been deleted');
    await this.assertCanViewPost(userId, comment.post);

    // Same lock key as likeComment so like/unlike can't interleave; decrement is
    // tied to an atomic DELETE and floored at 0 (no double-decrement drift).
    const lockKey = `toggle:commentlike:${userId}:${commentId}`;

    return this.redisService.withLock(lockKey, 2000, async () => {
      // One atomic round-trip: DELETE + floored decrement via a single CTE.
      const rows = await this.prisma.$queryRaw<
        Array<{ likeCount: number; deleted: number; version: bigint }>
      >`
        WITH del AS (
          DELETE FROM "CommentLike" WHERE "userId" = ${userId} AND "commentId" = ${commentId}
          RETURNING 1
        )
        UPDATE "Comment"
        SET "likeCount" = GREATEST(0, "likeCount" - (SELECT count(*)::int FROM del))
        WHERE id = ${commentId}
        RETURNING "likeCount", (SELECT count(*)::int FROM del) AS deleted, (EXTRACT(EPOCH FROM clock_timestamp()) * 1000000)::bigint AS version
      `;
      const deleted = Number(rows?.[0]?.deleted ?? 0);
      const likeCount = Math.max(
        0,
        Number(rows?.[0]?.likeCount ?? comment.likeCount),
      );
      const version = likeVersion(rows?.[0]?.version);
      if (deleted === 1) {
        void this.domainEventService.emit('comment.unliked', {
          commentId,
          postId: comment.postId,
          userId,
          liked: false,
          likeCount,
          version,
        });
      }

      return {
        success: true,
        commentId,
        hasLiked: false,
        isLiked: false,
        isLikedByMe: false,
        likeCount,
        likesCount: likeCount,
        version,
      };
    });
  }

  async addComment(
    postId: string,
    authorId: string,
    text: string,
    parentId?: string,
    mentions?: MentionDto[],
  ) {
    // Every read the write depends on is independent of the others, so they go
    // out together: the post, the blocks, the parent comment and the mention
    // lookup used to be three sequential round-trips before the insert.
    const [post, excludedUserIds, parentComment, sanitizedMentions] =
      await Promise.all([
        this.prisma.post.findUnique({ where: { id: postId } }),
        this.blocksService.getExcludedUserIds(authorId),
        parentId
          ? this.prisma.comment.findUnique({ where: { id: parentId } })
          : Promise.resolve(null),
        // Re-derive the true mention set from the actual comment text before persisting.
        this.mentionsService.sanitize(text, mentions, authorId),
      ]);
    if (!post || post.deletedAt || excludedUserIds.includes(post.authorId))
      throw new NotFoundException('Post not found');
    await this.assertCanViewPost(authorId, post);

    if (parentId) {
      // The parent was accepted on trust: an id for a comment on a *different*
      // post was stored happily, producing a reply that belongs to a thread it
      // can never be rendered in (the tree builder finds no parent and promotes
      // it to a root on the wrong post). A deleted parent is refused too —
      // replying under a tombstone resurrects it as a visible placeholder.
      if (!parentComment || parentComment.postId !== postId) {
        throw new NotFoundException('Comment not found');
      }
      if (parentComment.isDeleted) {
        throw new BadRequestException('This comment has been deleted');
      }
      // Replying to someone you are blocked with (either direction) would
      // notify them and thread you under their comment.
      if (
        parentComment.authorId &&
        excludedUserIds.includes(parentComment.authorId)
      ) {
        throw new NotFoundException('Comment not found');
      }
    }

    // After every check above; may refuse the comment (enforce mode only).
    const screening = this.contentModeration
      ? await this.contentModeration.screen(
          {
            targetType: ModerationTargetType.COMMENT,
            field: 'text',
            authorId,
          },
          text,
        )
      : null;

    // A batch transaction rather than an interactive one: the two writes do not
    // depend on each other, and an interactive transaction holds a connection
    // across separate BEGIN / insert / update / COMMIT round-trips.
    const [comment] = await this.prisma.$transaction([
      this.prisma.comment.create({
        data: {
          postId,
          authorId,
          text,
          parentId,
          mentions:
            sanitizedMentions.length > 0 ? sanitizedMentions : undefined,
        },
        include: { author: { select: PostsService.COMMENT_AUTHOR_SELECT } },
      }),
      this.prisma.post.update({
        where: { id: postId },
        data: { commentCount: { increment: 1 } },
        select: { id: true },
      }),
    ]);

    // The comment is committed from here on. Everything below is a side
    // effect: a throw (e.g. from the notification factory) must not turn into
    // a failed request, or the idempotency interceptor releases the key and
    // the client's retry inserts a second comment. Each effect is isolated so
    // one failing does not skip the others.
    const attempt = (label: string, effect: () => void): void => {
      try {
        effect();
      } catch (err: unknown) {
        this.logger.warn(
          `addComment: ${label} failed for comment ${comment.id}: ${errorMessage(err)}`,
        );
      }
    };

    if (screening) await this.contentModeration?.settle(screening, comment.id);

    // The created row already carries the author, so reuse it for
    // notifications (one fewer query) and for the realtime payload below.
    const actor = comment.author;
    if (actor) {
      // 1. Notify parent comment author if replying to another comment
      attempt('reply notification', () => {
        if (
          parentComment &&
          parentComment.authorId &&
          parentComment.authorId !== authorId
        ) {
          const replyDto = this.notificationFactory.createCommentReply(
            actor,
            comment,
            post,
            parentComment.authorId,
          );
          this.notificationsService
            .createNotification(replyDto)
            .catch((err) => {
              this.logger.warn(
                'Failed to send comment reply notification',
                err,
              );
            });
        }
      });

      // 2. Notify post author (if distinct from commenter and parent comment author)
      attempt('post author notification', () => {
        if (
          post.authorId !== authorId &&
          (!parentComment || post.authorId !== parentComment.authorId)
        ) {
          const postDto = this.notificationFactory.createComment(
            actor,
            comment,
            post,
            post.authorId,
          );
          this.notificationsService.createNotification(postDto).catch((err) => {
            this.logger.warn('Failed to send comment notification', err);
          });
        }
      });

      // 3. Notify every uniquely @mentioned user (excludes anyone already
      // covered by the reply/post-author notifications above by design —
      // createNotification's own recipientId===actorId guard prevents
      // self-notifies, and a user can still legitimately get both a
      // "commented on your post" AND a "mentioned you" notification).
      attempt('mention notifications', () => {
        if (sanitizedMentions.length > 0) {
          this.mentionsWhoCanSeePost(sanitizedMentions, post)
            .then((mentions) =>
              this.mentionsService.persistAndNotify({
                mentions,
                sourceType: MentionSource.COMMENT,
                sourceId: comment.id,
                actor,
                entityType: NotificationEntityType.COMMENT,
                entityId: comment.id,
                contextText: text,
                extraMetadata: { postId },
              }),
            )
            .catch((err) =>
              this.logger.warn('Failed to process comment mentions', err),
            );
        }
      });
    }

    // Emit the fully-shaped comment so anyone viewing the post can insert it
    // live (deduped by id on the client). Same shape as a live comment from
    // getPostById so the client tree-builder handles it uniformly.
    attempt('realtime emit', () => {
      const eventComment = {
        ...comment,
        isDeleted: false,
        likeCount: comment.likeCount ?? 0,
        likesCount: comment.likeCount ?? 0,
        hasLiked: false,
        isLiked: false,
        isLikedByMe: false,
      };
      // Fire-and-forget: the emit is best effort once the row is committed.
      void this.domainEventService.emit('comment.created', {
        commentId: comment.id,
        postId,
        authorId,
        parentId,
        comment: eventComment,
      });
    });

    return comment;
  }

  /**
   * The post's `updatedAt`, for the controller's ETag/304 short-circuit.
   *
   * The viewer's access is checked here, before any 304 is possible: a
   * conditional request must not confirm that a post the viewer cannot see
   * still exists, nor let a cached ETag stand in for authorisation.
   */
  async getPostMeta(postId: string, userId: string) {
    const meta = await this.prisma.post.findUnique({
      where: { id: postId, deletedAt: null },
      select: {
        updatedAt: true,
        authorId: true,
        communityId: true,
        // What the access decision below needs, read with the post instead of
        // in a second round trip: the author's privacy fields for a personal
        // post, the community's access fields for one in a community. Only one
        // of them is consulted, exactly as `assertCanViewPost` chooses.
        author: { select: authorPrivacySelect(userId) },
        community: { select: PostsService.communityAccessSelect(userId) },
      },
    });
    if (!meta) return null;
    if (userId) {
      const excluded = await this.blocksService.getExcludedUserIds(userId);
      if (excluded.includes(meta.authorId)) {
        throw new NotFoundException('Post not found');
      }
    }
    // The same rule as `assertCanViewPost`, applied to the rows already in
    // hand. A missing author or community row refuses, so it fails closed.
    const visible = meta.communityId
      ? !!meta.community &&
        (await this.canViewCommunity(userId, meta.community))
      : !!meta.author &&
        accountContentVisibleTo(userId, meta.authorId, meta.author);
    if (!visible) throw new NotFoundException('Post not found');
    return { updatedAt: meta.updatedAt };
  }

  // Number of ROOT (top-level) comments returned per comment page. Every root is
  // returned together with its full descendant subtree, so a page is always a
  // set of complete threads — the frontend can concatenate pages and rebuild the
  // tree with no orphaned replies.
  private static readonly COMMENT_PAGE_ROOTS = 20;

  /**
   * Posts whose author is still a real, available account.
   *
   * ANDed into every post read below. A user who requests deletion is hidden
   * from everyone for the whole 30-day window — their posts have to go with
   * them, or the feed keeps serving content under a name whose profile already
   * 404s, which is exactly what was happening. Their posts are NOT soft-deleted
   * at request time, deliberately: recovery has to bring them back untouched,
   * so the hiding is a query concern rather than a data one.
   *
   * `deletedAt` is the column checked because it is the one the request stamps
   * and recovery clears, so recovering an account restores its posts with no
   * separate reconciliation step.
   */
  private static readonly AVAILABLE_AUTHOR = {
    author: { deletedAt: null },
  } as const;

  /**
   * Substitutes the tombstone for a deleted author.
   *
   * The second of two layers, and the reason both exist: the filter above stops
   * these posts being fetched, but there are seven author projections in this
   * file and any future eighth query that forgets the filter would serialize a
   * real name. This layer means the worst case of that mistake is a post that
   * should not be visible, rather than a deleted person's identity on screen.
   */
  private static presentAuthor<T extends { author?: unknown }>(row: T): T {
    const author = row?.author as UserIdentityLike | null | undefined;
    if (!author || !isUnavailableUser(author)) return row;
    return {
      ...row,
      author: {
        id: author.id,
        username: DELETED_USER_USERNAME,
        displayName: DELETED_USER_DISPLAY_NAME,
        avatar: null,
        isCampusRep: false,
        collegeId: null,
        college: null,
        isDeleted: true,
        profileAvailable: false,
      },
    };
  }

  private static readonly COMMENT_AUTHOR_SELECT = {
    id: true,
    username: true,
    displayName: true,
    isCampusRep: true,
    avatar: true,
    collegeId: true,
    college: { select: { id: true, name: true } },
    accountStatus: true,
    deletedAt: true,
  } as const;

  /**
   * Shape raw comment rows for the client: soft-deleted comments are scrubbed to
   * a structural placeholder (so the thread hierarchy is preserved without
   * leaking the original author/text), live comments get the viewer's like flag.
   */
  /**
   * Drops deleted comments that exist only as tombstones.
   *
   * A deleted comment is kept only when a live reply still hangs off it —
   * without the placeholder the tree would lose its shape and orphan those
   * replies. A deleted *leaf* serves no such purpose, and leaving it in meant a
   * thread slowly filled with "[deleted]" rows that could never be cleared, and
   * that `post.commentCount` did not count. Users saw "3 comments" above five
   * rows.
   *
   * Pruning runs bottom-up and repeats to a fixed point, because removing a
   * tombstone's last live descendant can turn its deleted parent into a leaf in
   * turn.
   */
  private pruneEmptyTombstones<
    T extends { id: string; parentId: string | null; isDeleted: boolean },
  >(rawComments: T[]): T[] {
    let survivors = rawComments;
    for (;;) {
      const parentsWithChildren = new Set(
        survivors.map((c) => c.parentId).filter(Boolean),
      );
      const next = survivors.filter(
        (c) => !c.isDeleted || parentsWithChildren.has(c.id),
      );
      if (next.length === survivors.length) return next;
      survivors = next;
    }
  }

  private shapeComments<
    T extends {
      id: string;
      postId: string;
      parentId: string | null;
      createdAt: Date;
      isDeleted: boolean;
      deletedByUser: boolean;
      removedByOwner: boolean;
      author?: UserIdentityLike | null;
    },
  >(rawComments: T[], likedCommentIds: Set<string>) {
    return this.pruneEmptyTombstones(rawComments).map((c) => {
      if (c.isDeleted) {
        return {
          id: c.id,
          postId: c.postId,
          parentId: c.parentId,
          createdAt: c.createdAt,
          isDeleted: true,
          deletedByUser: c.deletedByUser,
          removedByOwner: c.removedByOwner,
          text: null,
          author: null,
          authorId: null,
          likeCount: 0,
          hasLiked: false,
          isLiked: false,
          isLikedByMe: false,
        };
      }
      const liked = likedCommentIds.has(c.id);
      // A comment from someone inside their deletion window keeps its place in
      // the thread — pruning it would rewrite the conversation for everyone
      // else, the same objection that keeps chat history — but carries no
      // identity. Once the account is purged the comment becomes a tombstone
      // via the branch above; this covers the 30 days before that, when the
      // row still holds the real name and avatar.
      const author = c.author;
      const authorUnavailable = author ? isUnavailableUser(author) : false;

      return {
        ...c,
        ...(authorUnavailable
          ? {
              author: {
                id: author?.id,
                username: DELETED_USER_USERNAME,
                displayName: DELETED_USER_DISPLAY_NAME,
                avatar: null,
                isCampusRep: false,
                collegeId: null,
                college: null,
                isDeleted: true,
                profileAvailable: false,
              },
            }
          : {}),
        isDeleted: false,
        hasLiked: liked,
        isLiked: liked,
        isLikedByMe: liked,
      };
    });
  }

  /**
   * Fetch one page of a post's comments as complete threads: a keyset page of
   * root comments (ordered oldest-first to match the existing UI) plus every
   * descendant of those roots. Descendants are gathered iteratively level by
   * level (bounded by real thread depth — a handful of queries), which supports
   * arbitrary nesting without a recursive CTE. Does NOT validate the post — the
   * caller is responsible for that.
   *
   * The comments come back shaped but without `canDelete`: that needs the
   * post's community, which the caller already holds from its own read of the
   * post, and the caller may be able to answer it together with other rows
   * (see `withCanDelete`). Looking the community up here cost a second read of
   * the post row the caller had just made.
   */
  private async loadCommentPage(
    postId: string,
    userId: string,
    limit: number,
    cursorDate?: Date,
    cursorId?: string,
  ) {
    // Roots are ordered oldest-first with an id tiebreaker so equal-createdAt
    // roots can't straddle a page boundary (forward keyset: strictly "after"
    // the cursor).
    // Comments by a blocked author are excluded for THIS viewer only — the rows
    // stay in the table and other readers still see them normally. Filtering in
    // the query rather than after the fact keeps the keyset page size honest:
    // dropping rows post-hoc would return short pages and a cursor that skips.
    const rootWhere = await this.blocksService.injectBlockFilter(
      userId,
      {
        postId,
        parentId: null,
        ...(cursorDate
          ? cursorId
            ? {
                OR: [
                  { createdAt: { gt: cursorDate } },
                  { createdAt: cursorDate, id: { gt: cursorId } },
                ],
              }
            : { createdAt: { gt: cursorDate } }
          : {}),
      },
      'authorId',
    );

    const roots = await this.prisma.comment.findMany({
      where: rootWhere,
      orderBy: [{ createdAt: 'asc' }, { id: 'asc' }],
      take: limit + 1,
      include: { author: { select: PostsService.COMMENT_AUTHOR_SELECT } },
    });

    let nextCursor: string | undefined = undefined;
    if (roots.length > limit) {
      // Last root actually returned: the next page is strictly after it.
      roots.pop();
      const lastRoot = roots[roots.length - 1];
      nextCursor = lastRoot
        ? `${lastRoot.createdAt.toISOString()}|${lastRoot.id}`
        : undefined;
    }

    // Breadth-first descendant gathering. `parentId IN frontier` yields disjoint
    // sets each level (a comment has exactly one parent), so no node is fetched
    // twice; the depth cap is a defensive guard against pathological data.
    const all = [...roots];
    let frontier = roots.map((r) => r.id);
    let depth = 0;
    while (frontier.length > 0 && depth < 40) {
      const children = await this.prisma.comment.findMany({
        // Replies are filtered on the same basis. A reply whose parent was
        // filtered out is unreachable anyway, since the parent never enters
        // the frontier — so a blocked user's subtree disappears with them.
        //
        // `postId` is redundant for the result — createComment refuses a
        // parent on another post — but not for the plan: `parentId` has no
        // index, so without it every level scanned the whole Comment table.
        // With it, each level reads only this post's rows via
        // `(postId, createdAt)`.
        where: await this.blocksService.injectBlockFilter(
          userId,
          { postId, parentId: { in: frontier } },
          'authorId',
        ),
        orderBy: { createdAt: 'asc' },
        include: { author: { select: PostsService.COMMENT_AUTHOR_SELECT } },
      });
      if (children.length === 0) break;
      all.push(...children);
      frontier = children.map((c) => c.id);
      depth += 1;
    }

    const liveIds = all.filter((c) => !c.isDeleted).map((c) => c.id);
    const commentLikes =
      userId && liveIds.length > 0
        ? await this.prisma.commentLike.findMany({
            where: { userId, commentId: { in: liveIds } },
            select: { commentId: true },
          })
        : [];
    const likedSet = new Set(commentLikes.map((l) => l.commentId));

    // The shaped list is already flat: rows carry `parentId`, not nested
    // `replies`, so the walk over `replies` that used to be here only ever
    // visited this list, in this order.
    const flat = this.shapeComments(all, likedSet);
    return { flat, nextCursor };
  }

  /**
   * Adds `canDelete` to a loaded comment page, for a post in `communityId`.
   *
   * A scrubbed placeholder is already gone, so it is never deletable — and it
   * carries `authorId: null`, which must not reach the authorizer: for a
   * moderator it looks authors up with `userId: { in: [...] }`, and Prisma
   * rejects a null there, failing the whole page. Only live comments are asked.
   *
   * `extraItems` are asked in the same `canDeleteEach` call and answered in
   * the same order, after the comments. The authorizer decides each item on its
   * own, so batching changes the number of queries, never an answer.
   */
  private async withCanDelete<
    C extends { id: string; isDeleted: boolean; authorId: string | null },
  >(
    flat: C[],
    userId: string,
    communityId: string | null,
    extraItems: Array<{ authorId: string; communityId: string | null }> = [],
  ) {
    const live = flat.filter(
      (c): c is C & { authorId: string } => !c.isDeleted && c.authorId !== null,
    );
    const answers = await this.contentDeletionAuthorizer.canDeleteEach(userId, [
      // A comment has no community of its own — moderation rights come from
      // the post it sits under.
      ...live.map((c) => ({ authorId: c.authorId, communityId })),
      ...extraItems,
    ]);
    const deletableById = new Map(live.map((c, i) => [c.id, answers[i]]));
    // In place, as before: the page is this same array.
    const comments = flat.map((c) =>
      Object.assign(c, {
        canDelete: c.isDeleted ? false : (deletableById.get(c.id) ?? false),
      }),
    );
    return { comments, extraAnswers: answers.slice(live.length) };
  }

  /** A comment page ready to send, for a post whose community is known. */
  private async fetchCommentPage(
    postId: string,
    userId: string,
    communityId: string | null,
    limit: number,
    cursorDate?: Date,
    cursorId?: string,
  ) {
    const { flat, nextCursor } = await this.loadCommentPage(
      postId,
      userId,
      limit,
      cursorDate,
      cursorId,
    );
    const { comments } = await this.withCanDelete(flat, userId, communityId);
    return { comments, nextCursor };
  }

  /**
   * Public paginated comments endpoint — used to load pages beyond the first
   * (which is embedded in getPostById for instant first paint).
   */
  async getComments(
    postId: string,
    userId: string,
    limit = PostsService.COMMENT_PAGE_ROOTS,
    cursor?: string,
  ) {
    const post = await this.prisma.post.findUnique({
      // A private author's post answers like a missing one, from the same
      // query: the comment list must not outlast the post's own visibility.
      where: {
        id: postId,
        deletedAt: null,
        AND: [authorVisibilityWhere(userId)],
      },
      select: {
        id: true,
        authorId: true,
        // Handed to the comment page, which needs it for `canDelete` and
        // would otherwise read this same post row a second time to get it.
        communityId: true,
        community: {
          select: PostsService.communityAccessSelect(userId),
        },
      },
    });
    if (!post) throw new NotFoundException('Post not found');
    if (
      post.community &&
      !(await this.canViewCommunity(userId, post.community))
    ) {
      throw new NotFoundException('Post not found');
    }
    if (userId) {
      if (await this.blocksService.isBlocked(userId, post.authorId)) {
        throw new NotFoundException('Post not found');
      }
    }

    // Compound keyset cursor "<iso>|<commentId>" or legacy "<iso>__<commentId>"
    let cursorDate: Date | undefined = undefined;
    let cursorId: string | undefined = undefined;
    if (typeof cursor === 'string' && cursor) {
      const delimiter = cursor.includes('|') ? '|' : '__';
      const [datePart, idPart] = cursor.split(delimiter);
      const parsed = new Date(datePart);
      if (!isNaN(parsed.getTime()) && datePart.includes('T')) {
        cursorDate = parsed;
        cursorId = idPart || undefined;
      } else {
        const cursorComment = await this.prisma.comment.findUnique({
          where: { id: cursor },
          select: { createdAt: true, id: true },
        });
        if (cursorComment) {
          cursorDate = cursorComment.createdAt;
          cursorId = cursorComment.id;
        }
      }
    }

    return this.fetchCommentPage(
      postId,
      userId,
      post.communityId,
      limit,
      cursorDate,
      cursorId,
    );
  }

  async getPostById(postId: string, userId: string) {
    // Single parallel burst: block exclusions, core post, media, first comment
    // page (roots + their subtrees), and the viewer's like/bookmark state.
    const [excludedUserIds, post, media, commentPage, postLike, postBookmark] =
      await Promise.all([
        userId
          ? this.blocksService.getExcludedUserIds(userId)
          : Promise.resolve([] as string[]),
        // `findFirst`, not `findUnique`: the author-availability filter is a
        // relation condition, which a unique lookup cannot express. A post whose
        // author is mid-deletion must 404 exactly like their profile does.
        this.prisma.post.findFirst({
          where: {
            id: postId,
            deletedAt: null,
            ...PostsService.AVAILABLE_AUTHOR,
            // A private author's own post is a 404 for anyone who does not
            // follow them. Done in this query, not after it, so the check
            // costs no round trip and the answer is the missing-post one.
            AND: [authorVisibilityWhere(userId)],
          },
          include: {
            author: {
              select: {
                id: true,
                username: true,
                displayName: true,
                avatar: true,
                isCampusRep: true,
                collegeId: true,
                college: { select: { id: true, name: true } },
                accountStatus: true,
                deletedAt: true,
              },
            },
            /**
             * The same community fields the feed's SQL emits.
             *
             * This selected only id/name/deletedAt, so a post opened on its
             * own detail route carried no avatar and no colour — and the
             * community badge on the author's picture fell back to the name's
             * first letter on the default primary blue. The identical post in
             * the feed rendered the real icon, because `getFeed` builds a full
             * community object. Same post, two different badges, depending on
             * which screen you were looking at.
             *
             * `avatar` is emitted alongside `avatarKey` for the same reason
             * the feed query does it: the column is `avatarKey`, and consumers
             * read `.avatar`.
             */
            community: {
              select: {
                id: true,
                name: true,
                slug: true,
                avatarKey: true,
                color: true,
                isPrivate: true,
                isCampusCommunity: true,
                deletedAt: true,
                // Access decision inputs; stripped before the response.
                collegeId: true,
                ownerId: true,
                members: {
                  where: { userId: userId || '' },
                  select: { userId: true },
                  take: 1,
                },
              },
            },
            pollOptions: {
              orderBy: [{ position: 'asc' }, { id: 'asc' }],
              include: { _count: { select: { votes: true } } },
            },
            pollVotes: userId ? { where: { userId } } : false,
          },
        }),
        this.prisma.media.findMany({
          where: { postId },
          orderBy: [{ order: 'asc' }, { id: 'asc' }],
        }),
        // Root-paginated first page — no longer silently capped at 50 flat rows;
        // subsequent pages load via getComments(). Each page is a set of complete
        // threads so the client can concatenate and rebuild the tree safely.
        // Read alongside the post; `canDelete` is added once the post's own
        // community is known, in the same authorizer call as the post's.
        this.loadCommentPage(postId, userId, PostsService.COMMENT_PAGE_ROOTS),
        userId
          ? this.prisma.postLike.findUnique({
              where: { userId_postId: { userId, postId } },
            })
          : Promise.resolve(null),
        userId
          ? this.prisma.postBookmark.findUnique({
              where: { userId_postId: { userId, postId } },
            })
          : Promise.resolve(null),
      ]);

    if (
      !post ||
      post.deletedAt ||
      (post.community && post.community.deletedAt) ||
      (excludedUserIds.length > 0 && excludedUserIds.includes(post.authorId))
    ) {
      throw new NotFoundException('Post not found');
    }
    // Private / foreign-campus communities: a post id alone is not access.
    // (The comments and media fetched above are discarded on refusal.)
    if (
      post.community &&
      !(await this.canViewCommunity(userId, post.community))
    ) {
      throw new NotFoundException('Post not found');
    }

    const commentsNextCursor = commentPage.nextCursor;
    const isLiked = !!postLike;
    const isBookmarked = !!postBookmark;

    const formattedMedia = (media || []).map(withMediaUrl);

    // `poll` is not a column, so there is no stored poll to prefer here; it is
    // built from the options whenever there are any. This path counts votes
    // from `_count` first, unlike the list paths.
    const pollOptions = post.pollOptions || [];
    const poll =
      pollOptions.length > 0
        ? buildPollView(
            post.text,
            pollOptions,
            (opt) => Number(opt.voteCount ?? opt._count?.votes ?? 0),
            Array.isArray(post.pollVotes) && post.pollVotes.length > 0
              ? post.pollVotes[0]?.optionId
              : null,
            userId,
          )
        : null;

    // One authorizer call for the comments and the post: in a community each
    // call reads the community and the viewer's membership, and the two
    // answers do not depend on each other. Reached only after the refusals
    // above, so a post the viewer may not see costs none of it.
    const {
      comments: shapedComments,
      extraAnswers: [canDeleteThis],
    } = await this.withCanDelete(
      commentPage.flat,
      userId,
      post.communityId ?? null,
      [{ authorId: post.authorId, communityId: post.communityId ?? null }],
    );

    return {
      // Second layer, as in `formatPost`: the query already refuses a post
      // whose author is unavailable, so reaching here with one means a filter
      // was missed — and the consequence should be a post that leaks nothing,
      // not a deleted person's name and photograph.
      ...PostsService.presentAuthor(post),
      // `avatar` mirrors `avatarKey`, exactly as the feed's SQL does it — the
      // column is `avatarKey` and every community consumer on the client reads
      // `.avatar`. Prisma's `select` cannot alias, so it is added here.
      // Listed field by field: the owner / college / membership columns
      // selected for the access check above are not response data.
      community: post.community
        ? {
            id: post.community.id,
            name: post.community.name,
            slug: post.community.slug,
            avatarKey: post.community.avatarKey,
            color: post.community.color,
            isPrivate: post.community.isPrivate,
            isCampusCommunity: post.community.isCampusCommunity,
            deletedAt: post.community.deletedAt,
            avatar: post.community.avatarKey,
          }
        : null,
      canDelete: canDeleteThis,
      media: formattedMedia,
      pollOptions,
      poll,
      comments: shapedComments,
      commentsNextCursor,
      likeCount: post.likeCount,
      likesCount: post.likeCount,
      commentCount: post.commentCount,
      commentsCount: post.commentCount,
      hasLiked: isLiked,
      isLiked,
      isLikedByMe: isLiked,
      hasBookmarked: isBookmarked,
      isBookmarked,
    };
  }

  async bookmarkPost(postId: string, userId: string) {
    const [post, excludedUserIds] = await Promise.all([
      this.prisma.post.findUnique({ where: { id: postId } }),
      this.blocksService.getExcludedUserIds(userId),
    ]);
    if (!post || post.deletedAt)
      throw new NotFoundException('Post has been deleted');
    if (excludedUserIds.includes(post.authorId))
      throw new NotFoundException('Post not found');
    await this.assertCanViewPost(userId, post);

    await this.prisma.postBookmark.upsert({
      where: { userId_postId: { userId, postId } },
      update: {},
      create: { userId, postId },
    });

    void this.domainEventService.emit('post.saved', { postId, userId }, [
      userId,
    ]);
    return { success: true };
  }

  async unbookmarkPost(postId: string, userId: string) {
    const existing = await this.prisma.postBookmark.findUnique({
      where: { userId_postId: { userId, postId } },
    });
    if (existing) {
      await this.prisma.postBookmark.delete({
        where: { userId_postId: { userId, postId } },
      });
      void this.domainEventService.emit('post.unsaved', { postId, userId }, [
        userId,
      ]);
    }
    return { success: true };
  }

  async getBookmarks(userId: string, limit = 10, cursor?: string) {
    // A bookmark saved before a block stays in the table (historical data is
    // never deleted on block) but must stop resolving for the viewer, so the
    // exclusion is applied to the joined post rather than to the bookmark row.
    const postFilter = await this.blocksService.injectBlockFilter(
      userId,
      // Same reasoning as the block exclusion beside it: the bookmark row stays
      // (historical data is never deleted), but it must stop resolving while
      // its author is inside their deletion window.
      { deletedAt: null, ...PostsService.AVAILABLE_AUTHOR },
      'authorId',
    );
    // Bookmarks of posts in a community the viewer can no longer see (left or
    // removed from a private one, college changed, community deleted) stop
    // resolving, exactly as they would in the feed. So does a bookmark of a
    // post whose author has since gone private and is not followed by the
    // viewer; the row stays, and it resolves again if the follow is restored.
    const visibility = await this.communityVisibilityWhere(userId);
    // Compound keyset cursor "<iso>__<postId>" — postId is unique within a
    // user's bookmarks, so it's a stable tiebreaker for equal createdAt.
    let cursorDate: Date | undefined = undefined;
    let cursorPostId: string | undefined = undefined;
    if (typeof cursor === 'string' && cursor) {
      const delimiter = cursor.includes('|') ? '|' : '__';
      const [datePart, idPart] = cursor.split(delimiter);
      const parsed = new Date(datePart);
      if (!isNaN(parsed.getTime()) && datePart.includes('T')) {
        cursorDate = parsed;
        cursorPostId = idPart || undefined;
      } else {
        const cursorBookmark = await this.prisma.postBookmark.findFirst({
          where: { userId, postId: cursor },
          select: { createdAt: true, postId: true },
        });
        if (cursorBookmark) {
          cursorDate = cursorBookmark.createdAt;
          cursorPostId = cursorBookmark.postId;
        }
      }
    }

    const bookmarks = await this.prisma.postBookmark.findMany({
      where: {
        userId,
        post: { AND: [postFilter, visibility, authorVisibilityWhere(userId)] },
        ...(cursorDate
          ? cursorPostId
            ? {
                OR: [
                  { createdAt: { lt: cursorDate } },
                  { createdAt: cursorDate, postId: { lt: cursorPostId } },
                ],
              }
            : { createdAt: { lt: cursorDate } }
          : {}),
      },
      take: limit + 1,
      orderBy: [{ createdAt: 'desc' }, { postId: 'desc' }],
      include: {
        post: {
          include: {
            author: {
              select: {
                id: true,
                username: true,
                displayName: true,
                avatar: true,
                isCampusRep: true,
                collegeId: true,
                college: { select: { id: true, name: true } },
                accountStatus: true,
                deletedAt: true,
              },
            },
            media: { orderBy: [{ order: 'asc' }, { id: 'asc' }] },
            pollOptions: {
              orderBy: [{ position: 'asc' }, { id: 'asc' }],
              include: { _count: { select: { votes: true } } },
            },
            pollVotes: userId ? { where: { userId } } : false,
          },
        },
      },
    });

    let nextCursor: string | undefined = undefined;
    if (bookmarks.length > limit) {
      // Continue from the last bookmark actually returned, not the popped
      // look-ahead row (the next page is strictly after the cursor).
      bookmarks.pop();
      const lastItem = bookmarks[bookmarks.length - 1];
      nextCursor = lastItem
        ? `${lastItem.createdAt.toISOString()}|${lastItem.postId}`
        : undefined;
    }

    if (bookmarks.length === 0) {
      return { posts: [], nextCursor: undefined };
    }

    const postIds = bookmarks.map((b) => b.postId).filter(Boolean);

    const userLikes = await this.prisma.postLike.findMany({
      where: { userId, postId: { in: postIds } },
      select: { postId: true },
    });

    const likedSet = new Set(userLikes.map((l) => l.postId));
    const bookmarkedSet = new Set(postIds);

    const formattedPosts = bookmarks
      .map((b) => {
        if (!b.post || b.post.deletedAt) return null;
        return this.formatPost(b.post, likedSet, bookmarkedSet, userId);
      })
      .filter((p) => p !== null);

    await this.attachCanDelete(formattedPosts, userId);
    return { posts: formattedPosts, nextCursor };
  }

  async voteInPoll(
    postId: string,
    userId: string,
    dto: { optionId?: string; indices?: number[]; index?: number },
  ) {
    const [post, excludedUserIds] = await Promise.all([
      this.prisma.post.findUnique({
        where: { id: postId },
        include: {
          pollOptions: {
            orderBy: [{ position: 'asc' }, { id: 'asc' }],
            include: {
              _count: { select: { votes: true } },
            },
          },
        },
      }),
      this.blocksService.getExcludedUserIds(userId),
    ]);

    if (!post || post.deletedAt || excludedUserIds.includes(post.authorId)) {
      throw new NotFoundException('Post not found');
    }
    await this.assertCanViewPost(userId, post);

    const pollOptions = post.pollOptions || [];
    if (pollOptions.length === 0) {
      throw new NotFoundException('Poll not found for this post');
    }

    // In the author's order, as every read path returns them, so an index a
    // client sends names the option it showed at that place.
    const sortedOptions = sortPollOptions(pollOptions);

    let targetOption: (typeof sortedOptions)[number] | undefined;
    if (dto.optionId) {
      targetOption = sortedOptions.find((o) => o.id === dto.optionId);
    } else if (Array.isArray(dto.indices) && dto.indices.length > 0) {
      const idx = dto.indices[0];
      targetOption = sortedOptions[idx];
    } else if (typeof dto.index === 'number') {
      targetOption = sortedOptions[dto.index];
    }

    if (!targetOption) {
      throw new BadRequestException('Invalid poll option selected');
    }
    const chosenOption = targetOption;

    const lockKey = `toggle:pollvote:${userId}:${postId}`;

    /** The poll as it stands, for this voter. */
    const currentPoll = async (votedOptionId: string) => {
      const fresh = await this.prisma.pollOption.findMany({
        where: { postId },
        orderBy: [{ position: 'asc' }, { id: 'asc' }],
      });
      return buildPollView(
        post.text,
        fresh,
        (opt) => Number(opt.voteCount ?? 0),
        votedOptionId,
        userId,
      );
    };

    return this.redisService.withLock(lockKey, 3000, async () => {
      // A vote already cast (a second tap, another device, a retry after a
      // lost response) is answered with the poll as it is, showing the vote
      // that counts. It used to be a 400, which the client rolled back into
      // "not voted" although the vote stood.
      const existingVote = await this.prisma.pollVote.findUnique({
        where: { postId_userId: { postId, userId } },
        select: { optionId: true },
      });
      if (existingVote) {
        return {
          success: true,
          changed: false,
          postId,
          poll: await currentPoll(existingVote.optionId),
        };
      }

      try {
        await this.prisma.$transaction([
          this.prisma.pollVote.create({
            data: {
              postId,
              optionId: chosenOption.id,
              userId,
            },
          }),
          this.prisma.pollOption.update({
            where: { id: chosenOption.id },
            data: { voteCount: { increment: 1 } },
          }),
        ]);
      } catch (err) {
        // The lock is best effort: a vote that raced past it meets the
        // (postId, userId) unique constraint, and the first vote stands.
        if (
          err instanceof Prisma.PrismaClientKnownRequestError &&
          err.code === 'P2002'
        ) {
          const standing = await this.prisma.pollVote.findUnique({
            where: { postId_userId: { postId, userId } },
            select: { optionId: true },
          });
          if (standing) {
            return {
              success: true,
              changed: false,
              postId,
              poll: await currentPoll(standing.optionId),
            };
          }
        }
        throw err;
      }

      const updatedPoll = await currentPoll(chosenOption.id);

      // Everyone looking at the post sees the new counts, and only the
      // counts. This used to send the whole poll as the voter sees it (their
      // id, their option, `myVotes`): every viewer's app merged that in and
      // showed the poll as if THEY had voted, for the option someone else
      // picked, and the event told every viewer who voted for what.
      void this.domainEventService.emit(
        'post.pollVoted',
        {
          postId,
          poll: {
            options: updatedPoll.options,
            totalVotes: updatedPoll.totalVotes,
          },
        },
        [userId],
      );

      return {
        success: true,
        changed: true,
        postId,
        poll: updatedPoll,
      };
    });
  }
}
