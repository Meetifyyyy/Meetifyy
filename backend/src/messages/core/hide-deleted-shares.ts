import type { Prisma } from '@prisma/client';
import type { PrismaService } from '../../prisma/prisma.service';
import { isRecord } from '../../common/utils/type-guards.util';

/** The post or community copied into a message when it was shared. */
function sharedEntity(
  payload: unknown,
  key: 'post' | 'community',
): { invite: Record<string, unknown>; id: string } | null {
  const invite = isRecord(payload) ? payload.inviteData : null;
  const entity = isRecord(invite) ? invite[key] : null;
  if (!isRecord(invite) || !isRecord(entity)) return null;
  return typeof entity.id === 'string' && entity.id
    ? { invite, id: entity.id }
    : null;
}

/**
 * A post or community shared into a chat is copied into the message, so the
 * chat would go on showing one that has since been deleted. Replaces each such
 * copy, in the rows given, before they are sent.
 */
export async function hideDeletedShares(
  prisma: Pick<PrismaService, 'post' | 'community'>,
  rows: {
    payload: Prisma.JsonValue;
    replyTo?: { payload: Prisma.JsonValue } | null;
  }[],
): Promise<void> {
  // A reply quotes the message it answers, so that copy counts too.
  const messages = rows.flatMap((r) => (r.replyTo ? [r, r.replyTo] : [r]));
  const shared = (key: 'post' | 'community') =>
    messages.flatMap((r) => sharedEntity(r.payload, key) ?? []);
  const posts = shared('post');
  const communities = shared('community');
  const live = async (
    found: { id: string }[],
    find: (ids: string[]) => Promise<{ id: string }[]>,
  ) =>
    new Set(
      found.length > 0
        ? (await find([...new Set(found.map((f) => f.id))])).map((r) => r.id)
        : [],
    );
  // Looked up as "still there": an account's purge deletes rows outright.
  const [livePosts, liveCommunities] = await Promise.all([
    live(posts, (ids) =>
      prisma.post.findMany({
        where: { id: { in: ids }, deletedAt: null },
        select: { id: true },
      }),
    ),
    live(communities, (ids) =>
      prisma.community.findMany({
        where: { id: { in: ids }, deletedAt: null },
        select: { id: true },
      }),
    ),
  ]);
  for (const { invite, id } of posts) {
    if (!livePosts.has(id))
      invite.post = { id, isDeleted: true, deleted: true };
  }
  for (const { invite, id } of communities) {
    if (!liveCommunities.has(id)) {
      invite.community = { id, isDeleted: true, name: 'Deleted community' };
    }
  }
}
