import 'reflect-metadata';
import { ValidationPipe } from '@nestjs/common';
import { RealtimeGateway } from './realtime.gateway';
import { SendMessageDto } from '../messages/core/dto/send-message.dto';
import { createVerificationAccessMock } from '../common/verification/testing/verification-access.mock';
import { createLegalConsentMock } from '../common/legal/testing/legal-consent.mock';
import { allowAllRateLimit } from '../common/rate-limit/testing/rate-limit.mock';
import { stub } from '../common/testing/stub';
import type { SupabaseService } from '../supabase/supabase.service';
import type { MessagesService } from '../messages/messages.service';
import type { PresenceService } from '../presence/presence.service';
import type { InstantMatchService } from '../instant-match/instant-match.service';
import type { InstantMatchRateLimiter } from '../instant-match/instant-match.rate-limiter';
import type { PrismaService } from '../prisma/prisma.service';
import type { RedisService } from '../redis/redis.service';
import type { ActivityAuthorizationService } from '../activities/activity-authorization.service';
import type { BlocksService } from '../users/blocks.service';

/**
 * Conversation-scoped socket events: who may cause them, and what they accept.
 *
 * Typing indicators, delivery receipts and read marks used to be emitted into
 * whatever conversation the client named, participant or not, and the named id
 * went unvalidated into a Prisma `where` (an object there is a filter, not an
 * id). `message:send` forwarded its whole payload unvalidated, although the
 * HTTP route validates the same fields. Two presence handlers no client has
 * ever called took unbounded id lists.
 */
const ALICE = 'alice'; // a participant of c1
const MALLORY = 'mallory'; // not a participant of anything
const CONV = {
  id: 'c1',
  publicId: 'p1',
  // Filled only while the caller has not accepted it (a message request).
  participants: [] as { userId: string }[],
};

type Emit = jest.Mock<void, [string, unknown]>;
type ConvFindFirst = jest.Mock<Promise<typeof CONV | null>, [unknown]>;

function build() {
  const emitted: {
    room: string;
    event: string;
    payload: unknown;
    except?: string[];
  }[] = [];
  const findFirst: ConvFindFirst = jest.fn((args: unknown) => {
    // Resolves only when the caller is an active participant: the query must
    // carry the membership condition, not merely the id.
    const text = JSON.stringify(args);
    return Promise.resolve(
      text.includes(`"userId":"${ALICE}"`) && text.includes('participants')
        ? CONV
        : null,
    );
  });
  const markAsRead = jest.fn().mockResolvedValue({ success: true });
  const sendMessage = jest.fn().mockResolvedValue({
    id: 'm1',
    recipientIds: [],
    unmutedRecipientIds: [],
  });

  const gateway = new RealtimeGateway(
    stub<SupabaseService>({
      isConfigured: true,
      client: stub<SupabaseService['client']>({
        auth: { getUser: jest.fn() },
      }),
    }),
    stub<MessagesService>({ markAsRead, sendMessage }),
    stub<PresenceService>({ setOnline: jest.fn(), setOffline: jest.fn() }),
    stub<InstantMatchService>(),
    // The per-process limiter for ephemeral events: always allows here.
    stub<InstantMatchRateLimiter>({ consume: () => true }),
    stub<PrismaService>({
      conversation: { findFirst },
      conversationParticipant: { findMany: jest.fn().mockResolvedValue([]) },
    }),
    // No pub/sub: socket emits are delivered on this process directly.
    stub<RedisService>({
      getClient: jest.fn(),
      getPubClient: () => null,
      getSubClient: () => null,
    }),
    stub<ActivityAuthorizationService>(),
    stub<BlocksService>({
      getExcludedUserIds: jest.fn().mockResolvedValue([]),
    }),
    createVerificationAccessMock(),
    allowAllRateLimit(),
    createLegalConsentMock(),
    undefined,
  );
  // Records one entry per room, whether the gateway names one room or several,
  // and which sockets an emit excluded.
  const record =
    (room: string | string[], except?: string | string[]) =>
    (event: string, payload: unknown) => {
      for (const r of ([] as string[]).concat(room))
        emitted.push({
          room: r,
          event,
          payload,
          ...(except ? { except: ([] as string[]).concat(except) } : {}),
        });
      return true;
    };
  gateway.server = stub<RealtimeGateway['server']>({
    to: (room: string | string[]) => ({
      emit: jest.fn(record(room)),
      except: (except: string | string[]) => ({
        emit: jest.fn(record(room, except)),
      }),
    }),
  });

  return { gateway, emitted, findFirst, markAsRead, sendMessage };
}

/** A connected socket for `userId`: the gateway keeps identity in `socket.data`. */
function socketFor(userId: string) {
  const emit: Emit = jest.fn<void, [string, unknown]>();
  return stub<Parameters<RealtimeGateway['handleTypingStart']>[0]>({
    id: `sock-${userId}`,
    data: { userId, userName: userId },
    rooms: new Set<string>(),
    emit,
    join: jest.fn(),
    leave: jest.fn(),
    to: () => ({ emit: jest.fn() }),
  });
}

const rooms = (e: { room: string }[]) => e.map((x) => x.room).sort();

describe('conversation events: only participants may cause them', () => {
  it('relays typing from a participant to both room aliases', async () => {
    const { gateway, emitted } = build();
    await gateway.handleTypingStart(socketFor(ALICE), { conversationId: 'p1' });
    expect(rooms(emitted)).toEqual(['conv_c1', 'conv_p1']);
    expect(emitted[0].payload).toMatchObject({ userId: ALICE });
  });

  it('drops typing from someone who is not in the conversation', async () => {
    const { gateway, emitted } = build();
    await gateway.handleTypingStart(socketFor(MALLORY), {
      conversationId: 'c1',
    });
    await gateway.handleTypingStop(socketFor(MALLORY), {
      conversationId: 'c1',
    });
    expect(emitted).toEqual([]);
  });

  it('drops a delivery receipt from a non-participant, on both event names', async () => {
    const { gateway, emitted } = build();
    const data = { conversationId: 'c1', messageId: 'm1' };
    await gateway.handleMessageDelivered(socketFor(MALLORY), data);
    await gateway.handleMessageReceived(socketFor(MALLORY), data);
    expect(emitted).toEqual([]);
  });

  it("relays a participant's delivery receipt, attributed to them", async () => {
    const { gateway, emitted } = build();
    await gateway.handleMessageDelivered(socketFor(ALICE), {
      conversationId: 'c1',
      messageId: 'm1',
    });
    expect(rooms(emitted)).toEqual(['conv_c1', 'conv_p1']);
    expect(emitted[0].payload).toMatchObject({
      deliveredTo: ALICE,
      messageId: 'm1',
    });
  });

  it('neither marks nor announces a read by a non-participant', async () => {
    const { gateway, emitted, markAsRead } = build();
    await gateway.handleMarkSeen(socketFor(MALLORY), { conversationId: 'c1' });
    await gateway.handleMessagesSeen(socketFor(MALLORY), {
      conversationId: 'c1',
    });
    expect(markAsRead).not.toHaveBeenCalled();
    expect(emitted).toEqual([]);
  });

  it('tells the sender of a message request nothing when it is opened', async () => {
    const { gateway, emitted, findFirst, markAsRead } = build();
    findFirst.mockResolvedValue({ ...CONV, participants: [{ userId: ALICE }] });
    await gateway.handleMarkSeen(socketFor(ALICE), { conversationId: 'p1' });
    expect(markAsRead).toHaveBeenCalledWith('c1', ALICE);
    expect(emitted).toEqual([]);
  });

  it("marks and announces a participant's read", async () => {
    const { gateway, emitted, markAsRead } = build();
    await gateway.handleMarkSeen(socketFor(ALICE), { conversationId: 'p1' });
    expect(markAsRead).toHaveBeenCalledWith('c1', ALICE);
    expect(emitted.map((e) => e.event)).toContain('conversation:seen');
  });
});

describe('conversation events: ids are validated before any lookup', () => {
  const hostile: unknown[] = [{ not: '' }, ['c1'], 42, '', 'x'.repeat(500)];

  it.each(hostile)(
    'ignores conversationId %j without touching the database',
    async (id) => {
      const { gateway, emitted, findFirst, markAsRead } = build();
      const data = { conversationId: id, messageId: 'm1' } as unknown as {
        conversationId: string;
        messageId: string;
      };
      await gateway.handleTypingStart(socketFor(ALICE), data);
      await gateway.handleMessageDelivered(socketFor(ALICE), data);
      await gateway.handleMarkSeen(socketFor(ALICE), data);
      expect(findFirst).not.toHaveBeenCalled();
      expect(markAsRead).not.toHaveBeenCalled();
      expect(emitted).toEqual([]);
    },
  );
});

describe('message:send validates like the HTTP route', () => {
  const valid = {
    tempId: 't1',
    clientId: 't1',
    conversationId: 'c1',
    text: 'hi',
    mentions: [],
  };

  it('accepts the payload the client actually sends', async () => {
    const { gateway, sendMessage } = build();
    const ack = await gateway.handleSendMessage(socketFor(ALICE), valid);
    expect(ack).toMatchObject({ status: 'ok', tempId: 't1' });
    expect(sendMessage).toHaveBeenCalledWith(
      ALICE,
      'c1',
      expect.objectContaining({ text: 'hi', clientId: 't1' }),
    );
  });

  it("delivers to every recipient once, alerting only the unmuted, and syncs the sender's other tabs", async () => {
    const { gateway, sendMessage, emitted } = build();
    sendMessage.mockResolvedValueOnce({
      id: 'm1',
      recipientIds: [ALICE, 'bob', 'carol', 'dave'],
      unmutedRecipientIds: ['bob', 'dave'],
    });
    const socket = socketFor(ALICE);
    await gateway.handleSendMessage(socket, valid);

    const sent = emitted
      .filter((e) => e.event === 'message:new')
      .map((e) => ({
        room: e.room,
        alert: (e.payload as { alert: boolean }).alert,
        except: e.except,
      }))
      .sort((x, y) => x.room.localeCompare(y.room));
    expect(sent).toEqual([
      { room: ALICE, alert: false, except: [socket.id] },
      { room: 'bob', alert: true, except: undefined },
      { room: 'carol', alert: false, except: undefined },
      { room: 'dave', alert: true, except: undefined },
    ]);
  });

  it.each([
    ['text that is not a string', { text: { $gt: '' } }],
    ['a conversation id that is not a string', { conversationId: { not: '' } }],
    ['an oversized dimension', { width: 1e9 }],
  ])('answers %s with an error ack and sends nothing', async (_label, bad) => {
    const { gateway, sendMessage } = build();
    const ack = await gateway.handleSendMessage(socketFor(ALICE), {
      ...valid,
      ...bad,
    });
    expect(ack).toMatchObject({ status: 'error', tempId: 't1' });
    expect(sendMessage).not.toHaveBeenCalled();
  });
});

describe('HTTP send fallback (A10)', () => {
  it('accepts the exact payload the client sends to both transports', async () => {
    // main.ts's global pipe. The client's fallback posts the socket payload,
    // `tempId` and `conversationId` included, and this used to be a 400.
    const pipe = new ValidationPipe({
      whitelist: true,
      forbidNonWhitelisted: true,
      transform: true,
    });
    await expect(
      pipe.transform(
        {
          tempId: 't1',
          clientId: 't1',
          conversationId: 'c1',
          text: 'hi',
          mentions: [],
        },
        { type: 'body', metatype: SendMessageDto },
      ),
    ).resolves.toBeInstanceOf(SendMessageDto);
  });
});

describe('unused presence handlers are gone (A9)', () => {
  it('no longer exposes presence:get or presence:get_status', () => {
    const proto = RealtimeGateway.prototype as unknown as Record<
      string,
      unknown
    >;
    expect(proto.handleGetPresence).toBeUndefined();
    expect(proto.handlePresenceGetStatus).toBeUndefined();
  });
});

/**
 * Removal from a group takes effect on sockets that are already open.
 *
 * A connected socket joins a conversation's room under both of its names (the
 * internal id and the public one). The removal handler used to leave only the
 * name the request happened to carry, so the removed member's sockets stayed
 * in the other room and kept receiving the group's typing, presence and read
 * events. And the "is a participant" answer was cached for 30 s, so they could
 * keep emitting typing into the group until it expired.
 */
describe('group removal on live sockets', () => {
  function buildWithSocket() {
    const built = build();
    const socket = socketFor(ALICE);
    built.gateway.server = stub<RealtimeGateway['server']>({
      to: (room: string | string[]) => ({
        emit: jest.fn((event: string, payload: unknown) => {
          for (const r of ([] as string[]).concat(room))
            built.emitted.push({ room: r, event, payload });
        }),
      }),
      sockets: stub<RealtimeGateway['server']['sockets']>({
        adapter: stub<RealtimeGateway['server']['sockets']['adapter']>({
          rooms: new Map([[ALICE, new Set([socket.id])]]),
        }),
        sockets: new Map([[socket.id, socket]]),
      }),
    });
    return { ...built, socket };
  }

  const removal = (conversationId: string) => ({
    type: 'group:member_removed',
    timestamp: new Date().toISOString(),
    data: {
      conversationId,
      publicId: 'p1',
      internalId: 'c1',
      targetUserId: ALICE,
    },
    targetUserIds: [ALICE],
  });

  it('leaves both room names, whichever one the request used', async () => {
    const { gateway, socket } = buildWithSocket();
    gateway['handleDomainEvent'](removal('p1'));
    expect(socket.leave).toHaveBeenCalledWith('conv_p1');
    expect(socket.leave).toHaveBeenCalledWith('conv_c1');
    await Promise.resolve();
  });

  it('stops their typing reaching the group at once, not when a cached "yes" expires', async () => {
    const { gateway, emitted, findFirst, socket } = buildWithSocket();
    await gateway.handleTypingStart(socket, { conversationId: 'p1' });
    expect(emitted).toHaveLength(2);

    findFirst.mockResolvedValue(null); // the removal has committed
    gateway['handleDomainEvent'](removal('p1'));
    emitted.length = 0;
    await gateway.handleTypingStart(socket, { conversationId: 'p1' });
    expect(emitted).toEqual([]);
  });
});

/**
 * A message brings a hidden conversation back for its members. Their sockets
 * skipped its rooms at connect (only visible conversations are joined), so
 * until they reconnected they missed its typing, read and presence events. The
 * send path announces who it revived and the gateway joins them now.
 */
describe('a revived conversation on live sockets', () => {
  function buildWithSocket() {
    const built = build();
    const socket = socketFor(ALICE);
    const other = socketFor(MALLORY);
    built.gateway.server = stub<RealtimeGateway['server']>({
      to: (room: string | string[]) => ({
        emit: jest.fn((event: string, payload: unknown) => {
          for (const r of ([] as string[]).concat(room))
            built.emitted.push({ room: r, event, payload });
        }),
      }),
      sockets: stub<RealtimeGateway['server']['sockets']>({
        adapter: stub<RealtimeGateway['server']['sockets']['adapter']>({
          rooms: new Map([
            [ALICE, new Set([socket.id])],
            [MALLORY, new Set([other.id])],
          ]),
        }),
        sockets: new Map([
          [socket.id, socket],
          [other.id, other],
        ]),
      }),
    });
    return { ...built, socket, other };
  }

  const revived = {
    type: 'conversation:revived',
    timestamp: new Date().toISOString(),
    data: {
      conversationId: 'p1',
      publicId: 'p1',
      internalId: 'c1',
      userIds: [ALICE],
    },
    targetUserIds: [ALICE],
  };

  it('joins both room names for the revived members, and no one else', () => {
    const { gateway, socket, other, emitted } = buildWithSocket();
    gateway['handleDomainEvent'](revived);
    expect(socket.join).toHaveBeenCalledWith(['conv_c1', 'conv_p1']);
    expect(other.join).not.toHaveBeenCalled();
    // Server-side only: nothing is sent to any client.
    expect(emitted).toEqual([]);
  });

  it('lets their typing through at once, not when a cached "no" expires', async () => {
    const { gateway, emitted, findFirst, socket } = buildWithSocket();
    findFirst.mockResolvedValue(null); // hidden: not an active participant
    await gateway.handleTypingStart(socket, { conversationId: 'p1' });
    expect(emitted).toEqual([]);

    findFirst.mockResolvedValue(CONV); // the message revived it
    gateway['handleDomainEvent'](revived);
    await gateway.handleTypingStart(socket, { conversationId: 'p1' });
    expect(rooms(emitted)).toEqual(['conv_c1', 'conv_p1']);
  });
});
