import { Prisma } from '@prisma/client';

/**
 * Message requests: the first message from someone you do not follow opens
 * the chat in your Requests list instead of your inbox.
 *
 * `ConversationParticipant.isRequest` on the RECIPIENT's row is the whole
 * state. It is set with the chat's first message and cleared when they accept,
 * reply, or follow the sender. The sender is never told either way: a waiting
 * chat raises no alerts after its first message and sends no read receipts.
 * Deleting a request is deleting the chat; a later message lands in Requests
 * again, silently.
 */

/** Which of a viewer's chats a list is for. 'all' is every app before this. */
export type ConversationBox = 'all' | 'inbox' | 'requests';

export function boxWhere(
  box: ConversationBox,
): Pick<Prisma.ConversationParticipantWhereInput, 'isRequest'> {
  return box === 'all' ? {} : { isRequest: box === 'requests' };
}

/**
 * Whether this send opens a request: the first message of a direct chat, to
 * someone who does not follow the sender. `lastMessageId` comes with the
 * conversation the send already loads, so a chat with a message in it costs
 * no query. Instant Match chats are exempt: both people agreed to them.
 */
export async function opensMessageRequest(
  db: Pick<Prisma.TransactionClient, '$queryRaw'>,
  conv: {
    id: string;
    type: string;
    isInstantMatch?: boolean | null;
    lastMessageId?: string | null;
  },
  senderId: string,
  otherUserIds: readonly string[],
): Promise<boolean> {
  if (conv.type !== 'DM' || conv.isInstantMatch || conv.lastMessageId) {
    return false;
  }
  const [recipientId] = otherUserIds;
  if (!recipientId) return false;
  const rows = await db.$queryRaw<{ opens: boolean }[]>`
    SELECT NOT EXISTS (
      SELECT 1 FROM "Follow"
      WHERE "followerId" = ${recipientId} AND "followingId" = ${senderId}
    ) AND NOT EXISTS (
      -- An old chat may have messages and no recorded last one.
      SELECT 1 FROM "Message"
      WHERE "conversationId" = ${conv.id} AND "type" <> 'SYSTEM'
    ) AS "opens"`;
  return rows[0]?.opens === true;
}

/**
 * Following someone accepts the request they had waiting. Returns the chats
 * that moved to the inbox.
 */
export async function acceptRequestsFrom(
  db: Pick<Prisma.TransactionClient, '$queryRaw'>,
  ownerId: string,
  senderId: string,
): Promise<string[]> {
  const rows = await db.$queryRaw<{ conversationId: string }[]>`
    UPDATE "ConversationParticipant" mine
    SET "isRequest" = false
    WHERE mine."userId" = ${ownerId}
      AND mine."isRequest"
      AND EXISTS (
        SELECT 1 FROM "ConversationParticipant" other
        WHERE other."conversationId" = mine."conversationId"
          AND other."userId" = ${senderId}
      )
    RETURNING mine."conversationId"`;
  return rows.map((r) => r.conversationId);
}
