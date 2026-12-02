import { Injectable } from '@nestjs/common';
import {
  NotificationType,
  NotificationEntityType,
  Prisma,
} from '@prisma/client';

/**
 * The notification factory only ever reads a handful of fields off the records
 * it is handed, so these describe exactly that surface rather than restating
 * the Prisma models. Keeping them structural means any caller passing a fuller
 * row still satisfies them, while the fields actually used are checked.
 */
export interface NotificationActor {
  id: string;
  username?: string | null;
  displayName?: string | null;
  avatar?: string | null;
}

export interface NotificationPost {
  id: string;
  text?: string | null;
}

export interface NotificationComment {
  id: string;
  text?: string | null;
  postId?: string | null;
}

export interface NotificationActivity {
  id: string;
  title?: string | null;
  coverImage?: string | null;
  coverColor?: string | null;
}

export interface NotificationConversation {
  id: string;
  publicId?: string | null;
  name?: string | null;
  type?: string | null;
  avatarKey?: string | null;
  avatarMedia?: { url?: string | null; objectKey?: string | null } | null;
  isInstantMatch?: boolean | null;
  matchId?: string | null;
}

export interface CreateNotificationDto {
  recipientId: string;
  actorId?: string;
  type: NotificationType;
  entityType?: NotificationEntityType;
  entityId?: string;
  title: string;
  body: string;
  metadata: Prisma.InputJsonObject;
  expiresAt?: Date;
  /** Pre-populated actor data — skips the actor DB re-fetch in createNotification */
  prePopulatedActor?: {
    id: string;
    username: string;
    displayName: string | null;
    avatar: string | null;
  };
}

@Injectable()
export class NotificationFactory {
  createLike(
    actor: NotificationActor | null,
    post: NotificationPost,
    postAuthorId: string,
  ): CreateNotificationDto {
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    return {
      recipientId: postAuthorId,
      actorId: actor?.id,
      type: NotificationType.LIKE,
      entityType: NotificationEntityType.POST,
      entityId: post.id,
      title: 'New Like',
      body: `${actorName} liked your post.`,
      metadata: {
        version: 1,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        postId: post.id,
        postPreview: post?.text ? post.text.substring(0, 40) : '',
        aggregatedCount: 1,
      },
    };
  }

  /**
   * "Your post/comment was removed by a moderator."
   *
   * Only ever built when someone OTHER than the author deleted the content —
   * telling authors they deleted their own thing is noise, and the delete
   * paths make that decision before calling here.
   *
   * The actor is named by role, not by name. A moderation action is the
   * community acting, and putting a specific person on it invites the author
   * to take it up with them directly. The metadata still carries the actor so
   * the notification is attributable if it is ever disputed.
   *
   * `SYSTEM` rather than a new NotificationType: this is the app telling you
   * something happened to your content, which is exactly what SYSTEM already
   * means here, and it needs no enum migration to start working.
   */
  createContentRemoved(
    actor: NotificationActor | null,
    opts: {
      recipientId: string;
      contentType: 'post' | 'comment';
      removedBy: 'owner' | 'moderator';
      entityId: string;
      postId?: string | null;
      communityId?: string | null;
      communityName?: string | null;
      contentPreview?: string | null;
    },
  ): CreateNotificationDto | null {
    // No self-notifications, whatever the caller thinks it is doing.
    if (!opts.recipientId || opts.recipientId === actor?.id) return null;

    const roleLabel =
      opts.removedBy === 'owner' ? 'the community owner' : 'a moderator';
    const noun = opts.contentType === 'post' ? 'post' : 'comment';
    const where = opts.communityName ? ` in ${opts.communityName}` : '';

    return {
      recipientId: opts.recipientId,
      actorId: actor?.id,
      type: NotificationType.SYSTEM,
      entityType:
        opts.contentType === 'post'
          ? NotificationEntityType.POST
          : NotificationEntityType.COMMENT,
      entityId: opts.entityId,
      title: `Your ${noun} was removed`,
      body: `Your ${noun}${where} was removed by ${roleLabel}.`,
      metadata: {
        version: 1,
        kind: 'content_removed',
        contentType: opts.contentType,
        removedBy: opts.removedBy,
        actorName: actor?.displayName || actor?.username || 'Moderator',
        actorUsername: actor?.username || '',
        actorAvatar: actor?.avatar || null,
        postId: opts.postId || null,
        commentId: opts.contentType === 'comment' ? opts.entityId : null,
        communityId: opts.communityId || null,
        communityName: opts.communityName || null,
        contentPreview: opts.contentPreview
          ? String(opts.contentPreview).substring(0, 80)
          : '',
      },
    };
  }

  /**
   * "You are now a moderator of <community>."
   *
   * Sent at the moment of promotion so it lands whether or not the new
   * moderator reopens the community — the in-community welcome modal is the
   * richer version of this news, not a substitute for it.
   *
   * The permission list is deliberately NOT baked into the notification body.
   * A notification is a durable row: a list copied into it at write time would
   * still be claiming yesterday's permissions long after the set changed. The
   * modal reads the live list instead, and this stays a pointer to it.
   */
  createModeratorPromotion(
    actor: NotificationActor | null,
    opts: {
      recipientId: string;
      communityId: string;
      communityName?: string | null;
      communityAvatar?: string | null;
    },
  ): CreateNotificationDto | null {
    if (!opts.recipientId || opts.recipientId === actor?.id) return null;

    const communityName = opts.communityName || 'a community';
    return {
      recipientId: opts.recipientId,
      actorId: actor?.id,
      type: NotificationType.SYSTEM,
      entityType: NotificationEntityType.COMMUNITY,
      entityId: opts.communityId,
      title: "You're now a moderator",
      body: `You were made a moderator of ${communityName}.`,
      metadata: {
        version: 1,
        kind: 'moderator_promotion',
        communityId: opts.communityId,
        communityName: opts.communityName || null,
        communityAvatar: opts.communityAvatar || null,
        actorName: actor?.displayName || actor?.username || 'The owner',
        actorUsername: actor?.username || '',
        actorAvatar: actor?.avatar || null,
      },
    };
  }

  /**
   * Meetifyy's own moderators removed the recipient's content or asked them to
   * change their behaviour. No actor: the notice comes from the platform, not
   * from a person the recipient could look up.
   *
   * A removal reuses kind `content_removed`, which every client already
   * renders as a moderation notice with no link to follow (the content is
   * gone). A warning uses `moderation_warning`, which older clients show as a
   * plain system notification with its title and body.
   */
  createModerationNotice(opts: {
    recipientId: string;
    kind: 'removal' | 'warning';
    /** What was removed, in words: "post", "comment", "profile photo"… */
    noun: string;
    /** The moderator's note, shown to the recipient when present. */
    note?: string | null;
    entityType?: NotificationEntityType;
    entityId?: string;
    /** Where the content lived: clients open it rather than the removed item. */
    communityId?: string | null;
  }): CreateNotificationDto {
    const note = opts.note?.trim() ? ` ${opts.note.trim()}` : '';
    const removal = opts.kind === 'removal';
    // "profile details" is plural.
    const was = opts.noun.endsWith('details') ? 'were' : 'was';
    return {
      recipientId: opts.recipientId,
      type: NotificationType.SYSTEM,
      ...(opts.entityType ? { entityType: opts.entityType } : {}),
      ...(opts.entityId ? { entityId: opts.entityId } : {}),
      title: removal
        ? `Your ${opts.noun} ${was} removed`
        : 'A message from Meetifyy moderation',
      body: removal
        ? `Your ${opts.noun} ${was} removed for breaking the community guidelines.${note}`
        : `Please follow the community guidelines.${note}`,
      metadata: {
        version: 1,
        kind: removal ? 'content_removed' : 'moderation_warning',
        contentType: opts.noun,
        removedBy: 'meetifyy',
        communityId: opts.communityId ?? null,
        actorName: 'Meetifyy',
        actorUsername: '',
        actorAvatar: null,
      },
    };
  }

  createCommentLike(
    actor: NotificationActor | null,
    comment: NotificationComment,
    commentAuthorId: string,
  ): CreateNotificationDto {
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    return {
      recipientId: commentAuthorId,
      actorId: actor?.id,
      type: NotificationType.COMMENT_LIKE,
      entityType: NotificationEntityType.COMMENT,
      entityId: comment.id,
      title: 'New Comment Like',
      body: `${actorName} liked your comment.`,
      metadata: {
        version: 1,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        postId: comment.postId || null,
        commentId: comment.id,
        commentPreview: comment?.text ? comment.text.substring(0, 40) : '',
        aggregatedCount: 1,
      },
    };
  }

  createComment(
    actor: NotificationActor | null,
    comment: NotificationComment,
    post: NotificationPost,
    postAuthorId: string,
  ): CreateNotificationDto {
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    return {
      recipientId: postAuthorId,
      actorId: actor?.id,
      type: NotificationType.COMMENT,
      entityType: NotificationEntityType.COMMENT,
      entityId: comment.id,
      title: 'New Comment',
      body: `${actorName} commented: "${comment.text ? comment.text.substring(0, 40) : ''}"`,
      metadata: {
        version: 1,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        postId: post.id,
        commentId: comment.id,
        // A preview only; comments can run to 500 words.
        commentText: comment.text?.substring(0, 200) ?? '',
      },
    };
  }

  createCommentReply(
    actor: NotificationActor | null,
    comment: NotificationComment,
    post: NotificationPost,
    parentCommentAuthorId: string,
  ): CreateNotificationDto {
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    return {
      recipientId: parentCommentAuthorId,
      actorId: actor?.id,
      type: NotificationType.COMMENT,
      entityType: NotificationEntityType.COMMENT,
      entityId: comment.id,
      title: 'New Reply',
      body: `${actorName} replied to your comment: "${comment.text ? comment.text.substring(0, 40) : ''}"`,
      metadata: {
        version: 1,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        postId: post.id,
        commentId: comment.id,
        commentText: comment.text?.substring(0, 200) ?? '',
        isReply: true,
      },
    };
  }

  createMention(
    actor: NotificationActor | null,
    targetUserId: string,
    entityType: NotificationEntityType,
    entityId: string,
    contextText: string,
    extraMetadata?: Prisma.InputJsonObject,
  ): CreateNotificationDto {
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    return {
      recipientId: targetUserId,
      actorId: actor?.id,
      type: NotificationType.MENTION,
      entityType,
      entityId,
      title: 'New Mention',
      body: `${actorName} mentioned you.`,
      metadata: {
        version: 1,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        contextText: contextText ? contextText.substring(0, 40) : '',
        ...extraMetadata,
      },
    };
  }

  /**
   * "<username> joined your activity" — sent to the host the moment someone
   * joins. Joining is direct (there is no approval queue), so this is a plain
   * informational notification: no accept/reject affordance.
   *
   * The metadata carries everything the card needs to render without a second
   * fetch: the joiner's username and avatar, plus the activity's name and
   * cover image.
   */
  createActivityJoin(
    actor: NotificationActor | null,
    activity: NotificationActivity,
    activityCreatorId: string,
  ): CreateNotificationDto {
    const actorUsername = actor?.username || actor?.displayName || 'Someone';
    return {
      recipientId: activityCreatorId,
      actorId: actor?.id,
      type: NotificationType.JOIN_REQUEST,
      entityType: NotificationEntityType.ACTIVITY,
      entityId: activity.id,
      title: activity.title || 'Your activity',
      body: `${actorUsername} joined your activity.`,
      metadata: {
        version: 1,
        actorName: actorUsername,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        activityId: activity.id,
        activityName: activity.title || null,
        activityImage: activity.coverImage || null,
        activityColor: activity.coverColor || null,
      },
    };
  }

  /**
   * "<name> joined your community." / "<name> requested to join your community."
   *
   * Sent to the owner and to moderators allowed to review requests. New enum
   * values rather than JOIN_REQUEST: installed clients render JOIN_REQUEST as
   * "joined the activity", so reusing it would mislabel these on every build
   * already in the wild. Clients that do not know these types fall back to the
   * row's `body`, which is written to read correctly on its own.
   */
  createCommunityJoin(
    actor: NotificationActor | null,
    community: { id: string; name?: string | null; avatar?: string | null },
    recipientId: string,
    kind: 'joined' | 'requested',
  ): CreateNotificationDto | null {
    if (!recipientId || recipientId === actor?.id) return null;
    const actorName = actor?.displayName || actor?.username || 'Someone';
    const communityName = community.name || 'your community';
    const requested = kind === 'requested';
    return {
      recipientId,
      actorId: actor?.id,
      type: requested
        ? NotificationType.COMMUNITY_JOIN_REQUEST
        : NotificationType.COMMUNITY_JOIN,
      entityType: NotificationEntityType.COMMUNITY,
      entityId: community.id,
      title: requested ? 'Join request' : 'New member',
      body: requested
        ? `${actorName} requested to join ${communityName}.`
        : `${actorName} joined ${communityName}.`,
      metadata: {
        version: 1,
        actorName,
        actorUsername: actor?.username || '',
        actorAvatar: actor?.avatar || null,
        communityId: community.id,
        communityName: community.name || null,
        communityAvatar: community.avatar || null,
      },
    };
  }

  /**
   * A chat-message notification.
   *
   * `metadata.chatType` is what tells the client which surface to open, and it
   * is the only thing that does. An Instant Match message must open the
   * Instant Match chat — the dedicated overlay the match lives on — while a
   * normal message deep-links into Messages by conversationId. The two are
   * different screens, so a notification that does not say which one it means
   * can only guess, and the guess used to be Messages: a section the Instant
   * Match chat deliberately does not appear in.
   *
   * An instant notification therefore carries NO conversationId. There is
   * nothing for the client to route to by id — it asks Instant Match for the
   * user's current session and opens that — and omitting it makes it
   * impossible for a deep-link path to pick the id up by accident and drag a
   * temporary match into the normal messaging surface.
   */
  createMessage(
    actor: NotificationActor | null,
    conversation: NotificationConversation,
    targetUserId: string,
    messageText?: string,
  ): CreateNotificationDto | null {
    const isInstant =
      conversation?.type === 'INSTANT_MATCH' ||
      conversation?.isInstantMatch === true;

    if (isInstant) {
      const instantActor =
        actor?.displayName || actor?.username || 'Your match';
      const instantSnippet = messageText ? messageText.substring(0, 80) : '';
      return {
        recipientId: targetUserId,
        actorId: actor?.id,
        type: NotificationType.MESSAGE,
        entityType: NotificationEntityType.MESSAGE,
        // The match session, never the conversation: this notification must
        // not carry an id that /messages could route on.
        entityId: conversation?.matchId || conversation?.id,
        title: instantActor,
        body: instantSnippet
          ? `${instantActor}: ${instantSnippet}`
          : `${instantActor} sent you a message.`,
        metadata: {
          version: 1,
          chatType: 'instant',
          isInstantMatch: true,
          actorName: instantActor,
          actorUsername: actor?.username || '',
          actorAvatar: actor?.avatar || null,
          messageText: instantSnippet,
          isGroup: false,
        },
      };
    }

    const actorName = actor?.displayName || actor?.username || 'Someone';
    const actorUsername = actor?.username || '';
    const textSnippet = messageText ? messageText.substring(0, 80) : '';

    const isGroup = conversation?.type === 'GROUP';
    const convName = conversation?.name || (isGroup ? 'Group' : actorName);
    const convAvatar =
      conversation?.avatarMedia?.url || conversation?.avatarKey || null;

    const bodyText = textSnippet
      ? `${actorName}: ${textSnippet}`
      : `${actorName} sent you a message.`;
    const titleText = isGroup ? convName : actorName;
    const pubId = conversation?.publicId || conversation?.id;
    const intId = conversation?.id;

    return {
      recipientId: targetUserId,
      actorId: actor?.id,
      type: NotificationType.MESSAGE,
      entityType: NotificationEntityType.MESSAGE,
      entityId: pubId || intId,
      title: titleText,
      body: bodyText,
      metadata: {
        version: 1,
        chatType: 'normal',
        isInstantMatch: false,
        actorName,
        actorUsername,
        actorAvatar: actor?.avatar || null,
        conversationId: pubId,
        publicId: pubId,
        internalId: intId,
        conversationName: convName,
        conversationType: conversation?.type || 'DIRECT',
        conversationAvatar: convAvatar,
        messageText: textSnippet,
        isGroup,
      },
    };
  }
}
