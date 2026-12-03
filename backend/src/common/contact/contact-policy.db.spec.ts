import { ForbiddenException } from '@nestjs/common';
import { MentionSource, NotificationEntityType } from '@prisma/client';
import { ActivitiesService } from '../../activities/activities.service';
import type { ActivityAuthorizationService } from '../../activities/activity-authorization.service';
import type { DomainEventService } from '../../events/domain-event.service';
import { MentionsService } from '../../mentions/mentions.service';
import { DmService } from '../../messages/dm/dm.service';
import { GroupChatsService } from '../../messages/group-chats/group-chats.service';
import { acceptRequestsFrom } from '../../messages/core/message-requests';
import { MessagesService } from '../../messages/messages.service';
import type { NotificationFactory } from '../../notifications/notification.factory';
import type { NotificationsService } from '../../notifications/notifications.service';
import type { PresenceService } from '../../presence/presence.service';
import { PrismaService } from '../../prisma/prisma.service';
import type { BlocksService } from '../../users/blocks.service';
import { allowAllRateLimit } from '../rate-limit/testing/rate-limit.mock';
import { stub } from '../testing/stub';
import type { VerificationAccessService } from '../verification/verification-access.service';
import {
  CONTACT_REFUSED_CODE,
  contactRefusals,
  type ContactChoice,
  type ContactSettingKey,
} from './contact-policy';

/**
 * "Who can contact me", enforced by the real services against a real Postgres:
 * every path that can start a chat, add to a group, invite to an activity or
 * mention, with each of the three choices.
 *
 * Needs a disposable database with every migration applied, named in BOTH
 * `DATABASE_URL` and `CONTACT_TEST_DATABASE_URL`, on localhost. Skipped
 * otherwise, so it can never run against a shared database.
 * contact-policy.spec.ts covers the wiring of each path without one.
 */
const TEST_URL = process.env.CONTACT_TEST_DATABASE_URL ?? '';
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

describeDb('who can contact me (database)', () => {
  // Each case walks every contact path.
  jest.setTimeout(60_000);

  let prisma: PrismaService;
  let dm: DmService;
  let messages: MessagesService;
  let groups: GroupChatsService;
  let activities: ActivitiesService;
  let mentions: MentionsService;
  let notified: string[] = [];
  let blocked = new Set<string>();
  const unverified = new Set<string>();

  const user = async (
    settings: Partial<Record<ContactSettingKey, ContactChoice>> = {},
  ) => {
    const id = uuid();
    await prisma.user.create({
      data: {
        id,
        username: `u_${id.slice(0, 8)}${seq}`,
        displayName: 'Someone',
        email: `${id}@example.test`,
        verificationStatus: 'VERIFIED',
        settings: { create: settings },
      },
    });
    return id;
  };
  const follow = (followerId: string, followingId: string) =>
    prisma.follow.create({ data: { followerId, followingId } });
  const directChat = async (a: string, b: string) => {
    const id = uuid();
    await prisma.conversation.create({
      data: {
        id,
        publicId: `d${id.replaceAll('-', '')}`,
        type: 'DM',
        participants: { create: [{ userId: a }, { userId: b }] },
      },
    });
    return id;
  };
  const group = async (owner: string) => {
    const id = uuid();
    await prisma.conversation.create({
      data: {
        id,
        publicId: `g${id.replaceAll('-', '')}`,
        type: 'GROUP',
        name: 'Hostel B',
        ownerId: owner,
        participants: { create: [{ userId: owner, role: 'OWNER' }] },
      },
    });
    return id;
  };
  const activity = (creatorId: string) =>
    prisma.crewActivity.create({
      data: {
        creatorId,
        title: 'Badminton',
        startDate: new Date(Date.now() + 864e5),
      },
    });
  const refusedWith = (message: string) => ({
    response: { code: CONTACT_REFUSED_CODE, message },
  });
  const NO_GROUPS = refusedWith("This person can't be added to groups.");

  beforeAll(async () => {
    prisma = new PrismaService();
    await prisma.$connect();
    const events = stub<DomainEventService>({ emit: () => Promise.resolve() });
    const blocks = stub<BlocksService>({
      isBlocked: (_a: string, b: string) => Promise.resolve(blocked.has(b)),
      filterBlockedUsers: (_v: string | null | undefined, ids: string[]) =>
        Promise.resolve(ids.filter((id) => !blocked.has(id))),
      getExcludedUserIds: () => Promise.resolve([...blocked]),
      getBlockedByUserIds: () => Promise.resolve([]),
    });
    // Answered without the database: `startDM` asks while its transaction is
    // open, and the test database has a single connection.
    const verification = stub<VerificationAccessService>({
      isEnforcementEnabled: () => true,
      isUserEligible: () => Promise.resolve(true),
      isEligibleStatus: () => true,
      getIneligibleUserIds: () => Promise.resolve([]),
      eligibleUserWhere: () => ({ verificationStatus: 'VERIFIED' as const }),
      assertCanMessageInConversation: (
        _conversationId: string,
        _senderId: string,
        ids: string[],
      ) =>
        ids.some((id) => unverified.has(id))
          ? Promise.reject(new ForbiddenException('Not verified'))
          : Promise.resolve(),
      assertUsersEligible: (ids: string[]) =>
        ids.some((id) => unverified.has(id))
          ? Promise.reject(new ForbiddenException('Not verified'))
          : Promise.resolve(),
    });
    const notifications = stub<NotificationsService>({
      createNotification: (dto: { recipientId: string } | null) => {
        if (dto) notified.push(dto.recipientId);
        return Promise.resolve(null);
      },
      createActivityInviteNotifications: () => Promise.resolve(),
    });
    const factory = stub<NotificationFactory>({
      createMention: (_actor: unknown, recipientId: string) => ({
        recipientId,
      }),
    });
    mentions = new MentionsService(prisma, notifications, factory);
    const deps = [
      prisma,
      stub<PresenceService>({
        getPresenceMany: () => Promise.resolve(new Map()),
      }),
      events,
      mentions,
      blocks,
      verification,
      allowAllRateLimit(),
    ] as const;
    dm = new DmService(...deps);
    messages = new MessagesService(...deps);
    groups = new GroupChatsService(...deps);
    activities = new ActivitiesService(
      prisma,
      notifications,
      factory,
      blocks,
      events,
      stub<ActivityAuthorizationService>({ assertCanManage: () => undefined }),
      undefined,
      undefined,
      undefined,
      verification,
    );
  });

  beforeEach(() => {
    notified = [];
    blocked = new Set();
  });

  afterAll(() => prisma.$disconnect());

  /** choice → who gets through: a stranger, and someone the owner follows. */
  const MATRIX: [ContactChoice, boolean, boolean][] = [
    ['everyone', true, true],
    ['following', false, true],
    ['nobody', false, false],
  ];

  describe.each(MATRIX)('%s', (choice, stranger, followed) => {
    it.each([
      ['a stranger', stranger, false],
      ['someone they follow', followed, true],
    ])('%s gets through: %s', async (_who, allowed, follows) => {
      const actor = await user();
      const make = async (settings: Parameters<typeof user>[0]) => {
        const id = await user(settings);
        if (follows) await follow(id, actor);
        // Following THEM never counts: only whom the owner follows.
        else await follow(actor, id);
        return id;
      };
      const check = async (work: Promise<unknown>, refusal: object) =>
        allowed
          ? expect(work).resolves.toBeDefined()
          : expect(work).rejects.toMatchObject(refusal);

      const friend = await user();

      // Groups: created with them, added to one, and an invite card.
      const g = { whoCanAddToGroups: choice };
      const g1 = await make(g);
      await check(groups.createGroup([g1], actor, 'Trip'), NO_GROUPS);
      await check(messages.startConversation([g1], actor, 'Trip'), NO_GROUPS);
      await check(
        messages.startConversation([g1, friend], actor),
        refusedWith("Someone you picked can't be added to groups."),
      );
      const groupId = await group(actor);
      await check(groups.buildGroupInvite(groupId, actor, g1), NO_GROUPS);
      await check(groups.addGroupMember(groupId, actor, g1), NO_GROUPS);
      for (const service of [messages, dm]) {
        const chat = await directChat(actor, await make(g));
        await service.sendMessage(actor, chat, { text: 'hi' });
        await check(
          service.sendMessage(actor, chat, {
            text: '',
            inviteData: { type: 'group_invite', groupId },
          }),
          NO_GROUPS,
        );
      }

      // Activities.
      const a = await make({ whoCanInviteToActivities: choice });
      const act = await activity(actor);
      const { results } = await activities.inviteFriends(act.id, actor, [a]);
      expect(results.map((r) => r.status)).toEqual([
        allowed ? 'INVITED' : 'NOT_ACCEPTING',
      ]);
      expect(
        await prisma.activityInvitation.count({ where: { inviteeId: a } }),
      ).toBe(allowed ? 1 : 0);

      // Mentions, named and @everyone, end in the same place.
      const mentioned = await make({ whoCanMention: choice });
      await mentions.persistAndNotify({
        mentions: [{ userId: mentioned, username: 'x', start: 0, end: 2 }],
        sourceType: MentionSource.POST,
        sourceId: uuid(),
        actor: { id: actor, username: 'a', displayName: null, avatar: null },
        entityType: NotificationEntityType.POST,
        entityId: uuid(),
        contextText: '@x',
      });
      expect(notified).toEqual(allowed ? [mentioned] : []);
    });
  });

  it('nobody is removed, and joining a group yourself is not affected', async () => {
    const [owner, member] = [
      await user(),
      await user({ whoCanAddToGroups: 'nobody' }),
    ];
    const groupId = await group(owner);
    const { code } = await groups.createInviteLink(groupId, owner);
    await groups.joinGroupByInvite(groupId, member, { code });
    await expect(
      groups.addGroupMember(groupId, owner, member),
    ).resolves.toMatchObject({ alreadyMember: true });
    await messages.sendMessage(owner, groupId, { text: 'welcome' });
    await messages.sendMessage(member, groupId, { text: 'hi' });
  });

  it('an admin can still approve a request to join', async () => {
    const [owner, asker] = [
      await user(),
      await user({ whoCanAddToGroups: 'nobody' }),
    ];
    const groupId = await group(owner);
    await prisma.conversationJoinRequest.create({
      data: { conversationId: groupId, userId: asker },
    });
    await expect(
      groups.acceptGroupJoinRequest(groupId, owner, asker),
    ).resolves.toMatchObject({ changed: true });
  });

  it('a block or a missing verification still refuses when everyone is allowed', async () => {
    const [actor, other, newcomer] = [await user(), await user(), await user()];
    unverified.add(newcomer);
    blocked.add(other);
    await expect(dm.startDM(actor, other)).rejects.toThrow();
    await expect(groups.createGroup([other], actor, 'Trip')).rejects.toThrow();
    await expect(
      groups.addGroupMember(await group(actor), actor, other),
    ).rejects.toThrow();
    blocked.clear();
    await expect(dm.startDM(actor, newcomer)).rejects.toThrow('Not verified');
  });

  it('a whole page of people is checked at once', async () => {
    const actor = await user();
    const open = await user();
    const closed = await user({
      whoCanInviteToActivities: 'nobody',
    });
    expect(await contactRefusals(prisma, actor, [open, closed])).toEqual(
      new Map([[closed, ['activity']]]),
    );
  });

  describe('edge cases', () => {
    const invite = async (activityId: string, host: string, who: string) =>
      (await activities.inviteFriends(activityId, host, [who])).results[0]
        ?.status;
    const inviteRow = (activityId: string, inviteeId: string) =>
      prisma.activityInvitation.findUniqueOrThrow({
        where: { activityId_inviteeId: { activityId, inviteeId } },
      });

    it.each([
      [
        'declined a while ago',
        { status: 'DECLINED', respondedAt: new Date(Date.now() - 5 * 36e5) },
      ],
      ['was withdrawn', { status: 'CANCELLED', revokedAt: new Date() }],
      ['ran out', { status: 'EXPIRED' }],
    ] as const)('an invite that %s can be sent again', async (_why, old) => {
      const [host, friend] = [await user(), await user()];
      const act = await activity(host);
      await prisma.activityInvitation.create({
        data: {
          activityId: act.id,
          inviterId: host,
          inviteeId: friend,
          ...old,
        },
      });
      expect(await invite(act.id, host, friend)).toBe('INVITED');
      expect(await inviteRow(act.id, friend)).toMatchObject({
        status: 'PENDING',
        revokedAt: null,
        respondedAt: null,
      });
    });

    it('the setting still refuses an invite sent again', async () => {
      const host = await user();
      const friend = await user({ whoCanInviteToActivities: 'nobody' });
      const act = await activity(host);
      await prisma.activityInvitation.create({
        data: {
          activityId: act.id,
          inviterId: host,
          inviteeId: friend,
          status: 'EXPIRED',
        },
      });
      expect(await invite(act.id, host, friend)).toBe('NOT_ACCEPTING');
      expect((await inviteRow(act.id, friend)).status).toBe('EXPIRED');
    });

    it('an account that is gone or not verified is not invited, and the rest are', async () => {
      const [host, friend, newcomer] = [
        await user(),
        await user(),
        await user(),
      ];
      await prisma.user.update({
        where: { id: newcomer },
        data: { verificationStatus: 'PENDING' },
      });
      const act = await activity(host);
      const { results } = await activities.inviteFriends(act.id, host, [
        uuid(),
        newcomer,
        friend,
      ]);
      expect(
        results.filter((r) => r.status === 'INVITED').map((r) => r.inviteeId),
      ).toEqual([friend]);
    });

    it('someone who left a group cannot be put back against their choice', async () => {
      const [owner, member] = [await user(), await user()];
      const groupId = await group(owner);
      await groups.addGroupMember(groupId, owner, member);
      await prisma.userSettings.update({
        where: { userId: member },
        data: { whoCanAddToGroups: 'nobody' },
      });
      await prisma.conversationParticipant.updateMany({
        where: { conversationId: groupId, userId: member },
        data: { leftAt: new Date() },
      });
      await expect(
        groups.addGroupMember(groupId, owner, member),
      ).rejects.toMatchObject(NO_GROUPS);
    });

    it('an account with no saved settings accepts everyone', async () => {
      const [actor, other] = [await user(), await user()];
      await prisma.userSettings.delete({ where: { userId: other } });
      await groups.createGroup([other], actor, 'Trip');
      expect(await contactRefusals(prisma, actor, [other])).toEqual(new Map());
    });

    it('unfollowing closes the door again at once', async () => {
      const actor = await user();
      const owner = await user({ whoCanAddToGroups: 'following' });
      await follow(owner, actor);
      await groups.createGroup([owner], actor, 'Trip');
      await prisma.follow.deleteMany({ where: { followerId: owner } });
      await expect(
        groups.createGroup([owner], actor, 'Trip'),
      ).rejects.toMatchObject(NO_GROUPS);
    });

    it.each([
      { type: 'group_invite' },
      { type: 'postShare' },
      { conversationId: true },
    ])('an invite card in another shape is refused too: %j', async (shape) => {
      const actor = await user();
      const owner = await user({ whoCanAddToGroups: 'nobody' });
      const chat = await directChat(actor, owner);
      const groupId = await group(actor);
      const inviteData =
        'conversationId' in shape
          ? { conversationId: groupId }
          : { ...shape, groupId };
      for (const service of [messages, dm]) {
        await expect(
          service.sendMessage(actor, chat, { text: 'hi', inviteData }),
        ).rejects.toMatchObject(NO_GROUPS);
      }
    });

    it('a mention in a group reaches only those who accept it', async () => {
      const owner = await user();
      const open = await user();
      const closed = await user({ whoCanMention: 'nobody' });
      const groupId = await group(owner);
      for (const id of [open, closed]) {
        await groups.addGroupMember(groupId, owner, id);
      }
      for (const service of [messages, groups]) {
        notified = [];
        await service.sendMessage(owner, groupId, {
          text: '@everyone hi',
          mentions: [
            { userId: 'everyone', username: 'everyone', start: 0, end: 9 },
          ],
        });
        await new Promise((r) => setTimeout(r, 300));
        expect(notified).toEqual([open]);
      }
    });
  });

  describe('message requests', () => {
    const boxes = async (viewer: string) => {
      const ids = async (box: 'all' | 'inbox' | 'requests') =>
        (
          await messages.getUserConversations(viewer, 50, 0, false, '', box)
        ).map((c) => c.internalId);
      return {
        all: await ids('all'),
        inbox: await ids('inbox'),
        requests: await ids('requests'),
      };
    };
    const row = (userId: string, conversationId: string) =>
      prisma.conversationParticipant.findUniqueOrThrow({
        where: { userId_conversationId: { userId, conversationId } },
      });

    it.each(['messages', 'dm'] as const)(
      'a stranger waits in Requests and a reply accepts them (%s)',
      async (path) => {
        const service = path === 'dm' ? dm : messages;
        const [actor, other] = [await user(), await user()];
        const chat = await directChat(actor, other);

        // The first message may alert; the ones after it wait quietly.
        const first = await service.sendMessage(actor, chat, { text: 'hi' });
        expect(first.unmutedRecipientIds).toEqual([other]);
        const next = await service.sendMessage(actor, chat, { text: 'hello?' });
        expect(next.recipientIds).toEqual([other]);
        expect(next.unmutedRecipientIds).toEqual([]);

        expect(await boxes(other)).toEqual({
          all: [chat], // what an installed app that knows no requests shows
          inbox: [],
          requests: [chat],
        });
        expect((await boxes(actor)).inbox).toEqual([chat]);
        expect((await messages.getUnreadSummary(other)).conversations).toEqual(
          [],
        );

        await service.sendMessage(other, chat, { text: 'hey' });
        expect((await boxes(other)).inbox).toEqual([chat]);
        const after = await service.sendMessage(actor, chat, { text: 'nice' });
        expect(after.unmutedRecipientIds).toEqual([other]);
      },
    );

    it('someone you follow, and a chat that already has messages, go to the inbox', async () => {
      const [actor, other] = [await user(), await user()];
      await follow(other, actor);
      const chat = await directChat(actor, other);
      await messages.sendMessage(actor, chat, { text: 'hi' });
      expect((await boxes(other)).inbox).toEqual([chat]);

      const stranger = await user();
      const old = await directChat(stranger, other);
      await messages.sendMessage(other, old, { text: 'before' });
      await prisma.conversation.update({
        where: { id: old },
        data: { lastMessageId: null },
      });
      await messages.sendMessage(stranger, old, { text: 'after' });
      expect((await boxes(other)).requests).toEqual([]);
    });

    it('accepting moves it, and only for the person it waits on', async () => {
      const [actor, other] = [await user(), await user()];
      const chat = await directChat(actor, other);
      await messages.sendMessage(actor, chat, { text: 'hi' });
      await messages.acceptMessageRequest(chat, actor);
      await messages.acceptMessageRequest(chat, await user()).catch(() => null);
      expect((await boxes(other)).requests).toEqual([chat]);
      await messages.acceptMessageRequest(chat, other);
      expect((await boxes(other)).inbox).toEqual([chat]);
    });

    it('opening one leaves no read time for the sender to see', async () => {
      const [actor, other] = [await user(), await user()];
      const chat = await directChat(actor, other);
      await messages.sendMessage(actor, chat, { text: 'hi' });
      await messages['_persistMarkAsRead'](chat, other);
      expect(await row(other, chat)).toMatchObject({
        unreadCount: 0,
        lastReadAt: null,
      });
      await messages.acceptMessageRequest(chat, other);
      await messages['_persistMarkAsRead'](chat, other);
      expect((await row(other, chat)).lastReadAt).not.toBeNull();
    });

    it('a deleted request stays deleted; a new message waits again, silently', async () => {
      const [actor, other] = [await user(), await user()];
      const chat = await directChat(actor, other);
      await messages.sendMessage(actor, chat, { text: 'hi' });
      await messages.deleteConversationForUser(chat, other);
      expect((await boxes(other)).all).toEqual([]);
      const again = await messages.sendMessage(actor, chat, { text: 'hi?' });
      expect(again.unmutedRecipientIds).toEqual([]);
      expect(await boxes(other)).toMatchObject({ inbox: [], requests: [chat] });
    });

    it("following the sender accepts theirs and nobody else's", async () => {
      const [a, b, other] = [await user(), await user(), await user()];
      const [fromA, fromB] = [
        await directChat(a, other),
        await directChat(b, other),
      ];
      await messages.sendMessage(a, fromA, { text: 'hi' });
      await messages.sendMessage(b, fromB, { text: 'hi' });
      expect(await acceptRequestsFrom(prisma, other, a)).toEqual([fromA]);
      expect(await boxes(other)).toMatchObject({
        inbox: [fromA],
        requests: [fromB],
      });
    });

    it('anyone can write to anyone, unless blocked or not verified', async () => {
      const [actor, other] = [await user(), await user()];
      const { id } = await dm.startDM(actor, other);
      await dm.sendMessage(actor, id, { text: 'hi' });
      expect((await boxes(other)).requests).toHaveLength(1);

      blocked.add(other);
      for (const service of [messages, dm]) {
        await expect(
          service.sendMessage(actor, id, { text: 'hi' }),
        ).rejects.toThrow('You can no longer send messages to this user.');
      }
      await expect(dm.startDM(actor, other)).rejects.toThrow();
      blocked.clear();

      const newcomer = await user();
      unverified.add(newcomer);
      await expect(dm.startDM(actor, newcomer)).rejects.toThrow('Not verified');
    });

    it('a blocked or no longer verified sender cannot be accepted', async () => {
      const [actor, other] = [await user(), await user()];
      const chat = await directChat(actor, other);
      await messages.sendMessage(actor, chat, { text: 'hi' });

      blocked.add(actor);
      expect((await boxes(other)).requests).toEqual([]);
      await expect(messages.acceptMessageRequest(chat, other)).rejects.toThrow(
        "You can't accept this request.",
      );
      blocked.clear();

      unverified.add(actor);
      await expect(messages.acceptMessageRequest(chat, other)).rejects.toThrow(
        'Not verified',
      );
      unverified.clear();
      expect((await boxes(other)).requests).toEqual([chat]);
    });

    it('a line the app wrote does not make a chat existing', async () => {
      const [actor, other] = [await user(), await user()];
      const chat = await directChat(actor, other);
      await messages.createSystemMessage(chat, actor, 'a left');
      await messages.sendMessage(actor, chat, { text: 'hi' });
      expect((await boxes(other)).requests).toEqual([chat]);
    });

    it('Instant Match chats and groups never wait', async () => {
      const [actor, other] = [await user(), await user()];
      const conv = await messages.createInstantMatchConversation(
        actor,
        other,
        'chess',
      );
      messages.registerInstantMatchGuard({
        assertCanSendInChat: () => Promise.resolve(),
        canReadChat: () => Promise.resolve(true),
      });
      await messages.sendMessage(actor, conv.internalId, { text: 'hi' });
      messages.registerInstantMatchGuard(null);
      expect((await row(other, conv.internalId)).isRequest).toBe(false);

      const groupId = await group(actor);
      await groups.addGroupMember(groupId, actor, other);
      await messages.sendMessage(actor, groupId, { text: 'hi' });
      expect((await row(other, groupId)).isRequest).toBe(false);
    });
  });
});
