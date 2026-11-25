import { PrismaService } from '../prisma/prisma.service';
import { stub } from '../common/testing/stub';
import { allowAllRateLimit } from '../common/rate-limit/testing/rate-limit.mock';
import type { PresenceService } from '../presence/presence.service';
import type { DomainEventService } from '../events/domain-event.service';
import type { MentionsService } from '../mentions/mentions.service';
import type { BlocksService } from '../users/blocks.service';
import type { VerificationAccessService } from '../common/verification/verification-access.service';
import { MessagesService } from './messages.service';
import { MessagingCoreService } from './core/messaging-core.service';

/**
 * The delivery guarantees of the messaging-reliability work, against a real
 * Postgres (the end-to-end Socket.IO rig stores messages in memory):
 *
 * - a send is stored once per (sender, clientId), however often it is retried
 *   or raced, and a retry is delivered again to the recipients but alerts no
 *   one (empty unmuted list);
 * - a replay leaves out anyone with a block either way, as a fresh send does;
 * - catch-up names each message's chat by its PUBLIC id, with the internal
 *   id beside it, and pages by (createdAt, id) without losing or repeating a
 *   row.
 *
 * Needs a disposable database with every migration applied (the PGlite rig,
 * or a local Postgres), named in BOTH `DATABASE_URL` and
 * `MESSAGING_TEST_DATABASE_URL`, on localhost. Skipped otherwise, so it can
 * never run against a shared database.
 */
const TEST_URL = process.env.MESSAGING_TEST_DATABASE_URL ?? '';
const runnable =
  TEST_URL !== '' &&
  process.env.DATABASE_URL === TEST_URL &&
  /@(127\.0\.0\.1|localhost):\d+\//.test(TEST_URL);
const describeDb = runnable ? describe : describe.skip;

let seq = 0;
const uuid = () => {
  seq += 1;
  const n = (Date.now() % 1e8).toString(16).padStart(8, '0');
  return `${n}-0000-4000-8000-${seq.toString(16).padStart(12, '0')}`;
};

describeDb('message delivery guarantees (database)', () => {
  let prisma: PrismaService;
  let service: MessagesService;
  let blocked = new Map<string, string[]>();

  const user = async (name: string) => {
    const id = uuid();
    await prisma.user.create({
      data: {
        id,
        username: `${name}_${id.slice(-6)}`,
        displayName: name,
        email: `${name}_${id.slice(-6)}@example.test`,
      },
    });
    return id;
  };

  /** A group chat between [members] (the first owns it); its ids. */
  const chat = async (members: string[]) => {
    const id = uuid();
    const publicId = `g${id.slice(-10)}`;
    await prisma.conversation.create({
      data: {
        id,
        publicId,
        type: 'GROUP',
        name: 'Hostel B',
        ownerId: members[0],
        participants: {
          create: members.map((userId, i) => ({
            userId,
            role: i === 0 ? 'OWNER' : 'MEMBER',
          })),
        },
      },
    });
    return { id, publicId };
  };

  beforeAll(async () => {
    prisma = new PrismaService();
    await prisma.$connect();
    service = new MessagesService(
      prisma,
      stub<PresenceService>({}),
      stub<DomainEventService>({ emit: () => Promise.resolve() }),
      // No @mentions in these messages.
      stub<MentionsService>({ sanitize: () => Promise.resolve([]) }),
      stub<BlocksService>({
        isBlocked: () => Promise.resolve(false),
        filterBlockedUsers: (_viewer: string, ids: string[]) =>
          Promise.resolve(ids),
        getExcludedUserIds: (id: string) =>
          Promise.resolve(blocked.get(id) ?? []),
        // The DM/group path asks which users the sender blocked.
        getBlockedByUserIds: (id: string) =>
          Promise.resolve(blocked.get(id) ?? []),
      }),
      stub<VerificationAccessService>({
        isEnforcementEnabled: () => false,
        getIneligibleUserIds: () => Promise.resolve([]),
        assertUsersEligible: () => Promise.resolve(),
        assertCanMessageInConversation: () => Promise.resolve(),
      }),
      allowAllRateLimit(),
    );
  });

  beforeEach(() => {
    blocked = new Map();
  });

  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('a retried send is stored once and delivered again without an alert', async () => {
    const [alice, bob, cara] = [
      await user('alice'),
      await user('bob'),
      await user('cara'),
    ];
    const c = await chat([alice, bob, cara]);

    const first = await service.sendMessage(alice, c.publicId, {
      text: 'see you at 6',
      clientId: 'c-retry-1',
    });
    const retry = await service.sendMessage(alice, c.publicId, {
      text: 'see you at 6',
      clientId: 'c-retry-1',
    });

    expect(retry.id).toBe(first.id);
    expect([...first.recipientIds].sort()).toEqual([bob, cara].sort());
    expect([...retry.recipientIds].sort()).toEqual([bob, cara].sort());
    expect(first.unmutedRecipientIds.length).toBeGreaterThan(0);
    expect(retry.unmutedRecipientIds).toEqual([]);
    expect(
      await prisma.message.count({ where: { conversationId: c.id } }),
    ).toBe(1);
  });

  it('two racing copies of one send store one row', async () => {
    const [alice, bob] = [await user('alice'), await user('bob')];
    const c = await chat([alice, bob]);

    const [a, b] = await Promise.all([
      service.sendMessage(alice, c.publicId, {
        text: 'once',
        clientId: 'c-race-1',
      }),
      service.sendMessage(alice, c.publicId, {
        text: 'once',
        clientId: 'c-race-1',
      }),
    ]);

    expect(a.id).toBe(b.id);
    expect(
      await prisma.message.count({ where: { conversationId: c.id } }),
    ).toBe(1);
  });

  it('a replay leaves out anyone with a block either way with the sender', async () => {
    const [alice, bob, cara] = [
      await user('alice'),
      await user('bob'),
      await user('cara'),
    ];
    const c = await chat([alice, bob, cara]);
    await service.sendMessage(alice, c.publicId, {
      text: 'hi',
      clientId: 'c-block-1',
    });

    blocked.set(alice, [cara]);
    const retry = await service.sendMessage(alice, c.publicId, {
      text: 'hi',
      clientId: 'c-block-1',
    });
    expect(retry.recipientIds).toEqual([bob]);
  });

  it('catch-up names the chat by its public id and pages without gaps or repeats', async () => {
    const [alice, bob] = [await user('alice'), await user('bob')];
    const c = await chat([alice, bob]);
    const since = new Date(Date.now() - 60_000).toISOString();

    const sent: string[] = [];
    for (let i = 0; i < 7; i++) {
      const m = await service.sendMessage(alice, c.publicId, {
        text: `missed ${i}`,
        clientId: `c-catchup-${i}`,
      });
      sent.push(m.id);
    }

    const seen: string[] = [];
    let after: string | undefined;
    for (let page = 0; page < 20; page++) {
      const res = await service.getCatchupMessages(bob, since, after);
      for (const m of res.messages) {
        if (m.internalId !== c.id) continue;
        expect(m.conversationId).toBe(c.publicId);
        expect(m.publicId).toBe(c.publicId);
        seen.push(m.id);
      }
      if (!res.hasMore || !res.cursor) break;
      after = res.cursor;
    }

    expect(seen).toEqual(sent);
  });

  it('every send path links the upload it carries, and forwards link it too', async () => {
    const [alice, bob] = [await user('alice'), await user('bob')];
    const c = await chat([alice, bob]);
    const d = await chat([alice, bob]);
    const key = `chat/${uuid().replace(/-/g, '')}.webp`;
    const media = await prisma.media.create({
      data: { objectKey: key, storageKey: key, ownerId: alice },
    });
    const linkOf = async (id: string) =>
      (await prisma.message.findUnique({ where: { id } }))?.attachmentMediaId;

    // The socket path (MessagesService), with the relative API form.
    const viaSocket = await service.sendMessage(alice, c.publicId, {
      text: '',
      mediaUrl: `/api/media/${key}`,
      mediaType: 'image',
      clientId: 'c-link-1',
    });
    expect(await linkOf(viaSocket.id)).toBe(media.id);

    // The DM/group REST path (MessagingCoreService), with the bare key.
    const viaCore = await MessagingCoreService.prototype.sendMessage.call(
      service,
      alice,
      c.publicId,
      { text: '', mediaUrl: key, mediaType: 'image', clientId: 'c-link-2' },
    );
    expect(await linkOf(viaCore.id)).toBe(media.id);

    // A forward is a send of its own, linking the same upload.
    const forwarded = await service.forwardMessage(
      viaSocket.id,
      [d.publicId],
      alice,
    );
    const copy = await prisma.message.findFirst({
      where: { conversationId: d.id },
      select: { id: true },
    });
    expect(forwarded.count).toBe(1);
    expect(await linkOf(copy!.id)).toBe(media.id);

    // A URL that names nothing stored here links nothing.
    const gif = await service.sendMessage(alice, c.publicId, {
      text: '',
      mediaUrl: 'https://media.giphy.com/x/giphy.gif',
      mediaType: 'gif',
      clientId: 'c-link-3',
    });
    expect(await linkOf(gif.id)).toBeNull();
  });
});
