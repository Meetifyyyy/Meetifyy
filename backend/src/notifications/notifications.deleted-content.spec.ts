import { ConfigService } from '@nestjs/config';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { BlocksService } from '../users/blocks.service';
import { DomainEventService } from '../events/domain-event.service';
import { PrismaService } from '../prisma/prisma.service';
import { RedisService } from '../redis/redis.service';
import { stub } from '../common/testing/stub';
import { NotificationsService } from './notifications.service';

describe('notifications about deleted content', () => {
  const build = () => {
    const findMany = jest.fn((_args: { where: unknown }) =>
      Promise.resolve([{ id: 'n1', recipientId: 'them' }]),
    );
    const deleteMany = jest.fn((_args: unknown) =>
      Promise.resolve({ count: 1 }),
    );
    const emit = jest.fn((_type: string, _data: unknown, _to?: string[]) =>
      Promise.resolve(),
    );
    const service = new NotificationsService(
      stub<PrismaService>({
        comment: { findMany: () => Promise.resolve([{ id: 'c1' }]) },
        notification: {
          findMany,
          deleteMany,
          count: () => Promise.resolve(0),
        },
      }),
      stub<DomainEventService>({ emit }),
      stub<ConfigService>({}),
      stub<RedisService>({ getClient: () => null }),
      new EventEmitter2(),
      stub<BlocksService>({ getExcludedUserIds: () => Promise.resolve([]) }),
    );
    const send = (type: string, data: unknown) =>
      service.removeForDeletedContent({ type, data, timestamp: '' });
    return { send, findMany, deleteMany, emit };
  };

  it('go with the post and its comments, on every open device', async () => {
    const { send, findMany, deleteMany, emit } = build();
    await send('post.deleted', { postId: 'p' });
    expect(findMany.mock.calls[0][0].where).toEqual({
      entityId: { in: ['p', 'c1'] },
      type: { not: 'SYSTEM' },
    });
    expect(deleteMany).toHaveBeenCalledWith({ where: { id: { in: ['n1'] } } });
    expect(emit).toHaveBeenCalledWith(
      'notification:cancelled',
      { notificationId: 'n1', recipientId: 'them' },
      ['them'],
    );
  });

  it('leave the rest of the post alone when one comment is deleted', async () => {
    const { send, findMany } = build();
    await send('comment.deleted', { commentId: 'c9', postId: 'p' });
    expect(findMany.mock.calls[0][0].where).toMatchObject({
      entityId: { in: ['c9'] },
    });
  });
});
