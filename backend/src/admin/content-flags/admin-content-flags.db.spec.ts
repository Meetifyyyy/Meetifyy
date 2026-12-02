import {
  ConfessionStatus,
  ModerationAutoAction,
  ModerationDecision,
  ModerationFlagStatus,
  ModerationSource,
  ModerationTargetType,
  ReportPriority,
  ReportReason,
  ReportStatus,
  ReportTargetType,
} from '@prisma/client';
import { stub } from '../../common/testing/stub';
import { ModerationActionsService } from '../../content-moderation/moderation-actions.service';
import type { DomainEventService } from '../../events/domain-event.service';
import { NotificationFactory } from '../../notifications/notification.factory';
import type { NotificationsService } from '../../notifications/notifications.service';
import { PrismaService } from '../../prisma/prisma.service';
import type { StorageService } from '../../uploads/uploads.service';
import type { AdminUsersService } from '../users/admin-users.service';
import { AdminContentFlagsService } from './admin-content-flags.service';

/**
 * Flag decisions against a real Postgres built from the migrations: the
 * action, the closing of every open flag and report on the same content, the
 * audit row, and that a confession's author never appears in a response.
 *
 * Needs a disposable database with the migrations applied, named in BOTH
 * `DATABASE_URL` and `CONTENT_MODERATION_TEST_DATABASE_URL`, on localhost.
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
  return `${n}-0000-4000-9000-${seq.toString(16).padStart(12, '0')}`;
};

describeDb('admin content flags (database)', () => {
  let prisma: PrismaService;
  let service: AdminContentFlagsService;
  let adminId: string;
  const suspendUser = jest.fn((_id: string, _reason?: string) =>
    Promise.resolve({}),
  );

  const newUser = async (): Promise<string> => {
    const id = uuid();
    await prisma.user.create({
      data: {
        id,
        username: `f${seq}${Date.now() % 1e6}`,
        displayName: 'Someone',
        email: `${id}@test.local`,
      },
    });
    return id;
  };

  const flag = (
    targetType: ModerationTargetType,
    targetId: string | null,
    authorId: string,
    extra: { autoAction?: ModerationAutoAction } = {},
  ) =>
    prisma.moderationFlag.create({
      data: {
        targetType,
        targetId,
        field: 'text',
        authorId,
        source: ModerationSource.OPENAI,
        scores: { HATE: 0.9 },
        topCategory: 'HATE',
        severity: ReportPriority.HIGH,
        excerpt: 'flagged text',
        autoAction: extra.autoAction ?? ModerationAutoAction.NONE,
      },
    });

  const report = (
    targetType: ReportTargetType,
    targetId: string,
    reporterId: string,
  ) =>
    prisma.report.create({
      data: {
        reporterId,
        targetType,
        targetId,
        reason: ReportReason.HARASSMENT,
      },
    });

  beforeAll(async () => {
    prisma = new PrismaService();
    const actions = new ModerationActionsService(
      prisma,
      stub<NotificationsService>({
        createNotification: jest.fn((_dto: unknown) => Promise.resolve(null)),
      }),
      new NotificationFactory(),
      stub<DomainEventService>({
        emit: jest.fn((..._args: unknown[]) => Promise.resolve()),
      }),
    );
    service = new AdminContentFlagsService(
      prisma,
      actions,
      stub<AdminUsersService>({ suspendUser }),
      stub<StorageService>({
        getReviewerSignedUrl: jest.fn((key: string) =>
          Promise.resolve(`https://signed/${key}`),
        ),
      }),
    );
    adminId = (
      await prisma.superAdmin.create({
        data: {
          email: `${uuid()}@admin.local`,
          passwordHash: 'x',
          name: 'Reviewer',
        },
      })
    ).id;
  });

  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('removes a post and closes every open flag and report on it', async () => {
    const author = await newUser();
    const reporter = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'bad' },
    });
    const first = await flag(ModerationTargetType.POST, post.id, author);
    const second = await flag(ModerationTargetType.POST, post.id, author);
    const userReport = await report(ReportTargetType.POST, post.id, reporter);

    const result = await service.decide(
      first.id,
      { decision: ModerationDecision.REMOVED, note: 'clear hate speech' },
      { adminId },
    );

    expect(result.status).toBe(ModerationFlagStatus.ACTIONED);
    expect(result.target).toMatchObject({ exists: true, removed: true });
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .deletedAt,
    ).not.toBeNull();
    expect(
      await prisma.moderationFlag.findUniqueOrThrow({
        where: { id: second.id },
      }),
    ).toMatchObject({
      status: ModerationFlagStatus.ACTIONED,
      decision: ModerationDecision.REMOVED,
      reviewedById: adminId,
    });
    expect(
      await prisma.report.findUniqueOrThrow({ where: { id: userReport.id } }),
    ).toMatchObject({
      status: ReportStatus.RESOLVED,
      resolvedBy: adminId,
      actionTaken: 'REMOVED',
    });
    const audit = await prisma.auditLog.findFirstOrThrow({
      where: { targetId: post.id, action: 'CONTENT_REMOVED' },
    });
    expect(audit.adminId).toBe(adminId);

    // Decided: only a restore is allowed now, and it brings the post back.
    await expect(
      service.decide(
        first.id,
        { decision: ModerationDecision.DISMISSED },
        { adminId },
      ),
    ).rejects.toThrow(/already decided/);
    await service.decide(
      first.id,
      { decision: ModerationDecision.RESTORED },
      { adminId },
    );
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .deletedAt,
    ).toBeNull();
    // The report stays closed: it was answered by the first decision.
    expect(
      (await prisma.report.findUniqueOrThrow({ where: { id: userReport.id } }))
        .status,
    ).toBe(ReportStatus.RESOLVED);
  });

  it('dismissing undoes an automatic hide and rejects the reports', async () => {
    const author = await newUser();
    const reporter = await newUser();
    const college = await prisma.college.create({ data: { name: uuid() } });
    const profile = await prisma.confessionProfile.create({
      data: {
        userId: author,
        handle: `d${seq}`,
        handleKey: `d${seq}${Date.now() % 1e5}`,
      },
    });
    const confession = await prisma.confession.create({
      data: {
        collegeId: college.id,
        profileId: profile.id,
        content: 'misread as hateful',
        contentHash: uuid(),
        status: ConfessionStatus.HIDDEN,
      },
    });
    const hidden = await flag(
      ModerationTargetType.CONFESSION,
      confession.id,
      author,
      { autoAction: ModerationAutoAction.HIDDEN },
    );
    const userReport = await report(
      ReportTargetType.CONFESSION,
      confession.id,
      reporter,
    );

    const listed = await service.list({ status: 'OPEN' });
    const row = listed.data.find((f) => f.id === hidden.id);
    expect(row).toMatchObject({ author: null, authorHidden: true });
    expect(JSON.stringify(row)).not.toContain(author);

    const result = await service.decide(
      hidden.id,
      { decision: ModerationDecision.DISMISSED },
      { adminId },
    );
    expect(JSON.stringify(result)).not.toContain(author);
    expect(result.authorHistory).toBeNull();
    expect(result.status).toBe(ModerationFlagStatus.DISMISSED);
    expect(
      (
        await prisma.confession.findUniqueOrThrow({
          where: { id: confession.id },
        })
      ).status,
    ).toBe(ConfessionStatus.VISIBLE);
    expect(
      (await prisma.report.findUniqueOrThrow({ where: { id: userReport.id } }))
        .status,
    ).toBe(ReportStatus.REJECTED);
  });

  it('suspends the author of a blocked item, and refuses to remove it', async () => {
    const author = await newUser();
    const blocked = await flag(ModerationTargetType.POST, null, author, {
      autoAction: ModerationAutoAction.BLOCKED,
    });
    await expect(
      service.decide(
        blocked.id,
        { decision: ModerationDecision.REMOVED },
        { adminId },
      ),
    ).rejects.toThrow(/blocked before it was posted/);

    await service.decide(
      blocked.id,
      { decision: ModerationDecision.SUSPENDED, note: 'repeat offender' },
      { adminId },
    );
    expect(suspendUser).toHaveBeenCalledWith(author, 'repeat offender');
    expect(
      (
        await prisma.moderationFlag.findUniqueOrThrow({
          where: { id: blocked.id },
        })
      ).status,
    ).toBe(ModerationFlagStatus.ACTIONED);
  });

  it('acts on a reported comment and closes its flags', async () => {
    const author = await newUser();
    const reporter = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'x', commentCount: 1 },
    });
    const comment = await prisma.comment.create({
      data: { postId: post.id, authorId: author, text: 'abuse' },
    });
    const open = await flag(ModerationTargetType.COMMENT, comment.id, author);
    const userReport = await report(
      ReportTargetType.COMMENT,
      comment.id,
      reporter,
    );

    await service.actOnReport(
      userReport.id,
      'REMOVE',
      { noteToAuthor: 'Abusive.' },
      { adminId },
    );
    expect(
      (await prisma.comment.findUniqueOrThrow({ where: { id: comment.id } }))
        .isDeleted,
    ).toBe(true);
    expect(
      (await prisma.report.findUniqueOrThrow({ where: { id: userReport.id } }))
        .status,
    ).toBe(ReportStatus.RESOLVED);
    expect(
      (
        await prisma.moderationFlag.findUniqueOrThrow({
          where: { id: open.id },
        })
      ).decision,
    ).toBe(ModerationDecision.REMOVED);
  });

  it('saves the resolution and internal notes typed with a content action', async () => {
    const author = await newUser();
    const reporter = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'reported' },
    });
    const userReport = await report(ReportTargetType.POST, post.id, reporter);
    await service.actOnReport(
      userReport.id,
      'WARN',
      {
        note: 'internal',
        resolution: 'Author warned for harassment',
        internalNotes: 'Second report this week',
      },
      { adminId },
    );
    const saved = await prisma.report.findUniqueOrThrow({
      where: { id: userReport.id },
    });
    expect(saved.status).toBe(ReportStatus.RESOLVED);
    expect(saved.resolution).toBe('Author warned for harassment');
    expect(saved.internalNotes).toBe('Second report this week');
  });

  it('refuses to remove a reported account', async () => {
    const user = await newUser();
    const reporter = await newUser();
    const userReport = await report(ReportTargetType.USER, user, reporter);
    await expect(
      service.actOnReport(userReport.id, 'REMOVE', {}, { adminId }),
    ).rejects.toThrow(/warned or suspended/);
  });

  it('counts open flags by severity and surface', async () => {
    const stats = await service.stats();
    expect(stats.open).toBeGreaterThanOrEqual(0);
    expect(typeof stats.byStatus).toBe('object');
  });

  it('a removal of something already deleted by its author records nothing to restore', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'mine', deletedAt: new Date() },
    });
    const f = await flag(ModerationTargetType.POST, post.id, author);
    await service.decide(
      f.id,
      { decision: ModerationDecision.REMOVED },
      { adminId },
    );
    await expect(
      service.decide(
        f.id,
        { decision: ModerationDecision.RESTORED },
        { adminId },
      ),
    ).rejects.toThrow(/deleted by its author/);
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .deletedAt,
    ).not.toBeNull();
  });

  it('removes a confession through a decision and restores it', async () => {
    const author = await newUser();
    const college = await prisma.college.create({ data: { name: uuid() } });
    const profile = await prisma.confessionProfile.create({
      data: {
        userId: author,
        handle: `r${seq}`,
        handleKey: `r${seq}${Date.now() % 1e5}`,
      },
    });
    const confession = await prisma.confession.create({
      data: {
        collegeId: college.id,
        profileId: profile.id,
        content: 'flagged',
        contentHash: uuid(),
      },
    });
    const f = await flag(
      ModerationTargetType.CONFESSION,
      confession.id,
      author,
    );
    await service.decide(
      f.id,
      { decision: ModerationDecision.REMOVED },
      { adminId },
    );
    const status = async () =>
      (
        await prisma.confession.findUniqueOrThrow({
          where: { id: confession.id },
        })
      ).status;
    expect(await status()).toBe(ConfessionStatus.REMOVED);
    await service.decide(
      f.id,
      { decision: ModerationDecision.RESTORED },
      { adminId },
    );
    expect(await status()).toBe(ConfessionStatus.VISIBLE);
  });

  it('suspends before removing, so a refused suspension removes nothing', async () => {
    const author = await newUser();
    const post = await prisma.post.create({
      data: { authorId: author, text: 'x' },
    });
    const f = await flag(ModerationTargetType.POST, post.id, author);
    suspendUser.mockRejectedValueOnce(
      new Error('Cannot suspend a BANNED account'),
    );
    await expect(
      service.decide(
        f.id,
        { decision: ModerationDecision.SUSPENDED, alsoRemove: true },
        { adminId },
      ),
    ).rejects.toThrow(/BANNED/);
    expect(
      (await prisma.post.findUniqueOrThrow({ where: { id: post.id } }))
        .deletedAt,
    ).toBeNull();
    expect(
      (await prisma.moderationFlag.findUniqueOrThrow({ where: { id: f.id } }))
        .status,
    ).toBe(ModerationFlagStatus.OPEN);
  });
});
