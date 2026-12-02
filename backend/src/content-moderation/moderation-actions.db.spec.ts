import { ConfessionStatus, ModerationTargetType } from '@prisma/client';
import { stub } from '../common/testing/stub';
import type { DomainEventService } from '../events/domain-event.service';
import { NotificationFactory } from '../notifications/notification.factory';
import type { NotificationsService } from '../notifications/notifications.service';
import { PrismaService } from '../prisma/prisma.service';
import type { MediaCleanupService } from '../uploads/media-cleanup.service';
import {
  AUDIT_REMOVED_KEY,
  MODERATION_REMOVAL_REASON,
  ModerationActionsService,
} from './moderation-actions.service';

/**
 * Remove and restore against a real Postgres built from the migrations, for
 * every surface: what each removal writes, that the reads the app uses stop
 * returning it, and that a restore brings back exactly what was there.
 *
 * Needs a disposable database with the migrations applied, named in BOTH
 * `DATABASE_URL` and `CONTENT_MODERATION_TEST_DATABASE_URL`, on localhost.
 * Skipped otherwise, so it can never run against a shared database.
 */
const TEST_URL = process.env.CONTENT_MODERATION_TEST_DATABASE_URL ?? '';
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

describeDb('moderation actions (database)', () => {
  let prisma: PrismaService;
  let actions: ModerationActionsService;
  const createNotification = jest.fn((_dto: unknown) => Promise.resolve(null));
  const queueMediaDeletion = jest.fn((_keys: string[]) => Promise.resolve());
  const emit = jest.fn((..._args: unknown[]) => Promise.resolve());

  const newUser = async (): Promise<string> => {
    const id = uuid();
    await prisma.user.create({
      data: {
        id,
        username: `a${seq}${Date.now() % 1e6}`,
        displayName: 'Real Name',
        email: `${id}@test.local`,
        bio: 'a bio',
        avatar: '/api/media/avatars/a.jpg',
      },
    });
    return id;
  };

  const target = (
    targetType: ModerationTargetType,
    targetId: string,
    authorId: string | null,
    field = 'text',
  ) => ({ targetType, targetId, field, authorId });

  let adminId: string;

  /**
   * remove() followed by what a reviewer's decision writes next: the audit
   * row marked removed, which restore requires.
   */
  const removeAsModerator = async (
    t: ReturnType<typeof target>,
    options: Parameters<ModerationActionsService['remove']>[1],
  ) => {
    await actions.remove(t, options);
    await prisma.auditLog.create({
      data: {
        adminId,
        action: 'CONTENT_REMOVED',
        targetType: t.targetType,
        targetId: t.targetId,
        newValue: { decision: 'REMOVED', [AUDIT_REMOVED_KEY]: true },
      },
    });
  };

  beforeAll(async () => {
    prisma = new PrismaService();
    adminId = (
      await prisma.superAdmin.create({
        data: { email: `${uuid()}@admin.local`, passwordHash: 'x', name: 'R' },
      })
    ).id;
    actions = new ModerationActionsService(
      prisma,
      stub<NotificationsService>({ createNotification }),
      new NotificationFactory(),
      stub<DomainEventService>({ emit }),
      stub<MediaCleanupService>({ queueMediaDeletion }),
    );
  });

  beforeEach(() => {
    createNotification.mockClear();
    queueMediaDeletion.mockClear();
  });

  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('removes a post softly, keeps its comments, and restores it', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'bad post', commentCount: 1 },
    });
    await prisma.comment.create({
      data: { postId: post.id, authorId: author, text: 'a reply' },
    });
    await prisma.media.create({
      data: {
        objectKey: `posts/${uuid()}.jpg`,
        ownerId: author,
        postId: post.id,
        mimeType: 'image/jpeg',
      },
    });

    await removeAsModerator(
      target(ModerationTargetType.POST, post.id, author),
      {
        notify: true,
        noteToAuthor: 'Hate speech.',
      },
    );
    const removed = await prisma.post.findUniqueOrThrow({
      where: { id: post.id },
    });
    expect(removed.deletedAt).not.toBeNull();
    expect(await prisma.comment.count({ where: { postId: post.id } })).toBe(1);
    expect(queueMediaDeletion).not.toHaveBeenCalled();
    const notice = createNotification.mock.calls[0][0] as {
      recipientId: string;
      title: string;
      body: string;
      metadata: { kind: string; communityId: string | null };
    };
    expect(notice.recipientId).toBe(author);
    expect(notice.metadata).toMatchObject({
      kind: 'content_removed',
      // A personal post: nowhere for the notice to lead.
      communityId: null,
    });
    expect(notice.title).toBe('Your post was removed');
    expect(notice.body).toContain('Hate speech.');

    await actions.restore(target(ModerationTargetType.POST, post.id, author));
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .deletedAt,
    ).toBeNull();
  });

  it('purges a post’s files only when asked', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'x' },
    });
    const key = `posts/${uuid()}.jpg`;
    await prisma.media.create({
      data: { objectKey: key, ownerId: author, postId: post.id },
    });
    await actions.remove(target(ModerationTargetType.POST, post.id, author), {
      notify: false,
      purgeMedia: true,
    });
    expect(queueMediaDeletion).toHaveBeenCalledWith([key]);
    expect(createNotification).not.toHaveBeenCalled();
  });

  it('tombstones a comment with its text kept, and restores only that', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'x', commentCount: 1 },
    });
    const comment = await prisma.comment.create({
      data: { postId: post.id, authorId: author, text: 'nasty' },
    });

    await actions.remove(
      target(ModerationTargetType.COMMENT, comment.id, author),
      { notify: false },
    );
    const removed = await prisma.comment.findUniqueOrThrow({
      where: { id: comment.id },
    });
    expect(removed).toMatchObject({
      isDeleted: true,
      text: 'nasty',
      removalReason: MODERATION_REMOVAL_REASON,
    });
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .commentCount,
    ).toBe(0);

    // Removing twice changes nothing.
    await actions.remove(
      target(ModerationTargetType.COMMENT, comment.id, author),
      { notify: false },
    );
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .commentCount,
    ).toBe(0);

    await actions.restore(
      target(ModerationTargetType.COMMENT, comment.id, author),
    );
    expect(
      await prisma.comment.findUniqueOrThrow({ where: { id: comment.id } }),
    ).toMatchObject({ isDeleted: false, removalReason: null, text: 'nasty' });
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .commentCount,
    ).toBe(1);
  });

  it('refuses to restore a comment its author deleted', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'x' },
    });
    const comment = await prisma.comment.create({
      data: {
        postId: post.id,
        authorId: author,
        text: '',
        isDeleted: true,
        deletedByUser: true,
      },
    });
    await expect(
      actions.restore(target(ModerationTargetType.COMMENT, comment.id, author)),
    ).rejects.toThrow(/not removed by moderation/);
  });

  it('removes and restores a confession without notifying anyone', async () => {
    const author = await newUser();
    const college = await prisma.college.create({ data: { name: uuid() } });
    const profile = await prisma.confessionProfile.create({
      data: {
        userId: author,
        handle: `h${seq}`,
        handleKey: `h${seq}${Date.now() % 1e5}`,
      },
    });
    const confession = await prisma.confession.create({
      data: {
        collegeId: college.id,
        profileId: profile.id,
        content: 'a confession',
        contentHash: uuid(),
      },
    });
    await removeAsModerator(
      target(ModerationTargetType.CONFESSION, confession.id, author),
      { notify: true },
    );
    expect(
      (
        await prisma.confession.findUniqueOrThrow({
          where: { id: confession.id },
        })
      ).status,
    ).toBe(ConfessionStatus.REMOVED);
    expect(createNotification).not.toHaveBeenCalled();

    await actions.restore(
      target(ModerationTargetType.CONFESSION, confession.id, author),
    );
    expect(
      (
        await prisma.confession.findUniqueOrThrow({
          where: { id: confession.id },
        })
      ).status,
    ).toBe(ConfessionStatus.VISIBLE);
  });

  it('takes a community down for its text, and only clears an image', async () => {
    const owner = await newUser();
    const avatarKey = `communities/${uuid()}.jpg`;
    const media = await prisma.media.create({
      data: { objectKey: avatarKey, ownerId: owner },
    });
    const community = await prisma.community.create({
      data: {
        name: 'Bad name',
        slug: `c-${uuid()}`,
        ownerId: owner,
        avatarKey: `/api/media/${avatarKey}`,
        avatarMediaId: media.id,
      },
    });

    await actions.remove(
      target(ModerationTargetType.COMMUNITY, community.id, owner, 'avatar'),
      { notify: false, purgeMedia: true },
    );
    const cleared = await prisma.community.findUniqueOrThrow({
      where: { id: community.id },
    });
    expect(cleared).toMatchObject({
      avatarKey: null,
      avatarMediaId: null,
      deletedAt: null,
    });
    expect(queueMediaDeletion).toHaveBeenCalledWith([avatarKey]);
    await expect(
      actions.restore(
        target(ModerationTargetType.COMMUNITY, community.id, owner, 'avatar'),
      ),
    ).rejects.toThrow(/nothing to restore/);

    await removeAsModerator(
      target(ModerationTargetType.COMMUNITY, community.id, owner, 'name'),
      { notify: false },
    );
    expect(
      (
        await prisma.community.findUniqueOrThrow({
          where: { id: community.id },
        })
      ).deletedAt,
    ).not.toBeNull();
    await actions.restore(
      target(ModerationTargetType.COMMUNITY, community.id, owner, 'name'),
    );
    expect(
      (
        await prisma.community.findUniqueOrThrow({
          where: { id: community.id },
        })
      ).deletedAt,
    ).toBeNull();
  });

  it('clears a campus event poster, or takes the event down', async () => {
    const rep = await newUser();
    const college = await prisma.college.create({ data: { name: uuid() } });
    const posterKey = `events/${uuid()}.jpg`;
    const poster = await prisma.media.create({
      data: { objectKey: posterKey, ownerId: rep },
    });
    const now = new Date();
    const event = await prisma.campusEvent.create({
      data: {
        campusId: college.id,
        title: 'Event',
        posterUrl: posterKey,
        posterMediaId: poster.id,
        eventDate: now,
        startTime: now,
        endTime: new Date(now.getTime() + 3_600_000),
        hostedBy: 'Club',
        createdBy: rep,
      },
    });
    await actions.remove(
      target(ModerationTargetType.CAMPUS_EVENT, event.id, rep, 'poster'),
      { notify: false },
    );
    expect(
      await prisma.campusEvent.findUniqueOrThrow({ where: { id: event.id } }),
    ).toMatchObject({ posterUrl: null, posterMediaId: null, deletedAt: null });

    await removeAsModerator(
      target(ModerationTargetType.CAMPUS_EVENT, event.id, rep, 'title'),
      { notify: false },
    );
    expect(
      (await prisma.campusEvent.findUniqueOrThrow({ where: { id: event.id } }))
        .deletedAt,
    ).not.toBeNull();
    await actions.restore(
      target(ModerationTargetType.CAMPUS_EVENT, event.id, rep, 'title'),
    );
    expect(
      (await prisma.campusEvent.findUniqueOrThrow({ where: { id: event.id } }))
        .deletedAt,
    ).toBeNull();
  });

  it('resets the profile fields a flag names, and cannot undo it', async () => {
    const userId = await newUser();
    await actions.remove(
      target(
        ModerationTargetType.PROFILE,
        userId,
        userId,
        'username+displayName+bio',
      ),
      { notify: true },
    );
    const user = await prisma.user.findUniqueOrThrow({ where: { id: userId } });
    expect(user.username).toMatch(/^user_[0-9a-f]{12}$/);
    expect(user.displayName).toBe(user.username);
    expect(user.bio).toBeNull();
    expect(user.avatar).toBe('/api/media/avatars/a.jpg');
    const notice = createNotification.mock.calls[0][0] as { title: string };
    expect(notice.title).toBe('Your profile details were removed');

    await actions.remove(
      target(ModerationTargetType.PROFILE, userId, userId, 'avatar'),
      { notify: false },
    );
    expect(
      (await prisma.user.findUniqueOrThrow({ where: { id: userId } })).avatar,
    ).toBeNull();

    await expect(
      actions.restore(target(ModerationTargetType.PROFILE, userId, userId)),
    ).rejects.toThrow(/nothing to restore/);
  });

  it('reports no change, and sends no notice, for profile fields already empty', async () => {
    const userId = await newUser();
    await prisma.user.update({ where: { id: userId }, data: { bio: null } });
    await expect(
      actions.remove(
        target(ModerationTargetType.PROFILE, userId, userId, 'bio'),
        {
          notify: true,
        },
      ),
    ).resolves.toBe(false);
    expect(createNotification).not.toHaveBeenCalled();
  });

  it('never restores what the author deleted themselves', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'mine', deletedAt: new Date() },
    });
    await expect(
      actions.restore(target(ModerationTargetType.POST, post.id, author)),
    ).rejects.toThrow(/deleted by its author/);

    // Removed by a moderator, restored, then deleted by the author: the old
    // removal record is earlier than the author's deletion.
    const later = await prisma.post.create({
      data: { authorId: author, text: 'mine too' },
    });
    const t = target(ModerationTargetType.POST, later.id, author);
    await removeAsModerator(t, { notify: false });
    await actions.restore(t);
    await prisma.post.update({
      where: { id: later.id },
      data: { deletedAt: new Date(Date.now() + 60_000) },
    });
    await expect(actions.restore(t)).rejects.toThrow(/deleted by its author/);
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: later.id } }))
        .deletedAt,
    ).not.toBeNull();
  });

  it('restores a confession hidden automatically without any record', async () => {
    const author = await newUser();
    const college = await prisma.college.create({ data: { name: uuid() } });
    const profile = await prisma.confessionProfile.create({
      data: {
        userId: author,
        handle: `x${seq}`,
        handleKey: `x${seq}${Date.now() % 1e5}`,
      },
    });
    const hidden = await prisma.confession.create({
      data: {
        collegeId: college.id,
        profileId: profile.id,
        content: 'hidden',
        contentHash: uuid(),
        status: ConfessionStatus.HIDDEN,
      },
    });
    const deleted = await prisma.confession.create({
      data: {
        collegeId: college.id,
        profileId: profile.id,
        content: 'deleted by me',
        contentHash: uuid(),
        status: ConfessionStatus.REMOVED,
      },
    });
    await actions.restore(
      target(ModerationTargetType.CONFESSION, hidden.id, author),
    );
    expect(
      (await prisma.confession.findUniqueOrThrow({ where: { id: hidden.id } }))
        .status,
    ).toBe(ConfessionStatus.VISIBLE);
    await expect(
      actions.restore(
        target(ModerationTargetType.CONFESSION, deleted.id, author),
      ),
    ).rejects.toThrow(/deleted by its author/);
  });
});
