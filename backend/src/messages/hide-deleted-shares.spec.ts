import { stub } from '../common/testing/stub';
import type { PrismaService } from '../prisma/prisma.service';
import { hideDeletedShares } from './core/hide-deleted-shares';

describe('hideDeletedShares', () => {
  const build = (liveIds: string[]) => {
    const findMany = jest.fn((_args: unknown) =>
      Promise.resolve(liveIds.map((id) => ({ id }))),
    );
    return {
      findMany,
      prisma: stub<PrismaService>({
        post: { findMany },
        community: { findMany },
      }),
    };
  };

  it('takes the words of a deleted post out of the chat, and only those', async () => {
    const { prisma } = build(['live']);
    const share = (id: string) => ({
      payload: {
        inviteData: { type: 'postShare', post: { id, text: 'words' } },
      },
    });
    const rows = [share('live'), share('gone')];
    await hideDeletedShares(prisma, rows);
    expect(rows[0].payload.inviteData.post.text).toBe('words');
    expect(rows[1].payload.inviteData.post).toEqual({
      id: 'gone',
      isDeleted: true,
      deleted: true,
    });
  });

  it('also in a reply that quotes it', async () => {
    const { prisma } = build([]);
    const quoted = {
      payload: { inviteData: { community: { id: 'gone', name: 'words' } } },
    };
    await hideDeletedShares(prisma, [
      { payload: { text: 'hi' }, replyTo: quoted },
    ]);
    expect(quoted.payload.inviteData.community.name).toBe('Deleted community');
  });

  it('asks nothing for a page without shares', async () => {
    const { prisma, findMany } = build([]);
    await hideDeletedShares(prisma, [
      { payload: { text: 'hi' } },
      { payload: null },
    ]);
    expect(findMany).not.toHaveBeenCalled();
  });
});
