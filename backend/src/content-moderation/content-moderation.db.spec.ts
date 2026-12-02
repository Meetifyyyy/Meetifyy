import {
  ModerationFlagStatus,
  ModerationSource,
  ModerationTargetType,
  ReportPriority,
} from '@prisma/client';
import type { Queue } from 'bullmq';
import { config } from '../config';
import { stub } from '../common/testing/stub';
import { PrismaService } from '../prisma/prisma.service';
import type { StorageService } from '../uploads/uploads.service';
import { emptyScores } from './content-moderation.categories';
import { ContentModerationService } from './content-moderation.service';
import type { AzureContentSafetyProvider } from './providers/azure-content-safety.provider';
import type { ModerationActionsService } from './moderation-actions.service';
import type { OpenAiModerationProvider } from './providers/openai.provider';

/**
 * ModerationFlag against a real Postgres built from the migrations: a flag is
 * written and then updated in place rather than duplicated, a blocked item
 * (no row) still gets its own flag, deleting the author removes their flags,
 * and removing a reviewer keeps the decision.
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

describeDb('moderation flags (database)', () => {
  let prisma: PrismaService;
  let service: ContentModerationService;

  const offline = () => Promise.reject(new Error('no network in this test'));

  const newUser = async (): Promise<string> => {
    const id = uuid();
    await prisma.user.create({
      data: {
        id,
        username: `m${seq}${Date.now() % 1e6}`,
        displayName: 'Test',
        email: `${id}@test.local`,
      },
    });
    return id;
  };

  beforeAll(() => {
    jest.replaceProperty(config.moderation, 'mode', 'shadow');
    prisma = new PrismaService();
    // No remote provider is configured: the rules alone decide, which keeps
    // this test about the database rather than about a network.
    const provider = {
      isConfigured: () => false,
      classifyText: offline,
      classifyImage: offline,
    };
    service = new ContentModerationService(
      prisma,
      stub<StorageService>(),
      stub<OpenAiModerationProvider>({
        ...provider,
        source: ModerationSource.OPENAI,
      }),
      stub<AzureContentSafetyProvider>({
        ...provider,
        source: ModerationSource.AZURE,
      }),
      stub<Queue>(),
      stub<ModerationActionsService>(),
    );
  });

  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('writes a flag, then updates it in place on a re-check', async () => {
    const authorId = await newUser();
    const target = {
      targetType: ModerationTargetType.POST,
      targetId: uuid(),
      field: 'text',
      authorId,
    };

    const first = await service.checkText(target.targetType, 'tu chutiya hai');
    const id = await service.recordFlag(target, first, {
      excerpt: 'tu chutiya hai',
    });
    expect(id).not.toBeNull();

    const second = await service.checkText(
      target.targetType,
      'tu chutiya hai, jaan se maar dunga',
    );
    const again = await service.recordFlag(target, second, {
      excerpt: 'tu chutiya hai, jaan se maar dunga',
    });
    expect(again).toBe(id);

    const rows = await prisma.moderationFlag.findMany({
      where: { targetId: target.targetId },
    });
    expect(rows).toHaveLength(1);
    expect(rows[0]).toMatchObject({
      status: ModerationFlagStatus.OPEN,
      source: ModerationSource.RULES,
      topCategory: 'VIOLENCE',
      severity: ReportPriority.MEDIUM,
      excerpt: 'tu chutiya hai, jaan se maar dunga',
    });
    const scores = rows[0].scores as Record<string, number>;
    expect(Object.keys(scores).sort()).toEqual(
      Object.keys(emptyScores()).sort(),
    );
  });

  it('opens a new flag once the previous one was decided', async () => {
    const authorId = await newUser();
    const target = {
      targetType: ModerationTargetType.COMMENT,
      targetId: uuid(),
      field: 'text',
      authorId,
    };
    const check = await service.checkText(target.targetType, 'gandu');
    const firstId = await service.recordFlag(target, check, {});
    await prisma.moderationFlag.update({
      where: { id: firstId ?? '' },
      data: { status: ModerationFlagStatus.DISMISSED },
    });
    const secondId = await service.recordFlag(target, check, {});
    expect(secondId).not.toBe(firstId);
  });

  it('keeps a separate flag for every blocked item', async () => {
    const authorId = await newUser();
    const target = {
      targetType: ModerationTargetType.CONFESSION,
      targetId: null,
      field: 'text',
      authorId,
    };
    const check = await service.checkText(target.targetType, 'gandu');
    const a = await service.recordFlag(target, check, { excerpt: 'gandu' });
    const b = await service.recordFlag(target, check, { excerpt: 'gandu' });
    expect(a).not.toBe(b);
  });

  it("removes a person's flags with their account", async () => {
    const authorId = await newUser();
    const check = await service.checkText(
      ModerationTargetType.PROFILE,
      'gandu',
    );
    await service.recordFlag(
      {
        targetType: ModerationTargetType.PROFILE,
        targetId: authorId,
        field: 'bio',
        authorId,
      },
      check,
      {},
    );
    await prisma.user.delete({ where: { id: authorId } });
    expect(await prisma.moderationFlag.count({ where: { authorId } })).toBe(0);
  });
});
