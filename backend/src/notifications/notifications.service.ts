import {
  Injectable,
  Logger,
  NotFoundException,
  OnModuleInit,
  Optional,
} from '@nestjs/common';
import { EventEmitter2, OnEvent } from '@nestjs/event-emitter';
import { PrismaService } from '../prisma/prisma.service';
import {
  DomainEventService,
  DomainEventPayload,
} from '../events/domain-event.service';
import { CreateNotificationDto } from './notification.factory';
import {
  Notification,
  NotificationPreferences,
  NotificationType,
  Prisma,
} from '@prisma/client';
import { ConfigService } from '@nestjs/config';
import { RedisService } from '../redis/redis.service';
import { BlocksService } from '../users/blocks.service';
import Redis from 'ioredis';
import { errorMessage } from '../common/utils/error.util';
import { detach } from '../common/utils/detach.util';
import { stringField } from '../common/utils/type-guards.util';
import { isJsonObject } from '../common/utils/json.util';
import { PushDispatcherService } from '../push/push-dispatcher.service';
import { MessagePushJob } from '../push/push.types';

/**
 * The push job for a chat-message notification dto, or null.
 *
 * Reads the INTERNAL conversation id the factory records; an Instant Match
 * message carries none and is never pushed.
 */
function messagePushJob(dto: CreateNotificationDto): MessagePushJob | null {
  const conversationId = stringField(dto.metadata, 'internalId');
  if (!dto.actorId || !conversationId) return null;
  if (stringField(dto.metadata, 'chatType') === 'instant') return null;
  return {
    recipientId: dto.recipientId,
    conversationId,
    senderId: dto.actorId,
  };
}

/** A notification row with the actor it is shown with, as it is emitted. */
type PopulatedNotification = Notification & {
  actor?: {
    id: string;
    username: string;
    displayName: string | null;
    avatar: string | null;
    /** Follow rows only: whether the recipient follows the actor back. */
    isFollowing?: boolean;
  } | null;
};

type LifecycleStatus =
  'PENDING' | 'ACCEPTED' | 'DECLINED' | 'CANCELLED' | 'EXPIRED';

@Injectable()
export class NotificationsService implements OnModuleInit {
  /**
   * Notifications worth showing.
   *
   * Nothing from an account that no longer exists. Unlike a chat message or a
   * comment — which belong to a conversation the other person still owns — a
   * notification has no standalone value once its actor is gone: "Deleted User
   * liked your post" is noise, and during the 30-day window it is a reminder of
   * somebody every other surface has stopped showing.
   *
   * System notifications carry a null actor and are kept, which is what the
   * first branch preserves.
   *
   * Shared between the list and the unread count deliberately. Those two have
   * to agree exactly or the bell shows a number the list can never clear — a
   * failure this file has already been bitten by once, over the MESSAGE type.
   */
  private static readonly AVAILABLE_ACTOR: Prisma.NotificationWhereInput = {
    OR: [{ actorId: null }, { actor: { deletedAt: null } }],
  };

  /**
   * What the recipient may see: AVAILABLE_ACTOR, and nothing from anyone they
   * are blocked with in either direction (FEAT-25). Delivery already stops at
   * a block; this hides what arrived before it. SYSTEM rows stay, exactly as
   * delivery exempts them. Shared by the list and the unread count, which
   * must agree.
   */
  private async visibleTo(
    userId: string,
  ): Promise<Prisma.NotificationWhereInput[]> {
    const blocked = await this.blocksService.getExcludedUserIds(userId);
    if (blocked.length === 0) return [NotificationsService.AVAILABLE_ACTOR];
    return [
      NotificationsService.AVAILABLE_ACTOR,
      {
        OR: [
          { type: NotificationType.SYSTEM },
          { actorId: null },
          { actorId: { notIn: blocked } },
        ],
      },
    ];
  }

  /** The cached bell count; absent means the next read counts the table. */
  private unreadKey(userId: string): string {
    return `notifications:unread:v2:${userId}`;
  }

  /**
   * Forgets the cached count and pushes a fresh one, counted from the table
   * with today's blocks applied. For changes the counter cannot follow one
   * row at a time, such as a block hiding a whole person's notifications.
   */
  async recountUnread(userId: string): Promise<void> {
    if (this.redis) {
      await this.redis.del(this.unreadKey(userId)).catch(() => 0);
    }
    await this.emitUnreadCount(userId);
  }

  /**
   * One step of the bell count, taken only when a row really changed state
   * (FEAT-12). The counter used to move on every write: a repeat like or
   * follow on an unread row counted it twice, and a repeated or concurrent
   * read or delete took it off twice.
   */
  private async countBecameUnread(recipientId: string): Promise<void> {
    const newCount = await this.incrementUnreadCount(recipientId);
    await this.emitUnreadCount(recipientId, newCount ?? undefined);
  }

  private readonly logger = new Logger('NOTIF');
  private redis: Redis | null = null;

  constructor(
    private readonly prisma: PrismaService,
    private readonly domainEventService: DomainEventService,
    private readonly configService: ConfigService,
    private readonly redisService: RedisService,
    private readonly eventEmitter: EventEmitter2,
    private readonly blocksService: BlocksService,
    // Optional so a spec that builds this service by hand needs no push stub;
    // in the app it is always provided by PushModule.
    @Optional() private readonly pushDispatcher?: PushDispatcherService,
  ) {
    this.redis = this.redisService.getClient();
    if (this.redis) {
      this.logger.log('Redis connected for Notifications Service');
    }
  }

  onModuleInit() {
    // A block hides everything either person sent the other (visibleTo), and
    // an unblock shows it again: each side's bell is recounted. The event is
    // published once per side, addressed to that side.
    for (const type of ['user:blocked', 'user:unblocked']) {
      this.eventEmitter.on(type, (payload: DomainEventPayload) =>
        detach('notification listener', async () => {
          for (const userId of payload.targetUserIds ?? []) {
            await this.recountUnread(userId);
          }
        }),
      );
    }

    // Follow notifications are now handled by BullMQ (NotificationsProcessor).
    // The follow.created event is still emitted for real-time socket broadcasts
    // (presence updates, feed invalidation) but notification creation is decoupled.

    // Unfollow: cancel notification when user unfollows
    this.eventEmitter.on('follow.deleted', (payload: DomainEventPayload) =>
      detach('notification listener', async () => {
        const followerId = stringField(payload.data, 'followerId');
        const followingId = stringField(payload.data, 'followingId');
        if (!followerId || !followingId) return;
        await this.cancelNotificationByCriteria({
          recipientId: followingId,
          actorId: followerId,
          entityId: followerId,
          type: NotificationType.FOLLOW,
        }).catch((err) =>
          this.logger.warn('Failed to reconcile follow.deleted event', err),
        );
      }),
    );

    // 2. Post Like / Unlike Reconciliation
    this.eventEmitter.on('post.unliked', (payload: DomainEventPayload) =>
      detach('notification listener', async () => {
        const postId = stringField(payload.data, 'postId');
        const userId = stringField(payload.data, 'userId');
        if (!postId || !userId) return;
        const post = await this.prisma.post.findUnique({
          where: { id: postId },
          select: { authorId: true },
        });
        if (post && post.authorId !== userId) {
          await this.cancelNotificationByCriteria({
            recipientId: post.authorId,
            actorId: userId,
            entityId: postId,
            type: NotificationType.LIKE,
          }).catch((err) =>
            this.logger.warn('Failed to reconcile post.unliked event', err),
          );
        }
      }),
    );

    // 3. Comment Like / Unlike Reconciliation
    this.eventEmitter.on('comment.unliked', (payload: DomainEventPayload) =>
      detach('notification listener', async () => {
        const commentId = stringField(payload.data, 'commentId');
        const userId = stringField(payload.data, 'userId');
        if (!commentId || !userId) return;
        const comment = await this.prisma.comment.findUnique({
          where: { id: commentId },
          select: { authorId: true },
        });
        if (comment && comment.authorId !== userId) {
          await this.cancelNotificationByCriteria({
            recipientId: comment.authorId,
            actorId: userId,
            entityId: commentId,
            type: NotificationType.COMMENT_LIKE,
          }).catch((err) =>
            this.logger.warn('Failed to reconcile comment.unliked event', err),
          );
        }
      }),
    );
  }

  /**
   * Atomically increments the unread count — but ONLY if the key already exists.
   * Uses a Lua script (identical approach to decrementUnreadCount) to ensure
   * the EXISTS check and the INCR happen in a single atomic Redis round-trip,
   * eliminating the TOCTOU race that the previous EXISTS+INCR pipeline had.
   * Returns the new count if incremented, or null if the key was absent.
   */
  private async incrementUnreadCount(userId: string): Promise<number | null> {
    if (!this.redis) return null;
    const redisKey = this.unreadKey(userId);
    // Lua: only increment if the key exists (non-false GET means key present)
    const luaScript = `
      local v = redis.call('GET', KEYS[1])
      if v == false then return nil end
      return redis.call('INCR', KEYS[1])
    `;
    try {
      // The script returns an integer or nil, which ioredis gives as a
      // number or null.
      const result = await this.redis.eval(luaScript, 1, redisKey);
      return typeof result === 'number' ? result : null;
    } catch (err) {
      this.logger.error('Failed to increment unread count in Redis', err);
      return null;
    }
  }

  /**
   * Decrements unread count using a Lua script so the whole read-check-decr
   * is atomic in a single round-trip.
   * Returns the new count if decremented, or null.
   */
  private async decrementUnreadCount(userId: string): Promise<number | null> {
    if (!this.redis) return null;
    const redisKey = this.unreadKey(userId);
    // Lua: only decrement if the key exists and value > 0.
    const luaScript = `
      local v = redis.call('GET', KEYS[1])
      if v == false then return nil end
      local n = tonumber(v)
      if n == nil or n <= 0 then return 0 end
      return redis.call('DECR', KEYS[1])
    `;
    try {
      // The script returns an integer or nil, which ioredis gives as a
      // number or null.
      const result = await this.redis.eval(luaScript, 1, redisKey);
      return typeof result === 'number' ? result : null;
    } catch (err) {
      this.logger.error('Failed to decrement unread count in Redis', err);
      return null;
    }
  }

  private async setUnreadCountZero(userId: string) {
    if (!this.redis) return;
    const redisKey = `notifications:unread:v2:${userId}`;
    try {
      await this.redis.set(redisKey, '0', 'EX', 3600);
    } catch (err) {
      this.logger.error('Failed to set unread count to 0 in Redis', err);
    }
  }

  /**
   * Invalidates the notification preferences cache for a user.
   * Must be called by UsersService whenever notification preferences are updated
   * so the 5-minute cached prefs don't serve stale values.
   */
  async invalidatePrefsCache(userId: string): Promise<void> {
    if (!this.redis) return;
    try {
      await this.redis.del(`notif:prefs:${userId}`);
    } catch {
      /* non-fatal */
    }
  }

  async createNotification(dto: CreateNotificationDto | null) {
    // A factory may decline to build one at all — Instant Match messages do
    // this, because their notification would deep-link into a section their
    // conversation deliberately does not appear in.
    if (!dto) return null;

    if (dto.type === NotificationType.MESSAGE) {
      // Message updates are handled via real-time message:new flow, not the
      // notifications list, so there is still no row. The device push is
      // handed off here (never awaited, never throws): the message itself has
      // already been committed by the caller.
      this.pushDispatcher?.enqueueForMessage(messagePushJob(dto));
      return null;
    }

    if (dto.recipientId === dto.actorId) {
      return null; // Don't notify self
    }

    // Personal notifications stop flowing in both directions once a block
    // exists. SYSTEM notifications are deliberately exempt: "your post was
    // removed by an admin" must still arrive even when the acting admin
    // happens to be someone the recipient has blocked, and suppressing it
    // would hide a moderation outcome the user needs to see.
    //
    // Routed through BlocksService rather than querying Block directly, so
    // notification delivery uses the same block path (and cache) as every
    // other surface.
    if (dto.actorId && dto.type !== NotificationType.SYSTEM) {
      if (await this.blocksService.isBlocked(dto.recipientId, dto.actorId))
        return null;
    }

    // Fix BUG-29: Deduplicate notifications that have no actor. A fast path
    // only; the check that holds is the locked one at the insert below.
    //
    // A missing actor arrives as `undefined` (the DTO's field is optional), so
    // the `=== null` this used to test never matched and the dedupe never ran.
    // `entityId` is pinned to null for the same reason: an undefined value in
    // a Prisma filter means "any", which would match some other entity's row.
    if (!dto.actorId) {
      const existingSystemNotif = await this.prisma.notification.findFirst({
        where: {
          recipientId: dto.recipientId,
          actorId: null,
          entityId: dto.entityId ?? null,
          type: dto.type,
          deletedAt: null,
        },
      });
      if (existingSystemNotif) {
        return existingSystemNotif;
      }
    }

    try {
      // 1. Check Preferences — cached in Redis for 5 minutes (Fix #5)
      const prefsKey = `notif:prefs:${dto.recipientId}`;
      let prefs: NotificationPreferences | null = null;
      if (this.redis) {
        try {
          const cached = await this.redis.get(prefsKey);
          // Written below from this same row; only its boolean flags are read.
          if (cached) prefs = JSON.parse(cached) as NotificationPreferences;
        } catch {
          /* ignore redis errors */
        }
      }
      if (!prefs) {
        prefs = await this.prisma.notificationPreferences.findUnique({
          where: { userId: dto.recipientId },
        });
        if (prefs && this.redis) {
          this.redis
            .set(prefsKey, JSON.stringify(prefs), 'EX', 300)
            .catch(() => {});
        }
      }

      if (prefs) {
        if (
          dto.type === NotificationType.LIKE ||
          dto.type === NotificationType.COMMENT_LIKE
        ) {
          if (!prefs.likes) return null;
        }
        if (dto.type === NotificationType.COMMENT && !prefs.comments)
          return null;
        if (dto.type === NotificationType.MENTION && !prefs.mentions)
          return null;
        if (dto.type === NotificationType.JOIN_REQUEST && !prefs.activities)
          return null;
        if (dto.type === NotificationType.GROUP_INVITE && !prefs.groups)
          return null;
        if (dto.type === NotificationType.SYSTEM && !prefs.system) return null;
      }

      // 2. Likes gather on one row per (recipient, entity, type): "A and 3
      // others liked your post". Written under a lock on that triple
      // (writeLike), so two likes at once can neither lose a count nor start
      // two rows (FEAT-26).
      let likeRow: { row: Notification; becameUnread: boolean } | null = null;
      if (
        (dto.type === NotificationType.LIKE ||
          dto.type === NotificationType.COMMENT_LIKE) &&
        dto.actorId &&
        dto.entityId
      ) {
        const like = await this.writeLike({
          ...dto,
          actorId: dto.actorId,
          entityId: dto.entityId,
        });
        if (like.kind === 'duplicate') return like.row; // same person again
        if (like.kind === 'aggregated') {
          void this.domainEventService.emit('notification:new', like.row, [
            dto.recipientId,
          ]);
          // After the row is written; a push failure cannot reach here.
          this.pushDispatcher?.enqueueForNotification(like.row);
          if (like.becameUnread) {
            await this.countBecameUnread(dto.recipientId);
          }
          return like.row;
        }
        likeRow = like;
      }

      // 3. Create or update Notification. `becameUnread` is whether the row
      // goes from not counted (absent, read, or deleted) to counted.
      let notification: Notification | undefined = likeRow?.row;
      let becameUnread = likeRow?.becameUnread ?? true;
      if (dto.type === NotificationType.FOLLOW && dto.actorId && dto.entityId) {
        const existingNotif = await this.prisma.notification.findFirst({
          where: {
            recipientId: dto.recipientId,
            actorId: dto.actorId,
            entityId: dto.entityId,
            type: dto.type,
          },
        });

        if (existingNotif) {
          becameUnread =
            existingNotif.readAt !== null || existingNotif.deletedAt !== null;
          notification = await this.prisma.notification.update({
            where: { id: existingNotif.id },
            data: {
              title: dto.title,
              body: dto.body,
              metadata: dto.metadata,
              deletedAt: null,
              readAt: null,
              createdAt: new Date(),
              updatedAt: new Date(),
            },
          });
        }
      }

      if (!notification) {
        if (dto.actorId && dto.entityId) {
          const prior = await this.prisma.notification.findUnique({
            where: {
              recipientId_actorId_entityId_type: {
                recipientId: dto.recipientId,
                actorId: dto.actorId,
                entityId: dto.entityId,
                type: dto.type,
              },
            },
            select: { readAt: true, deletedAt: true },
          });
          becameUnread =
            !prior || prior.readAt !== null || prior.deletedAt !== null;
          notification = await this.prisma.notification.upsert({
            where: {
              recipientId_actorId_entityId_type: {
                recipientId: dto.recipientId,
                actorId: dto.actorId,
                entityId: dto.entityId,
                type: dto.type,
              },
            },
            update: {
              title: dto.title,
              body: dto.body,
              metadata: dto.metadata ?? Prisma.DbNull,
              deletedAt: null,
              readAt: null,
              createdAt: new Date(),
              updatedAt: new Date(),
              expiresAt: dto.expiresAt,
            },
            create: {
              recipientId: dto.recipientId,
              actorId: dto.actorId,
              type: dto.type,
              entityType: dto.entityType,
              entityId: dto.entityId,
              title: dto.title,
              body: dto.body,
              metadata: dto.metadata ?? Prisma.DbNull,
              expiresAt: dto.expiresAt,
            },
          });
        } else {
          const data: Prisma.NotificationUncheckedCreateInput = {
            recipientId: dto.recipientId,
            actorId: dto.actorId,
            type: dto.type,
            entityType: dto.entityType,
            entityId: dto.entityId,
            title: dto.title,
            body: dto.body,
            metadata: dto.metadata ?? Prisma.DbNull,
            expiresAt: dto.expiresAt,
          };
          if (!dto.actorId) {
            // A system notification is one per (recipient, entity, type), and
            // the unique key cannot say so: Postgres treats the null actor as
            // distinct (FEAT-27). The check and the insert share a lock on that
            // triple, so two at once cannot both find nothing and both insert.
            const { row, created } = await this.prisma.$transaction(
              async (tx) => {
                const lockKey = `notification:system:${dto.recipientId}:${dto.type}:${dto.entityId ?? ''}`;
                await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${lockKey}))`;
                const existingRow = await tx.notification.findFirst({
                  where: {
                    recipientId: dto.recipientId,
                    actorId: null,
                    entityId: dto.entityId ?? null,
                    type: dto.type,
                    deletedAt: null,
                  },
                });
                if (existingRow) return { row: existingRow, created: false };
                return {
                  row: await tx.notification.create({ data }),
                  created: true,
                };
              },
            );
            if (!created) return row;
            notification = row;
          } else {
            notification = await this.prisma.notification.create({ data });
          }
        }
      }

      let populatedNotif: PopulatedNotification = notification;
      if (notification?.actorId) {
        // Use pre-populated actor if provided by the caller (e.g. BullMQ job) to
        // skip a DB round-trip. Fall back to DB fetch for all other code paths.
        const actor =
          dto.prePopulatedActor ??
          (await this.prisma.user.findUnique({
            where: { id: notification.actorId },
            select: {
              id: true,
              username: true,
              displayName: true,
              avatar: true,
            },
          }));
        populatedNotif = { ...notification, actor };
        // A follow row shows a Follow / Following button: carry the answer so
        // the app need not look the person up (FEP-11).
        if (actor && notification.type === NotificationType.FOLLOW) {
          const followsBack = await this.prisma.follow.findUnique({
            where: {
              followerId_followingId: {
                followerId: dto.recipientId,
                followingId: actor.id,
              },
            },
            select: { followerId: true },
          });
          populatedNotif = {
            ...populatedNotif,
            actor: { ...actor, isFollowing: followsBack !== null },
          };
        }
      }

      void this.domainEventService.emit('notification:new', populatedNotif, [
        dto.recipientId,
      ]);
      // Device push for the committed row. Synchronous and self-contained:
      // it neither awaits the queue nor throws, so the action that created
      // this notification cannot be failed or slowed by push delivery.
      this.pushDispatcher?.enqueueForNotification(notification);
      // Counted into the bell badge. This must mirror getNotifications() and
      // getUnreadCount()'s type filter, and it does because MESSAGE returned at
      // the top of this method: it has its own unread surface (the chat badge),
      // and counting it here would show a count the notifications list can
      // never clear. JOIN_REQUEST is NOT excluded: activity joins are direct,
      // so it is an ordinary notification that lives in the main list.
      if (becameUnread) await this.countBecameUnread(dto.recipientId);

      this.logger.log(
        `Notification delivered type=${dto.type} to=${dto.recipientId}`,
      );

      return populatedNotif;
    } catch (err) {
      if (
        err instanceof Prisma.PrismaClientKnownRequestError &&
        err.code === 'P2002'
      ) {
        this.logger.debug(`Ignored duplicate notification: ${err.message}`);
        return null;
      }
      this.logger.error('Failed to create notification', err);
      throw err;
    }
  }

  /**
   * A like, written to the recipient's one live like row for this entity.
   *
   * Everything happens in one transaction holding an advisory lock on
   * (recipient, type, entity), so likes on the same post take turns: the
   * count is read and raised by one writer at a time, and the first two likes
   * cannot each find no row and start one. Whether the row goes from read to
   * unread is decided by a conditional UPDATE, so a read landing at the same
   * moment (markAsRead, not under this lock) still counts once.
   *
   * `aggregated`: added to the live row. `duplicate`: this person is already
   * its latest liker. `created`: no live row, so this person's own keyed row
   * was created or revived (the caller announces it as any new row).
   */
  private async writeLike(
    dto: CreateNotificationDto & { actorId: string; entityId: string },
  ): Promise<
    | {
        kind: 'aggregated' | 'created';
        row: Notification;
        becameUnread: boolean;
      }
    | { kind: 'duplicate'; row: Notification }
  > {
    const lockKey = `notification:like:${dto.recipientId}:${dto.type}:${dto.entityId}`;
    return this.prisma.$transaction(async (tx) => {
      await tx.$executeRaw`SELECT pg_advisory_xact_lock(hashtext(${lockKey}))`;
      const live = await tx.notification.findFirst({
        where: {
          recipientId: dto.recipientId,
          entityId: dto.entityId,
          type: dto.type,
          deletedAt: null,
        },
      });

      if (live?.actorId === dto.actorId) {
        return { kind: 'duplicate' as const, row: live };
      }
      if (live) {
        const metadata = isJsonObject(live.metadata) ? live.metadata : {};
        const stored = metadata.aggregatedCount;
        const count = typeof stored === 'number' && stored ? stored : 1;
        const data = {
          actorId: dto.actorId, // the latest liker leads the row
          metadata: { ...metadata, aggregatedCount: count + 1 },
          readAt: null,
          updatedAt: new Date(),
        };
        const fromRead = await tx.notification.updateMany({
          where: { id: live.id, deletedAt: null, readAt: { not: null } },
          data,
        });
        const fromUnread =
          fromRead.count > 0
            ? fromRead
            : await tx.notification.updateMany({
                where: { id: live.id, deletedAt: null },
                data,
              });
        // Withdrawn (an unlike) since the read: start afresh below.
        if (fromUnread.count > 0) {
          const row = await tx.notification.findUniqueOrThrow({
            where: { id: live.id },
          });
          return {
            kind: 'aggregated' as const,
            row,
            becameUnread: fromRead.count > 0,
          };
        }
      }

      const key = {
        recipientId: dto.recipientId,
        actorId: dto.actorId,
        entityId: dto.entityId,
        type: dto.type,
      };
      const prior = await tx.notification.findUnique({
        where: { recipientId_actorId_entityId_type: key },
        select: { readAt: true, deletedAt: true },
      });
      const fields = {
        title: dto.title,
        body: dto.body,
        metadata: dto.metadata ?? Prisma.DbNull,
        expiresAt: dto.expiresAt,
      };
      const row = await tx.notification.upsert({
        where: { recipientId_actorId_entityId_type: key },
        update: {
          ...fields,
          deletedAt: null,
          readAt: null,
          createdAt: new Date(),
          updatedAt: new Date(),
        },
        create: { ...key, entityType: dto.entityType, ...fields },
      });
      return {
        kind: 'created' as const,
        row,
        becameUnread:
          !prior || prior.readAt !== null || prior.deletedAt !== null,
      };
    });
  }

  /**
   * The recipient's notification feed.
   *
   * `type` narrows it to a single kind. The Invitations tab uses it to page
   * over ACTIVITY_INVITE rows directly: those rows are the persisted record of
   * every invite and its outcome, so reading them here is what lets the tab
   * show accepted / declined / cancelled / expired invites at all — the
   * pending-invitations endpoint is pending-only by definition and can never
   * return an answered one. The recipient scope is unchanged, so this narrows
   * what a caller sees and can never widen it.
   */
  async getNotifications(
    userId: string,
    limit: number = 20,
    cursor?: string,
    type?: NotificationType,
  ) {
    const take = limit + 1; // fetch 1 extra to check if there's a next page

    const notifications = await this.prisma.notification.findMany({
      where: {
        recipientId: userId,
        deletedAt: null,
        AND: await this.visibleTo(userId),
        // MESSAGE has its own unread surface and is never listed here, so an
        // explicit `type` still cannot be used to pull one into this feed.
        ...(type && type !== NotificationType.MESSAGE
          ? { type }
          : { type: { notIn: [NotificationType.MESSAGE] } }),
      },
      // `id` breaks ties between rows created in the same millisecond, so the
      // order a cursor resumes from is the order the previous page was cut in.
      orderBy: [{ createdAt: 'desc' }, { id: 'desc' }],
      take,
      ...(cursor ? { cursor: { id: cursor }, skip: 1 } : {}),
      include: {
        actor: {
          select: {
            id: true,
            username: true,
            displayName: true,
            avatar: true,
          },
        },
      },
    });

    // The cursor is the LAST ROW RETURNED, not the look-ahead row. The next
    // page resumes with `skip: 1` past the cursor, so pointing it at the
    // look-ahead row skipped that row: one notification was lost at every
    // page boundary.
    let nextCursor: string | undefined = undefined;
    if (notifications.length > limit) {
      notifications.pop();
      nextCursor = notifications[notifications.length - 1]?.id;
    }

    return {
      data: await this.withFollowBack(
        userId,
        await this.reconcileInviteNotifications(userId, notifications),
      ),
      nextCursor,
    };
  }

  /**
   * Follow rows show a Follow / Following button. Each one used to look its
   * person up with its own profile request (FEP-11); the answer is now on the
   * row, from one query for the whole page.
   */
  private async withFollowBack<
    T extends Pick<Notification, 'type'> & {
      actor: { id: string } | null;
    },
  >(userId: string, rows: T[]): Promise<T[]> {
    const actorIds = [
      ...new Set(
        rows
          .filter((r) => r.type === NotificationType.FOLLOW && r.actor)
          .map((r) => r.actor!.id),
      ),
    ];
    if (actorIds.length === 0) return rows;
    const follows = await this.prisma.follow.findMany({
      where: { followerId: userId, followingId: { in: actorIds } },
      select: { followingId: true },
    });
    const followed = new Set(follows.map((f) => f.followingId));
    return rows.map((r) =>
      r.type === NotificationType.FOLLOW && r.actor
        ? { ...r, actor: { ...r.actor, isFollowing: followed.has(r.actor.id) } }
        : r,
    );
  }

  /**
   * Makes the invitation row — not the notification's metadata — the authority
   * on what an invite notification says.
   *
   * `metadata.lifecycleStatus` is a denormalised copy, and any copy can drift:
   * a write that failed and was swallowed, a notification created before the
   * field existed, or an invitation settled by a path that never touched the
   * notification. When it drifts the row goes on offering Accept and Decline
   * for an invite that was already answered — which is exactly the bug this
   * exists to stop, and it could not self-heal because every later accept
   * short-circuits on "already a member".
   *
   * So the status is recomputed from `ActivityInvitation` (plus the activity's
   * own lifecycle for the window before the expiry sweep runs) on every read,
   * and a disagreement is written back so the stored copy converges instead of
   * needing a repair migration.
   */
  private async reconcileInviteNotifications<
    T extends Pick<Notification, 'id' | 'type' | 'metadata' | 'updatedAt'>,
  >(userId: string, notifications: T[]): Promise<T[]> {
    const inviteActivityId = (n: T) =>
      n.type === NotificationType.ACTIVITY_INVITE
        ? stringField(n.metadata, 'activityId')
        : undefined;
    const activityIds = [
      ...new Set(
        notifications.map(inviteActivityId).filter((id): id is string => !!id),
      ),
    ];
    if (activityIds.length === 0) return notifications;

    const invitations = await this.prisma.activityInvitation.findMany({
      where: { inviteeId: userId, activityId: { in: activityIds } },
      select: {
        activityId: true,
        status: true,
        revokedAt: true,
        activity: {
          select: { status: true, startDate: true, deletedAt: true },
        },
      },
    });
    const byActivity = new Map(invitations.map((i) => [i.activityId, i]));

    const corrections: Array<{
      id: string;
      updatedAt: Date;
      metadata: Prisma.JsonObject;
    }> = [];

    const reconciled = notifications.map((notif): T => {
      const activityId = inviteActivityId(notif);
      // No invitation row to judge by (hard-deleted): leave the stored copy
      // alone rather than guessing.
      const invitation = activityId ? byActivity.get(activityId) : undefined;
      if (!invitation || !isJsonObject(notif.metadata)) return notif;
      const metadata = notif.metadata;

      const authoritative = this.resolveInviteLifecycle(invitation);
      if (authoritative === metadata.lifecycleStatus) return notif;

      const nextMetadata = { ...metadata, lifecycleStatus: authoritative };
      corrections.push({
        id: notif.id,
        updatedAt: notif.updatedAt,
        metadata: nextMetadata,
      });
      return { ...notif, metadata: nextMetadata };
    });

    // Write-back is best effort and off the response path: the caller already
    // has the correct value, this only stops the stored copy disagreeing with
    // it (updateNotificationLifecycleStatus guards on that copy).
    //
    // Compare-and-swap on `updatedAt`, as that method does. The corrected
    // metadata is the whole object as it was READ, so a plain update could
    // land after a re-invite (which resets the row to PENDING with a new
    // invitation id) or a lifecycle change, and put the old values back. If
    // the row changed since this read, the repair stands down; the next read
    // recomputes from the invitation anyway.
    if (corrections.length > 0) {
      setImmediate(() =>
        detach('invite notification repair', () =>
          Promise.all(
            corrections.map((c) =>
              this.prisma.notification.updateMany({
                where: { id: c.id, updatedAt: c.updatedAt, deletedAt: null },
                data: { metadata: c.metadata },
              }),
            ),
          ),
        ),
      );
    }

    return reconciled;
  }

  /** The invite's true state, from the invitation row and its activity. */
  private resolveInviteLifecycle(invitation: {
    status: string;
    revokedAt?: Date | null;
    activity?: {
      status: string;
      startDate: Date | null;
      deletedAt: Date | null;
    } | null;
  }): 'PENDING' | 'ACCEPTED' | 'DECLINED' | 'CANCELLED' | 'EXPIRED' {
    if (invitation.status === 'ACCEPTED') return 'ACCEPTED';
    if (invitation.status === 'DECLINED') return 'DECLINED';
    if (invitation.status === 'CANCELLED') return 'CANCELLED';
    if (invitation.status === 'EXPIRED') return 'EXPIRED';

    // Still PENDING on the row. The sweeps that settle these run on a timer, so
    // the activity itself is consulted for the window before they land.
    const activity = invitation.activity;
    if (invitation.revokedAt) return 'CANCELLED';
    if (!activity) return 'PENDING';
    if (activity.deletedAt || activity.status === 'CANCELLED')
      return 'CANCELLED';
    if (activity.status === 'ENDED') return 'EXPIRED';
    // An invite stops being answerable when the activity STARTS.
    if (
      activity.startDate &&
      new Date(activity.startDate).getTime() <= Date.now()
    ) {
      return 'EXPIRED';
    }
    return 'PENDING';
  }

  async getUnreadCount(userId: string) {
    const redisKey = this.unreadKey(userId);
    if (this.redis) {
      try {
        const cached = await this.redis.get(redisKey);
        if (cached !== null && cached !== undefined) {
          return { count: parseInt(cached, 10) };
        }
      } catch (err) {
        this.logger.error('Failed to get cached count from Redis', err);
      }
    }

    const count = await this.prisma.notification.count({
      where: {
        recipientId: userId,
        readAt: null,
        deletedAt: null,
        // Must mirror getNotifications()'s filters exactly — MESSAGE is
        // surfaced through its own dedicated flow (the live chat unread
        // badge), so counting it here would show a bell badge the
        // notifications list can never clear. The same applies to the
        // deleted-actor filter below, which is why both are shared constants
        // rather than two hand-copied clauses.
        type: { notIn: [NotificationType.MESSAGE] },
        AND: await this.visibleTo(userId),
      },
    });

    if (this.redis) {
      try {
        await this.redis.set(redisKey, count.toString(), 'EX', 3600);
      } catch (err) {
        this.logger.error('Failed to cache count in Redis', err);
      }
    }

    return { count };
  }

  async emitUnreadCount(userId: string, knownCount?: number) {
    // If the caller already knows the new count (e.g. just after incr/decr), use it
    // directly to skip the Redis re-read.
    const count =
      knownCount !== undefined
        ? knownCount
        : (await this.getUnreadCount(userId)).count;
    void this.domainEventService.emit('notifications:unread_count', { count }, [
      userId,
    ]);
  }

  /**
   * The count goes down only for the request that actually flipped the row:
   * the condition is in the UPDATE, so a double tap or two devices at once
   * decrement once (FEAT-12). A deleted row is left alone; its delete already
   * took it off the count.
   */
  async markAsRead(id: string, userId: string) {
    const flipped = await this.prisma.notification.updateMany({
      where: { id, recipientId: userId, readAt: null, deletedAt: null },
      data: { readAt: new Date() },
    });
    const notification = await this.prisma.notification.findFirst({
      where: { id, recipientId: userId },
    });
    if (!notification) {
      throw new NotFoundException('Notification not found');
    }
    const newCount =
      flipped.count > 0 ? await this.decrementUnreadCount(userId) : null;
    await this.emitUnreadCount(userId, newCount ?? undefined);
    return notification;
  }

  /**
   * Soft-deletes one live row, and says whether it was unread. Unread first,
   * then read: each UPDATE carries its own condition, so a concurrent read or
   * a second delete cannot make the same row count twice.
   */
  private async softDeleteCounting(
    where: Prisma.NotificationWhereInput,
  ): Promise<{ deleted: boolean; wasUnread: boolean }> {
    const deletedAt = new Date();
    const unread = await this.prisma.notification.updateMany({
      where: { ...where, deletedAt: null, readAt: null },
      data: { deletedAt },
    });
    if (unread.count > 0) return { deleted: true, wasUnread: true };
    const read = await this.prisma.notification.updateMany({
      where: { ...where, deletedAt: null },
      data: { deletedAt },
    });
    return { deleted: read.count > 0, wasUnread: false };
  }

  async markAllAsRead(userId: string) {
    await this.prisma.notification.updateMany({
      where: { recipientId: userId, readAt: null, deletedAt: null },
      data: { readAt: new Date() },
    });
    await this.setUnreadCountZero(userId);
    await this.emitUnreadCount(userId, 0);
    return { success: true };
  }

  /** Soft delete. Deleting one already deleted is a success that counts nothing. */
  async deleteNotification(id: string, userId: string) {
    const { deleted, wasUnread } = await this.softDeleteCounting({
      id,
      recipientId: userId,
    });
    if (!deleted) {
      const exists = await this.prisma.notification.findFirst({
        where: { id, recipientId: userId },
        select: { id: true },
      });
      if (!exists) throw new NotFoundException('Notification not found');
    }
    const newCount = wasUnread ? await this.decrementUnreadCount(userId) : null;
    await this.emitUnreadCount(userId, newCount ?? undefined);
    return { success: true };
  }

  async cancelNotificationByCriteria(params: {
    recipientId: string;
    actorId?: string;
    entityId?: string;
    type: NotificationType;
  }) {
    const { recipientId, actorId, entityId, type } = params;

    const existing = await this.prisma.notification.findFirst({
      where: {
        recipientId,
        actorId: actorId ?? null,
        entityId: entityId ?? null,
        type,
        deletedAt: null,
      },
    });

    if (!existing) return null;

    const { deleted, wasUnread } = await this.softDeleteCounting({
      id: existing.id,
    });
    // Someone else (a second unlike, the recipient deleting it) got there first.
    if (!deleted) return null;
    const updated = { ...existing, deletedAt: new Date() };

    if (wasUnread) {
      const newCount = await this.decrementUnreadCount(recipientId);
      await this.emitUnreadCount(recipientId, newCount ?? undefined);
    }

    void this.domainEventService.emit(
      'notification:cancelled',
      {
        notificationId: existing.id,
        recipientId,
      },
      [recipientId],
    );

    this.logger.log(
      `Notification cancelled type=${type} recipient=${recipientId}`,
    );
    return updated;
  }

  /**
   * A notification quotes the post or comment it is about, so it goes when that
   * does. SYSTEM ones stay: they tell an author their content was removed.
   */
  @OnEvent('post.deleted')
  @OnEvent('comment.deleted')
  async removeForDeletedContent(event: DomainEventPayload): Promise<void> {
    try {
      const commentId = stringField(event.data, 'commentId');
      const postId = stringField(event.data, 'postId');
      const ids = commentId ? [commentId] : [];
      if (!commentId && postId) {
        const comments = await this.prisma.comment.findMany({
          where: { postId },
          select: { id: true },
        });
        ids.push(postId, ...comments.map((c) => c.id));
      }
      if (ids.length === 0) return;
      const rows = await this.prisma.notification.findMany({
        where: {
          entityId: { in: ids },
          type: { not: NotificationType.SYSTEM },
        },
        select: { id: true, recipientId: true },
      });
      if (rows.length === 0) return;
      await this.prisma.notification.deleteMany({
        where: { id: { in: rows.map((r) => r.id) } },
      });
      for (const { id, recipientId } of rows) {
        void this.domainEventService.emit(
          'notification:cancelled',
          { notificationId: id, recipientId },
          [recipientId],
        );
      }
      for (const userId of new Set(rows.map((r) => r.recipientId))) {
        await this.recountUnread(userId);
      }
    } catch (err: unknown) {
      this.logger.warn(
        `Notifications of deleted content not removed: ${errorMessage(err)}`,
      );
    }
  }

  /**
   * Withdraws every live notification of one type addressed to a recipient.
   *
   * For when the thing they were about is discarded wholesale (a private
   * account going public drops all its pending follow requests) rather than
   * one actor at a time. The unread badge is recomputed from the table instead
   * of decremented per row: how many of them were unread is not known without
   * reading each, and a stale badge is exactly what this avoids.
   */
  async cancelNotificationsByType(params: {
    recipientId: string;
    type: NotificationType;
  }): Promise<number> {
    const { recipientId, type } = params;
    const rows = await this.prisma.notification.findMany({
      where: { recipientId, type, deletedAt: null },
      select: { id: true },
    });
    if (rows.length === 0) return 0;

    await this.prisma.notification.updateMany({
      where: { id: { in: rows.map((r) => r.id) } },
      data: { deletedAt: new Date() },
    });

    if (this.redis) {
      await this.redis
        .del(`notifications:unread:v2:${recipientId}`)
        .catch(() => {});
    }
    await this.emitUnreadCount(recipientId);
    for (const row of rows) {
      void this.domainEventService.emit(
        'notification:cancelled',
        { notificationId: row.id, recipientId },
        [recipientId],
      );
    }

    this.logger.log(
      `Notifications cancelled type=${type} recipient=${recipientId} count=${rows.length}`,
    );
    return rows.length;
  }

  /**
   * Creates the invite notifications for one `inviteFriends` call and announces
   * them.
   *
   * This lives here, rather than inside the BullMQ processor, because the queue
   * is OPTIONAL: `ActivitiesService` injects it with `@Optional()`, so on a
   * deployment without a worker the job was never enqueued and the invite
   * notification was never written at all. The invite then existed only as an
   * ActivityInvitation row, which is pending-only — so the moment the user
   * answered it, the record had nowhere to live and the row disappeared from
   * the Notifications page. Sharing one implementation means the queued path
   * and the inline fallback produce byte-identical rows.
   *
   * Idempotent by way of createNotification's upsert on
   * (recipient, actor, entity, type): running both paths for the same invite
   * updates the one row rather than creating a second.
   */
  async createActivityInviteNotifications(data: {
    activityId: string;
    inviterId: string;
    invitations: Array<{ inviteeId: string; invitationId: string }>;
    activityTitle: string;
    activityLocation?: string | null;
    activityCoverImage?: string | null;
    activityCoverColor?: string | null;
    startDate?: Date | string | null;
    endDate?: Date | string | null;
    inviter: {
      id: string;
      name: string;
      username: string;
      avatar?: string | null;
    };
  }) {
    const {
      activityId,
      inviterId,
      invitations,
      activityTitle,
      activityLocation,
      activityCoverImage,
      activityCoverColor,
      startDate,
      endDate,
      inviter,
    } = data;

    for (const { inviteeId, invitationId } of invitations) {
      await this.createNotification({
        recipientId: inviteeId,
        actorId: inviterId,
        type: 'ACTIVITY_INVITE',
        entityType: 'ACTIVITY',
        entityId: activityId,
        title: 'Activity Invitation',
        body: `${inviter.name || 'Someone'} invited you to join ${activityTitle}`,
        metadata: {
          // The invite's own lifecycle, tracked on the notification so the row
          // survives being answered instead of being deleted at that moment.
          // The upsert in createNotification means a re-invite resets this to
          // PENDING on the same row rather than stacking a second one.
          lifecycleStatus: 'PENDING',
          invitationId,
          activityId,
          title: activityTitle,
          location: activityLocation,
          startDate,
          endDate,
          coverImage: activityCoverImage,
          // Solid-colour covers have no image; carry the colour so the
          // notification renders the same cover the activity shows.
          coverColor: activityCoverColor,
          hostId: inviterId,
          hostName: inviter.name,
          hostAvatar: inviter.avatar,
          hostUsername: inviter.username,
        },
        prePopulatedActor: {
          id: inviterId,
          username: inviter.username,
          displayName: inviter.name,
          avatar: inviter.avatar || null,
        },
      });

      void this.domainEventService.emit(
        'invitation:new',
        {
          id: invitationId,
          activityId,
          inviterId,
          inviteeId,
          status: 'PENDING',
          activity: {
            id: activityId,
            title: activityTitle,
            location: activityLocation,
            startDate,
            endDate,
            coverImage: activityCoverImage,
            coverColor: activityCoverColor,
          },
          inviter: {
            id: inviter.id,
            name: inviter.name,
            username: inviter.username,
            avatar: inviter.avatar,
          },
        },
        [inviteeId],
      );

      // No `notification:new` here: createNotification already sent one for
      // this row, and the second made every invite refresh the app twice.
    }
  }

  /**
   * Re-states an existing notification in place instead of removing it.
   *
   * An activity invite is a *record of what happened*, not a to-do item that
   * evaporates once it is answered. Deleting it (which is what
   * {@link cancelNotificationByCriteria} does) erased the only trace the
   * recipient had that they were ever invited, and it did so at the exact
   * moment the row became interesting — accepted, declined, cancelled by the
   * host, or overtaken by the activity ending.
   *
   * This mutates the SAME row — no second notification is created for the
   * same (recipient, activity) pair — merging `lifecycleStatus` into the
   * existing metadata and pushing a `notification:updated` event so every
   * connected client of that recipient re-renders without a manual refresh.
   *
   * `onlyIfStatusIn` is the guard that keeps a late lifecycle event from
   * overwriting the recipient's own answer: an activity ending must not turn
   * an ACCEPTED row back into EXPIRED.
   */
  async updateNotificationLifecycleStatus(params: {
    type: NotificationType;
    entityId: string;
    status: LifecycleStatus;
    recipientIds?: string[];
    body?: string;
    onlyIfStatusIn?: Array<
      'PENDING' | 'ACCEPTED' | 'DECLINED' | 'CANCELLED' | 'EXPIRED'
    >;
  }) {
    const { type, entityId, status, recipientIds, body, onlyIfStatusIn } =
      params;

    const existing = await this.prisma.notification.findMany({
      where: {
        type,
        entityId,
        deletedAt: null,
        ...(recipientIds && recipientIds.length > 0
          ? { recipientId: { in: recipientIds } }
          : {}),
      },
      include: {
        actor: {
          select: { id: true, username: true, displayName: true, avatar: true },
        },
      },
    });

    const updatedRows: PopulatedNotification[] = [];

    for (const notif of existing) {
      const metadata = isJsonObject(notif.metadata) ? notif.metadata : {};
      const current = stringField(metadata, 'lifecycleStatus') || 'PENDING';

      if (current === status) continue;
      if (onlyIfStatusIn && !onlyIfStatusIn.some((s) => s === current))
        continue;

      // Compare-and-swap on `updatedAt`.
      //
      // The guard above is a read; without this the window between reading and
      // writing is a lost-update race. Two lifecycle events can genuinely land
      // together — the invitee accepts at the same moment the host cancels —
      // and a plain `update` would let whichever wrote last win regardless of
      // what it had actually checked. Scoping the write to the exact row
      // version we judged means the loser matches zero rows and simply stands
      // down, leaving the winner's status intact.
      const swap = await this.prisma.notification.updateMany({
        where: { id: notif.id, updatedAt: notif.updatedAt, deletedAt: null },
        data: {
          metadata: {
            ...metadata,
            lifecycleStatus: status,
            lifecycleUpdatedAt: new Date().toISOString(),
          },
          ...(body ? { body } : {}),
          // Deliberately NOT touching readAt: a status change is a state
          // correction on something the user already knows about, not a new
          // thing demanding their attention. Re-flagging it unread would make
          // the bell badge climb every time an activity they declined ended.
        },
      });

      if (swap.count === 0) {
        this.logger.log(
          `Notification lifecycle CAS lost id=${notif.id} wanted=${status} from=${current}`,
        );
        continue;
      }

      // Re-read so the event carries exactly what is now persisted, rather than
      // what this call assumed it would be.
      const updated = await this.prisma.notification.findUnique({
        where: { id: notif.id },
      });
      if (!updated) continue;

      const populated = { ...updated, actor: notif.actor };
      updatedRows.push(populated);
      void this.domainEventService.emit('notification:updated', populated, [
        notif.recipientId,
      ]);
    }

    if (updatedRows.length > 0) {
      this.logger.log(
        `Notification lifecycle -> ${status} type=${type} entity=${entityId} count=${updatedRows.length}`,
      );
    }

    return updatedRows;
  }
}
