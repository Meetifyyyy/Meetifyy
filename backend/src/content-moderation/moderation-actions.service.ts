import {
  ConflictException,
  Injectable,
  Logger,
  NotFoundException,
  Optional,
} from '@nestjs/common';
import {
  ConfessionStatus,
  ModerationAutoAction,
  ModerationTargetType,
  NotificationEntityType,
} from '@prisma/client';
import { errorMessage } from '../common/utils/error.util';
import { heldEraseCutoff } from '../content-retention/content-retention.policy';
import { moderateConfession } from '../confessions/confessions.service';
import { DomainEventService } from '../events/domain-event.service';
import { NotificationFactory } from '../notifications/notification.factory';
import { NotificationsService } from '../notifications/notifications.service';
import { PrismaService } from '../prisma/prisma.service';
import { MediaCleanupService } from '../uploads/media-cleanup.service';

/** What an action is applied to: the target of a ModerationFlag or Report. */
export interface ActionTarget {
  targetType: ModerationTargetType;
  targetId: string;
  /** "text", "bio", "avatar", "name+description"… (see screen()). */
  field: string;
  authorId: string | null;
}

export interface RemoveOptions {
  /** Shown to the author in the notice. Never the reviewer's internal note. */
  noteToAuthor?: string | null;
  /** Send the author a removal notice. Off for confessions (anonymous). */
  notify: boolean;
  /**
   * Also delete the stored image files. Irreversible: a later restore brings
   * the text back but not the pictures. For content that must not survive
   * (sexual content involving minors).
   */
  purgeMedia?: boolean;
}

/** Marks a comment as removed by Meetifyy, so restore can tell it apart. */
export const MODERATION_REMOVAL_REASON = 'Removed by Meetifyy moderation';

/**
 * Set on the audit row of every decision that took content down, so restore
 * can tell a moderator's removal from the author's own deletion (both end in
 * the same `deletedAt` or REMOVED status).
 */
export const AUDIT_REMOVED_KEY = 'removed';

/**
 * Allowance between the removal's own timestamp and the record of it, which
 * is written just after and may come from another clock (app vs database).
 */
const REMOVAL_RECORD_SLACK_MS = 5_000;

const IMAGE_FIELDS = new Set(['avatar', 'cover', 'poster', 'media']);

/**
 * Takes down, restores, and warns, for every surface content moderation
 * covers. Used by the admin portal (a person decided) and by the automatic
 * actions the policy allows in `enforce` mode.
 *
 * Removal is reversible wherever it can be: a post, community or campus event
 * is soft-deleted and a comment tombstoned with its text kept, so Restore can
 * bring each one back exactly. Clearing a profile field or an image is not
 * reversible and Restore refuses it.
 *
 * Deliberately independent of the feature services (posts, users,
 * communities…): they depend on content moderation for screening, so the
 * reverse dependency would be a cycle. The writes here are the narrow
 * status changes those services' own reads already honour (`deletedAt`,
 * `isDeleted`, confession status).
 */
@Injectable()
export class ModerationActionsService {
  private readonly logger = new Logger(ModerationActionsService.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly notifications: NotificationsService,
    private readonly notificationFactory: NotificationFactory,
    private readonly events: DomainEventService,
    @Optional() private readonly mediaCleanup?: MediaCleanupService,
  ) {}

  /**
   * Takes content down. Returns whether anything changed: false when it was
   * already gone, in which case the author is not notified.
   */
  async remove(target: ActionTarget, options: RemoveOptions): Promise<boolean> {
    const { targetType, targetId, field } = target;
    let noun = 'content';
    let entityType: NotificationEntityType | undefined;
    let changed = false;
    let communityId: string | null = null;
    switch (targetType) {
      case ModerationTargetType.POST: {
        noun = 'post';
        entityType = NotificationEntityType.POST;
        const result = await this.removePost(
          targetId,
          options.purgeMedia === true,
        );
        changed = result.changed;
        communityId = result.communityId;
        break;
      }
      case ModerationTargetType.COMMENT:
        noun = 'comment';
        entityType = NotificationEntityType.COMMENT;
        changed = await this.removeComment(targetId);
        break;
      case ModerationTargetType.CONFESSION: {
        // Never notified (the author is anonymous), but `changed` still
        // tells the caller whether moderation took it down.
        const before = await this.prisma.confession.findUnique({
          where: { id: targetId },
          select: { status: true },
        });
        await moderateConfession(
          this.prisma,
          targetId,
          ConfessionStatus.REMOVED,
          undefined,
        );
        changed = before?.status !== ConfessionStatus.REMOVED;
        break;
      }
      case ModerationTargetType.COMMUNITY:
        entityType = NotificationEntityType.COMMUNITY;
        noun = IMAGE_FIELDS.has(field) ? `community ${field}` : 'community';
        changed = await this.removeCommunity(
          targetId,
          field,
          options.purgeMedia === true,
        );
        break;
      case ModerationTargetType.CAMPUS_EVENT:
        noun = IMAGE_FIELDS.has(field) ? 'event poster' : 'campus event';
        changed = await this.removeCampusEvent(
          targetId,
          field,
          options.purgeMedia === true,
        );
        break;
      case ModerationTargetType.PROFILE:
        noun = profileNoun(field);
        changed = await this.clearProfileFields(
          targetId,
          field,
          options.purgeMedia === true,
        );
        break;
    }

    if (
      changed &&
      options.notify &&
      target.authorId &&
      targetType !== ModerationTargetType.CONFESSION
    ) {
      this.notify(
        this.notificationFactory.createModerationNotice({
          recipientId: target.authorId,
          kind: 'removal',
          noun,
          note: options.noteToAuthor,
          entityType,
          entityId: entityType ? targetId : undefined,
          communityId,
        }),
      );
    }
    return changed;
  }

  /**
   * Undoes a removal or an automatic hide. Refuses what cannot be undone
   * (cleared profile fields and images) rather than pretending to.
   */
  async restore(target: ActionTarget): Promise<void> {
    const { targetType, targetId, field } = target;
    switch (targetType) {
      case ModerationTargetType.POST: {
        const post = await this.prisma.post.findUnique({
          where: { id: targetId },
          select: { deletedAt: true },
        });
        if (!post) throw new NotFoundException('The post no longer exists.');
        if (!post.deletedAt) return;
        // An author's own deletion scrubs comments, polls and likes; bringing
        // the row back would publish a broken post they chose to delete.
        await this.assertRemovedByModeration(
          targetType,
          targetId,
          post.deletedAt,
        );
        await this.prisma.post.updateMany({
          where: { id: targetId, deletedAt: post.deletedAt },
          data: { deletedAt: null },
        });
        return;
      }
      case ModerationTargetType.COMMENT: {
        // Only a comment this service removed: an author's own deletion
        // blanks the text, and bringing that back would be wrong.
        const restored = await this.prisma.comment.updateMany({
          where: {
            id: targetId,
            isDeleted: true,
            removalReason: MODERATION_REMOVAL_REASON,
            // Older than this, its text has been erased.
            deletedAt: { gte: heldEraseCutoff(new Date()) },
          },
          data: {
            isDeleted: false,
            deletedAt: null,
            removalReason: null,
          },
        });
        if (restored.count === 0) {
          throw new ConflictException(
            'This comment was not removed by moderation, or its text has since been erased, so it cannot be restored.',
          );
        }
        const comment = await this.prisma.comment.findUnique({
          where: { id: targetId },
          select: { postId: true },
        });
        if (comment) {
          await this.prisma.post.update({
            where: { id: comment.postId },
            data: { commentCount: { increment: 1 } },
          });
        }
        return;
      }
      case ModerationTargetType.CONFESSION: {
        const confession = await this.prisma.confession.findUnique({
          where: { id: targetId },
          select: { status: true, removedAt: true, updatedAt: true },
        });
        if (!confession) {
          throw new NotFoundException('The confession no longer exists.');
        }
        if (confession.status === ConfessionStatus.VISIBLE) return;
        // HIDDEN is only ever set by moderation. REMOVED is also what the
        // author's own delete sets, so it needs the record.
        if (confession.status === ConfessionStatus.REMOVED) {
          await this.assertRemovedByModeration(
            targetType,
            targetId,
            confession.removedAt ?? confession.updatedAt,
          );
        }
        await moderateConfession(
          this.prisma,
          targetId,
          ConfessionStatus.VISIBLE,
          undefined,
        );
        return;
      }
      case ModerationTargetType.COMMUNITY:
      case ModerationTargetType.CAMPUS_EVENT: {
        if (IMAGE_FIELDS.has(field)) throw cannotUndo();
        const row =
          targetType === ModerationTargetType.COMMUNITY
            ? await this.prisma.community.findUnique({
                where: { id: targetId },
                select: { deletedAt: true },
              })
            : await this.prisma.campusEvent.findUnique({
                where: { id: targetId },
                select: { deletedAt: true },
              });
        if (!row) throw new NotFoundException('The content no longer exists.');
        if (!row.deletedAt) return;
        await this.assertRemovedByModeration(
          targetType,
          targetId,
          row.deletedAt,
        );
        const where = { id: targetId, deletedAt: row.deletedAt };
        const data = { deletedAt: null };
        if (targetType === ModerationTargetType.COMMUNITY) {
          await this.prisma.community.updateMany({ where, data });
        } else {
          await this.prisma.campusEvent.updateMany({ where, data });
        }
        return;
      }
      case ModerationTargetType.PROFILE:
        throw cannotUndo();
    }
  }

  /**
   * Throws unless moderation took this content down at `removedAt`: a
   * decision's audit row marked removed, or an automatic block, recorded no
   * earlier than the removal itself. A later deletion by the author has a
   * later timestamp than any such record, so it is refused too.
   */
  private async assertRemovedByModeration(
    targetType: ModerationTargetType,
    targetId: string,
    removedAt: Date,
  ): Promise<void> {
    if (removedAt < heldEraseCutoff(new Date())) {
      throw new ConflictException(
        'This was removed too long ago: its text has been erased.',
      );
    }
    const since = new Date(removedAt.getTime() - REMOVAL_RECORD_SLACK_MS);
    const [byPerson, byCheck] = await Promise.all([
      this.prisma.auditLog.count({
        where: {
          targetType,
          targetId,
          createdAt: { gte: since },
          newValue: { path: [AUDIT_REMOVED_KEY], equals: true },
        },
      }),
      this.prisma.moderationFlag.count({
        where: {
          targetType,
          targetId,
          autoAction: ModerationAutoAction.BLOCKED,
          updatedAt: { gte: since },
        },
      }),
    ]);
    if (byPerson + byCheck === 0) {
      throw new ConflictException(
        'This was deleted by its author, not removed by moderation, so it cannot be restored.',
      );
    }
  }

  /** A notice to the author, without touching their content. */
  warn(authorId: string, note: string | null | undefined): void {
    this.notify(
      this.notificationFactory.createModerationNotice({
        recipientId: authorId,
        kind: 'warning',
        noun: 'content',
        note,
      }),
    );
  }

  /**
   * Who wrote a piece of content, for acting on a user report (a flag already
   * carries its author). Null when it is gone or has no author.
   */
  async authorOf(
    targetType: ModerationTargetType,
    targetId: string,
  ): Promise<string | null> {
    switch (targetType) {
      case ModerationTargetType.POST:
        return (
          (
            await this.prisma.post.findUnique({
              where: { id: targetId },
              select: { authorId: true },
            })
          )?.authorId ?? null
        );
      case ModerationTargetType.COMMENT:
        return (
          (
            await this.prisma.comment.findUnique({
              where: { id: targetId },
              select: { authorId: true },
            })
          )?.authorId ?? null
        );
      case ModerationTargetType.CONFESSION:
        return (
          (
            await this.prisma.confession.findUnique({
              where: { id: targetId },
              select: { profile: { select: { userId: true } } },
            })
          )?.profile?.userId ?? null
        );
      case ModerationTargetType.COMMUNITY:
        return (
          (
            await this.prisma.community.findUnique({
              where: { id: targetId },
              select: { ownerId: true },
            })
          )?.ownerId ?? null
        );
      case ModerationTargetType.CAMPUS_EVENT:
        return (
          (
            await this.prisma.campusEvent.findUnique({
              where: { id: targetId },
              select: { createdBy: true },
            })
          )?.createdBy ?? null
        );
      case ModerationTargetType.PROFILE:
        return targetId;
    }
  }

  // ── removal per surface ────────────────────────────────────────────────

  // Each returns whether it changed anything: the author is told only about
  // a removal that happened (not about content that was already gone).

  private async removePost(
    postId: string,
    purgeMedia: boolean,
  ): Promise<{ changed: boolean; communityId: string | null }> {
    const post = await this.prisma.post.findUnique({
      where: { id: postId },
      select: { communityId: true, authorId: true },
    });
    if (!post) throw new NotFoundException('The post no longer exists.');
    // Only the post row: its comments, likes and media stay, so a restore is
    // exact. Every read of posts already filters on deletedAt.
    const removed = await this.prisma.post.updateMany({
      where: { id: postId, deletedAt: null },
      data: { deletedAt: new Date() },
    });
    if (purgeMedia) {
      const media = await this.prisma.media.findMany({
        where: { postId },
        select: { objectKey: true },
      });
      this.purge(media.map((m) => m.objectKey));
    }
    const communityId = post.communityId ?? null;
    if (removed.count === 0) return { changed: false, communityId };
    void this.events
      .emit(
        'post.deleted',
        { postId, communityId: post.communityId ?? undefined },
        [post.authorId],
      )
      .catch((err: unknown) =>
        this.logger.warn(`post.deleted broadcast failed: ${errorMessage(err)}`),
      );
    return { changed: true, communityId };
  }

  private async removeComment(commentId: string): Promise<boolean> {
    const comment = await this.prisma.comment.findUnique({
      where: { id: commentId },
      select: { postId: true, isDeleted: true },
    });
    if (!comment) throw new NotFoundException('The comment no longer exists.');
    if (comment.isDeleted) return false;
    // A tombstone with the text kept: every read path renders an isDeleted
    // comment without its text or author, and restore can bring it back.
    const removed = await this.prisma.comment.updateMany({
      where: { id: commentId, isDeleted: false },
      data: {
        isDeleted: true,
        deletedAt: new Date(),
        removalReason: MODERATION_REMOVAL_REASON,
      },
    });
    if (removed.count === 0) return false;
    await this.prisma.post.update({
      where: { id: comment.postId },
      data: { commentCount: { decrement: 1 } },
    });
    void this.events
      .emit('comment.deleted', { commentId, postId: comment.postId })
      .catch((err: unknown) =>
        this.logger.warn(
          `comment.deleted broadcast failed: ${errorMessage(err)}`,
        ),
      );
    return true;
  }

  private async removeCommunity(
    communityId: string,
    field: string,
    purgeMedia: boolean,
  ): Promise<boolean> {
    const community = await this.prisma.community.findUnique({
      where: { id: communityId },
      select: { avatarKey: true, coverKey: true },
    });
    if (!community) {
      throw new NotFoundException('The community no longer exists.');
    }
    if (field === 'avatar' || field === 'cover') {
      const key = field === 'avatar' ? community.avatarKey : community.coverKey;
      if (!key) return false;
      await this.prisma.community.update({
        where: { id: communityId },
        data:
          field === 'avatar'
            ? { avatarKey: null, avatarMedia: { disconnect: true } }
            : { coverKey: null, coverMedia: { disconnect: true } },
      });
      if (purgeMedia) this.purge([stripMediaPrefix(key)]);
      return true;
    }
    // The name or description: the whole community is taken down (soft).
    const removed = await this.prisma.community.updateMany({
      where: { id: communityId, deletedAt: null },
      data: { deletedAt: new Date() },
    });
    if (removed.count === 0) return false;
    void this.events
      .emit('community.deleted', { communityId })
      .catch((err: unknown) =>
        this.logger.warn(
          `community.deleted broadcast failed: ${errorMessage(err)}`,
        ),
      );
    return true;
  }

  private async removeCampusEvent(
    eventId: string,
    field: string,
    purgeMedia: boolean,
  ): Promise<boolean> {
    const event = await this.prisma.campusEvent.findUnique({
      where: { id: eventId },
      select: { posterUrl: true },
    });
    if (!event) throw new NotFoundException('The event no longer exists.');
    if (field === 'poster') {
      if (!event.posterUrl) return false;
      await this.prisma.campusEvent.update({
        where: { id: eventId },
        data: { posterUrl: null, poster: { disconnect: true } },
      });
      if (purgeMedia) this.purge([stripMediaPrefix(event.posterUrl)]);
      return true;
    }
    const removed = await this.prisma.campusEvent.updateMany({
      where: { id: eventId, deletedAt: null },
      data: { deletedAt: new Date() },
    });
    return removed.count > 0;
  }

  /**
   * Resets the profile fields named in `field` ("bio", "avatar",
   * "username+displayName+bio"…). Text goes to a neutral value; a picture is
   * unset, so the default avatar or cover shows.
   */
  private async clearProfileFields(
    userId: string,
    field: string,
    purgeMedia: boolean,
  ): Promise<boolean> {
    const user = await this.prisma.user.findUnique({
      where: { id: userId },
      select: {
        id: true,
        username: true,
        displayName: true,
        bio: true,
        avatar: true,
        cover: true,
      },
    });
    if (!user) throw new NotFoundException('The account no longer exists.');
    const fields = new Set(field.split('+'));
    const neutralUsername = `user_${user.id.replace(/-/g, '').slice(0, 12)}`;

    const data: {
      username?: string;
      displayName?: string;
      bio?: null;
      avatar?: null;
      avatarMedia?: { disconnect: true };
      cover?: null;
      coverMedia?: { disconnect: true };
    } = {};
    // Only fields that still hold something: resetting an empty bio is not a
    // removal, and the author is not told about one.
    if (fields.has('username') && user.username !== neutralUsername) {
      data.username = neutralUsername;
    }
    const neutralName = data.username ?? user.username;
    if (fields.has('displayName') && user.displayName !== neutralName) {
      data.displayName = neutralName;
    }
    if (fields.has('bio') && user.bio !== null) data.bio = null;
    if (fields.has('avatar') && user.avatar !== null) {
      data.avatar = null;
      data.avatarMedia = { disconnect: true };
    }
    if (fields.has('cover') && user.cover !== null) {
      data.cover = null;
      data.coverMedia = { disconnect: true };
    }
    if (Object.keys(data).length === 0) return false;

    await this.prisma.user.update({ where: { id: userId }, data });
    if (purgeMedia) {
      const keys = [
        fields.has('avatar') ? user.avatar : null,
        fields.has('cover') ? user.cover : null,
      ].filter((k): k is string => Boolean(k));
      this.purge(keys.map(stripMediaPrefix));
    }
    void this.events
      .emit('user.updated', {
        id: userId,
        username: data.username ?? user.username,
        ...('avatar' in data ? { avatar: null } : {}),
        ...('cover' in data ? { cover: null } : {}),
        ...(data.displayName ? { displayName: data.displayName } : {}),
      })
      .catch((err: unknown) =>
        this.logger.warn(`user.updated broadcast failed: ${errorMessage(err)}`),
      );
    return true;
  }

  private purge(keys: string[]): void {
    // Stored objects only: never a preset's URL, a CSS cover or a data URI.
    const real = keys.filter((k) => STORAGE_KEY_SHAPE.test(k));
    if (real.length === 0 || !this.mediaCleanup) return;
    void this.mediaCleanup.queueMediaDeletion(real);
  }

  private notify(
    dto: ReturnType<NotificationFactory['createModerationNotice']>,
  ): void {
    this.notifications
      .createNotification(dto)
      .catch((err: unknown) =>
        this.logger.warn(`Moderation notice failed: ${errorMessage(err)}`),
      );
  }
}

function profileNoun(field: string): string {
  if (field === 'avatar') return 'profile photo';
  if (field === 'cover') return 'cover photo';
  return 'profile details';
}

function cannotUndo(): ConflictException {
  return new ConflictException(
    'Removing this cleared it for good, so there is nothing to restore. The author can set it again.',
  );
}

/** "folder/abc123.jpg": what an uploaded object's key looks like. */
export const STORAGE_KEY_SHAPE = /^[a-z0-9][a-z0-9_-]*(?:\/[A-Za-z0-9_.-]+)+$/i;

/** Media references are stored as `/api/media/<key>` or as the bare key. */
export function stripMediaPrefix(ref: string): string {
  return ref.startsWith('/api/media/') ? ref.slice('/api/media/'.length) : ref;
}
