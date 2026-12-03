import { ConfessionStatus, ReportTargetType } from '@prisma/client';
import { PrismaService } from '../prisma/prisma.service';
import { ContentRetentionService } from './content-retention.service';

/**
 * The retention rule against a real Postgres built from the migrations.
 *
 * Needs a disposable database named in BOTH `DATABASE_URL` and
 * `CONTENT_RETENTION_TEST_DATABASE_URL`, on localhost. Skipped otherwise, so it
 * can never run against a shared database.
 */
const TEST_URL = process.env.CONTENT_RETENTION_TEST_DATABASE_URL ?? '';
const runnable =
  TEST_URL !== '' &&
  process.env.DATABASE_URL === TEST_URL &&
  /@(127\.0\.0\.1|localhost):\d+\//.test(TEST_URL);
const describeDb = runnable ? describe : describe.skip;

const NOW = new Date('2026-12-03T10:00:00.000Z');
const daysAgo = (n: number) => new Date(NOW.getTime() - n * 86_400_000);

describeDb('content retention (database)', () => {
  let prisma: PrismaService;
  let service: ContentRetentionService;

  beforeAll(async () => {
    prisma = new PrismaService();
    service = new ContentRetentionService(prisma);
    await prisma.user.create({
      data: { id: 'u', username: 'u', displayName: 'U', email: 'u@test.local' },
    });
    await prisma.college.create({
      data: { id: 'col', name: 'Col', slug: 'col' },
    });
    await prisma.confessionProfile.create({
      data: { id: 'cp', userId: 'u', handle: 'owl', handleKey: 'owl' },
    });
  });

  afterAll(() => prisma.$disconnect());

  const post = (id: string, deletedAt: Date | null) =>
    prisma.post.create({
      data: { id, authorId: 'u', text: 'words', deletedAt },
    });
  const report = (targetType: ReportTargetType, targetId: string) =>
    prisma.report.create({
      data: { reporterId: 'u', targetType, targetId, reason: 'SPAM' },
    });
  const textOf = async (id: string) =>
    (await prisma.post.findUniqueOrThrow({ where: { id } })).text;

  it('erases after 30 days, or 180 when reported, and never live content', async () => {
    await post('live', null);
    await post('day29', daysAgo(29));
    await post('day31', daysAgo(31));
    await post('reported31', daysAgo(31));
    await post('reported181', daysAgo(181));
    await report('POST', 'reported31');
    await report('POST', 'reported181');
    await prisma.moderationFlag.create({
      data: {
        targetType: 'POST',
        targetId: 'reported181',
        field: 'text',
        source: 'RULES',
        scores: {},
        topCategory: 'spam',
        severity: 'LOW',
        excerpt: 'words',
      },
    });

    const chat = await prisma.conversation.create({ data: { type: 'DM' } });
    await prisma.message.create({
      data: {
        id: 'share',
        conversationId: chat.id,
        senderId: 'u',
        payload: { inviteData: { post: { id: 'day31', text: 'words' } } },
      },
    });

    await expect(service.sweep(NOW)).resolves.toEqual({ Post: 2 });

    const share = await prisma.message.findUniqueOrThrow({
      where: { id: 'share' },
    });
    expect(JSON.stringify(share.payload)).not.toContain('words');

    await expect(textOf('live')).resolves.toBe('words');
    await expect(textOf('day29')).resolves.toBe('words');
    await expect(textOf('day31')).resolves.toBe('');
    await expect(textOf('reported31')).resolves.toBe('words');
    await expect(textOf('reported181')).resolves.toBe('');
    const flag = await prisma.moderationFlag.findFirstOrThrow({});
    expect(flag.excerpt).toBeNull();
    await expect(service.sweep(NOW)).resolves.toEqual({});
  });

  it('treats every other kind of content the same', async () => {
    const old = daysAgo(31);
    await prisma.comment.create({
      data: {
        id: 'c',
        postId: 'live',
        authorId: 'u',
        text: 'words',
        isDeleted: true,
        deletedAt: old,
      },
    });
    await prisma.confession.create({
      data: {
        id: 'cf',
        collegeId: 'col',
        profileId: 'cp',
        content: 'words',
        contentHash: 'h',
        status: ConfessionStatus.REMOVED,
        deletedByAuthorAt: old,
      },
    });
    await prisma.community.create({
      data: { id: 'com', name: 'Words', slug: 'words', deletedAt: old },
    });
    await prisma.campusEvent.create({
      data: {
        id: 'ev',
        campusId: 'col',
        title: 'Words',
        hostedBy: 'Words',
        eventDate: old,
        startTime: old,
        endTime: old,
        createdBy: 'u',
        deletedAt: old,
      },
    });
    const conversation = await prisma.conversation.create({
      data: { type: 'DM' },
    });
    const media = await prisma.media.create({
      data: {
        objectKey: 'chat/a.jpg',
        ownerId: 'u',
      },
    });
    await prisma.message.create({
      data: {
        id: 'm',
        conversationId: conversation.id,
        senderId: 'u',
        state: 'UNSENT',
        attachmentMediaId: media.id,
        unsent: { create: { payload: { text: 'words' }, unsentAt: old } },
      },
    });

    await expect(service.sweep(NOW)).resolves.toEqual({
      Comment: 1,
      Confession: 1,
      Community: 1,
      CampusEvent: 1,
      UnsentMessage: 1,
    });
    const message = await prisma.message.findUniqueOrThrow({
      where: { id: 'm' },
      include: { unsent: true },
    });
    expect(message.unsent).toBeNull();
    expect(message.attachmentMediaId).toBeNull();
  });

  it('erases what a takedown left live inside, and notifications quoting it', async () => {
    const old = daysAgo(181);
    await prisma.post.create({
      data: { id: 'taken', authorId: 'u', text: 'words', deletedAt: old },
    });
    await prisma.comment.create({
      data: { id: 'inside', postId: 'taken', authorId: 'u', text: 'words' },
    });
    await prisma.notification.create({
      data: {
        recipientId: 'u',
        type: 'SYSTEM',
        entityId: 'taken',
        metadata: { contentPreview: 'words' },
      },
    });

    await expect(service.sweep(NOW)).resolves.toMatchObject({
      Post: 1,
      Comment: 1,
    });
    await expect(
      prisma.comment.findUniqueOrThrow({ where: { id: 'inside' } }),
    ).resolves.toMatchObject({ isDeleted: true, text: '' });
    await expect(
      prisma.notification.count({ where: { entityId: 'taken' } }),
    ).resolves.toBe(0);
  });
});
