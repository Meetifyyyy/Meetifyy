import {
  ModerationAutoAction,
  ModerationSource,
  ModerationTargetType,
  ReportPriority,
} from '@prisma/client';
import type { Queue } from 'bullmq';
import { config } from '../config';
import type { ModerationMode } from '../config/moderation.config';
import { stub } from '../common/testing/stub';
import type { PrismaService } from '../prisma/prisma.service';
import type { StorageService } from '../uploads/uploads.service';
import {
  emptyScores,
  type CategoryScores,
} from './content-moderation.categories';
import {
  CHECK_ATTEMPTS,
  JOB_CHECK_IMAGE,
  JOB_CHECK_TEXT,
} from './content-moderation.constants';
import { ContentBlockedException } from './content-blocked.exception';
import {
  ContentModerationService,
  effectiveActionFor,
  isModeratableKey,
  changedFields,
  joinFields,
  videoPosterKey,
} from './content-moderation.service';
import type { AzureContentSafetyProvider } from './providers/azure-content-safety.provider';
import type { ModerationActionsService } from './moderation-actions.service';
import type { OpenAiModerationProvider } from './providers/openai.provider';
import {
  ProviderInputError,
  ProviderUnavailableError,
  type ImageInput,
  type ProviderVerdict,
} from './providers/provider.types';

const { POST, CONFESSION, PROFILE } = ModerationTargetType;

const verdict = (
  source: ModerationSource,
  scores: Partial<CategoryScores> = {},
): ProviderVerdict => ({
  source,
  model: `${source.toLowerCase()}-model`,
  scores: { ...emptyScores(), ...scores },
  evidence: [],
});

type Classify = (
  input: unknown,
  signal: AbortSignal,
) => Promise<ProviderVerdict>;

interface FakeMedia {
  id: string;
  objectKey: string;
  mimeType: string;
  ownerId: string | null;
}

const DEFAULT_MEDIA: FakeMedia = {
  id: 'media-1',
  objectKey: 'posts/abc.jpg',
  mimeType: 'image/jpeg',
  ownerId: 'user-1',
};

/** A provider that never answers, and rejects when its signal aborts. */
const hang: Classify = (_input, signal) =>
  new Promise((_resolve, reject) => {
    signal.addEventListener('abort', () =>
      reject(new ProviderUnavailableError(ModerationSource.OPENAI, 'aborted')),
    );
  });

function setup(options: {
  mode?: ModerationMode;
  openai?: Classify | null;
  azure?: Classify | null;
  existingFlag?: { id: string } | null;
  media?: Partial<FakeMedia> | null;
}) {
  jest.replaceProperty(config.moderation, 'mode', options.mode ?? 'shadow');

  const openaiCall = jest.fn<Promise<ProviderVerdict>, [unknown, AbortSignal]>(
    options.openai ?? (() => Promise.resolve(verdict(ModerationSource.OPENAI))),
  );
  const azureCall = jest.fn<Promise<ProviderVerdict>, [unknown, AbortSignal]>(
    options.azure ?? (() => Promise.resolve(verdict(ModerationSource.AZURE))),
  );

  const openai = stub<OpenAiModerationProvider>({
    source: ModerationSource.OPENAI,
    isConfigured: () => options.openai !== null,
    classifyText: (text: string, signal: AbortSignal) =>
      openaiCall(text, signal),
    classifyImage: (image: ImageInput, signal: AbortSignal) =>
      openaiCall(image, signal),
  });
  const azure = stub<AzureContentSafetyProvider>({
    source: ModerationSource.AZURE,
    isConfigured: () => options.azure !== null,
    classifyText: (text: string, signal: AbortSignal) =>
      azureCall(text, signal),
    classifyImage: (image: ImageInput, signal: AbortSignal) =>
      azureCall(image, signal),
  });

  const flagCreate = jest.fn((_args: unknown) =>
    Promise.resolve({ id: 'flag-new' }),
  );
  const flagUpdate = jest.fn((_args: unknown) =>
    Promise.resolve({ id: 'flag-old' }),
  );
  const flagFindFirst = jest.fn((_args: unknown) =>
    Promise.resolve(options.existingFlag ?? null),
  );
  const flagCount = jest.fn((_args: unknown) => Promise.resolve(0));
  const confessionUpdateMany = jest.fn((_args: unknown) =>
    Promise.resolve({ count: 1 }),
  );
  const mediaFind = jest.fn((_args: unknown) =>
    Promise.resolve(
      options.media === undefined
        ? DEFAULT_MEDIA
        : options.media && { ...DEFAULT_MEDIA, ...options.media },
    ),
  );
  const prisma = stub<PrismaService>({
    moderationFlag: {
      create: flagCreate,
      update: flagUpdate,
      findFirst: flagFindFirst,
      count: flagCount,
    },
    media: { findUnique: mediaFind },
    confession: { updateMany: confessionUpdateMany },
  });

  const getSignedUrls = jest.fn((keys: string[]) =>
    Promise.resolve(
      Object.fromEntries(keys.map((k) => [k, `https://signed/${k}`])),
    ),
  );
  const storageExists = jest.fn((_key: string) => Promise.resolve(true));
  const storage = stub<StorageService>({
    getSignedUrls,
    exists: storageExists,
  });

  const queueAdd = jest.fn((..._args: unknown[]) =>
    Promise.resolve({ id: 'job' }),
  );
  const queue = stub<Queue>({ add: queueAdd });

  const actionsRemove = jest.fn(
    (_target: unknown, _options: unknown): Promise<boolean> =>
      Promise.resolve(true),
  );
  const actions = stub<ModerationActionsService>({ remove: actionsRemove });

  const service = new ContentModerationService(
    prisma,
    storage,
    openai,
    azure,
    queue,
    actions,
  );
  return {
    service,
    openaiCall,
    azureCall,
    flagCreate,
    flagUpdate,
    flagFindFirst,
    mediaFind,
    getSignedUrls,
    storageExists,
    queueAdd,
    actionsRemove,
    confessionUpdateMany,
    flagCount,
  };
}

/** The `data` argument of the first call to a Prisma create/update mock. */
function writtenData(
  mock: jest.Mock<unknown, [unknown]>,
): Record<string, unknown> {
  const args = mock.mock.calls[0][0] as { data: Record<string, unknown> };
  return args.data;
}

afterEach(() => {
  jest.restoreAllMocks();
});

describe('ContentModerationService.checkText', () => {
  it('does nothing at all when off', async () => {
    const t = setup({ mode: 'off' });
    const check = await t.service.checkText(POST, 'tu chutiya hai');
    expect(check.effectiveAction).toBe('ALLOW');
    expect(check.verdicts).toEqual([]);
    expect(t.openaiCall).not.toHaveBeenCalled();
  });

  it('runs the rules and the primary provider', async () => {
    const t = setup({
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HARASSMENT: 0.6 })),
    });
    const check = await t.service.checkText(POST, 'hello there');
    expect(check.verdicts.map((v) => v.source)).toEqual([
      ModerationSource.RULES,
      ModerationSource.OPENAI,
    ]);
    expect(check.complete).toBe(true);
    expect(check.decision.action).toBe('FLAG');
    expect(t.azureCall).not.toHaveBeenCalled();
  });

  it('falls back to Azure when OpenAI fails', async () => {
    const t = setup({
      openai: () =>
        Promise.reject(
          new ProviderUnavailableError(ModerationSource.OPENAI, 'HTTP 503'),
        ),
      azure: () =>
        Promise.resolve(verdict(ModerationSource.AZURE, { HATE: 0.9 })),
    });
    const check = await t.service.checkText(POST, 'text');
    expect(check.verdicts.map((v) => v.source)).toEqual([
      ModerationSource.RULES,
      ModerationSource.AZURE,
    ]);
    expect(check.complete).toBe(true);
    expect(check.failures).toEqual(['OPENAI moderation unavailable: HTTP 503']);
    expect(check.decision.topCategory).toBe('HATE');
  });

  it('leaves the fallback time to answer when the primary hangs', async () => {
    const t = setup({
      openai: hang,
      azure: () => Promise.resolve(verdict(ModerationSource.AZURE)),
    });
    const started = Date.now();
    const check = await t.service.checkText(POST, 'text', 300);
    expect(Date.now() - started).toBeLessThan(1000);
    expect(check.complete).toBe(true);
    expect(check.verdicts.at(-1)?.source).toBe(ModerationSource.AZURE);
  });

  it('lets the rules decide, and reports incomplete, when no provider answers', async () => {
    const t = setup({ openai: hang, azure: hang });
    const check = await t.service.checkText(POST, 'tu chutiya hai', 200);
    expect(check.complete).toBe(false);
    expect(check.failures).toHaveLength(2);
    expect(check.decision.action).toBe('FLAG');
    expect(check.decision.topCategory).toBe('HARASSMENT');
  });

  it('is complete on the rules alone when no provider is configured', async () => {
    const t = setup({ openai: null, azure: null });
    const check = await t.service.checkText(POST, 'text');
    expect(check.complete).toBe(true);
    expect(check.failures).toEqual([]);
  });

  it('caps the action at FLAG in shadow mode', async () => {
    const t = setup({
      mode: 'shadow',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HARASSMENT: 0.95 })),
    });
    const check = await t.service.checkText(CONFESSION, 'text');
    expect(check.decision.action).toBe('HIDE');
    expect(check.effectiveAction).toBe('FLAG');
  });

  it('applies the policy action when enforcing', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HARASSMENT: 0.95 })),
    });
    const check = await t.service.checkText(CONFESSION, 'text');
    expect(check.effectiveAction).toBe('HIDE');
  });
});

describe('effectiveActionFor', () => {
  it.each([
    ['off', 'BLOCK', 'ALLOW'],
    ['shadow', 'BLOCK', 'FLAG'],
    ['shadow', 'ALLOW', 'ALLOW'],
    ['enforce', 'BLOCK', 'BLOCK'],
    ['enforce', 'FLAG', 'FLAG'],
  ] as const)('%s + %s → %s', (mode, action, expected) => {
    expect(effectiveActionFor(mode, action)).toBe(expected);
  });
});

describe('ContentModerationService.recordFlag', () => {
  const target = {
    targetType: POST,
    targetId: 'post-1',
    field: 'text',
    authorId: 'user-1',
  };

  it('writes nothing for clean content', async () => {
    const t = setup({});
    const check = await t.service.checkText(POST, 'hello');
    await expect(t.service.recordFlag(target, check, {})).resolves.toBeNull();
    expect(t.flagCreate).not.toHaveBeenCalled();
  });

  it('creates a flag with the scores, the lead source and an excerpt', async () => {
    const t = setup({
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { VIOLENCE: 0.9 })),
    });
    const check = await t.service.checkText(POST, 'text');
    const id = await t.service.recordFlag(target, check, {
      excerpt: 'x'.repeat(800),
    });
    expect(id).toBe('flag-new');
    const data = writtenData(t.flagCreate);
    expect(data).toMatchObject({
      targetType: POST,
      targetId: 'post-1',
      field: 'text',
      authorId: 'user-1',
      mediaId: null,
      source: ModerationSource.OPENAI,
      model: 'openai-model',
      topCategory: 'VIOLENCE',
      severity: ReportPriority.HIGH,
      autoAction: ModerationAutoAction.NONE,
    });
    expect(Array.from(String(data.excerpt))).toHaveLength(500);
    expect(data.details).toMatchObject({
      policyAction: 'FLAG',
      effectiveAction: 'FLAG',
      mode: 'shadow',
      complete: true,
    });
  });

  it('credits the rules when they found what the provider missed', async () => {
    const t = setup({});
    const check = await t.service.checkText(POST, 'tu chutiya hai');
    await t.service.recordFlag(target, check, {});
    const data = writtenData(t.flagCreate);
    expect(data.source).toBe(ModerationSource.RULES);
    expect(data.details).toMatchObject({ evidence: ['term:chutiya'] });
  });

  it('updates the open flag on the same target instead of adding one', async () => {
    const t = setup({ existingFlag: { id: 'flag-old' } });
    const check = await t.service.checkText(POST, 'tu chutiya hai');
    await expect(t.service.recordFlag(target, check, {})).resolves.toBe(
      'flag-old',
    );
    expect(t.flagCreate).not.toHaveBeenCalled();
    expect(t.flagUpdate).toHaveBeenCalledTimes(1);
  });

  it('always creates a flag for content that was never written', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(
          verdict(ModerationSource.OPENAI, { SEXUAL_MINORS: 0.9 }),
        ),
    });
    const check = await t.service.checkText(POST, 'text');
    await t.service.recordFlag({ ...target, targetId: null }, check, {
      excerpt: 'text',
      autoAction: ModerationAutoAction.BLOCKED,
    });
    expect(t.flagFindFirst).not.toHaveBeenCalled();
    expect(writtenData(t.flagCreate)).toMatchObject({
      targetId: null,
      severity: ReportPriority.CRITICAL,
      autoAction: ModerationAutoAction.BLOCKED,
    });
  });
});

describe('ContentModerationService queued checks', () => {
  const textJob = {
    targetType: POST,
    targetId: 'post-1',
    field: 'text',
    authorId: 'user-1',
    text: 'tu chutiya hai',
  };

  it('retries a text check while the providers are down', async () => {
    const t = setup({
      openai: () =>
        Promise.reject(
          new ProviderUnavailableError(ModerationSource.OPENAI, 'down'),
        ),
      azure: null,
    });
    await expect(t.service.processTextJob(textJob, false)).rejects.toThrow(
      /incomplete/,
    );
    expect(t.flagCreate).not.toHaveBeenCalled();
  });

  it('records what the rules found on the last attempt', async () => {
    const t = setup({
      openai: () =>
        Promise.reject(
          new ProviderUnavailableError(ModerationSource.OPENAI, 'down'),
        ),
      azure: null,
    });
    await t.service.processTextJob(textJob, true);
    expect(writtenData(t.flagCreate)).toMatchObject({
      source: ModerationSource.RULES,
      excerpt: 'tu chutiya hai',
    });
  });

  const imageJob = {
    targetType: PROFILE,
    targetId: 'user-1',
    field: 'avatar',
    authorId: 'user-1',
    mediaId: 'media-1',
  };

  it('checks an image through a short-lived signed URL', async () => {
    const t = setup({
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { SEXUAL: 0.95 })),
    });
    await t.service.processImageJob(imageJob, false);
    expect(t.getSignedUrls).toHaveBeenCalledWith(['posts/abc.jpg'], 300);
    expect(t.openaiCall.mock.calls[0][0]).toEqual({
      url: 'https://signed/posts/abc.jpg',
      mimeType: 'image/jpeg',
    });
    expect(writtenData(t.flagCreate)).toMatchObject({
      mediaId: 'media-1',
      field: 'avatar',
      severity: ReportPriority.CRITICAL,
    });
  });

  it.each([
    'verification/u1/selfie.jpg',
    'chat/c1/photo.jpg',
    'messages/m1/photo.jpg',
    'support/t1/screenshot.png',
  ])('never sends the private object %p to a provider', async (objectKey) => {
    const t = setup({ media: { objectKey, mimeType: 'image/jpeg' } });
    await t.service.processImageJob(imageJob, false);
    expect(t.getSignedUrls).not.toHaveBeenCalled();
    expect(t.openaiCall).not.toHaveBeenCalled();
  });

  it('skips media that is gone or is neither image nor video', async () => {
    const gone = setup({ media: null });
    await gone.service.processImageJob(imageJob, false);
    expect(gone.openaiCall).not.toHaveBeenCalled();

    const audio = setup({
      media: { objectKey: 'voice/v.m4a', mimeType: 'audio/mp4' },
    });
    await audio.service.processImageJob(imageJob, false);
    expect(audio.openaiCall).not.toHaveBeenCalled();
  });

  it('checks a video through the poster frame stored beside it', async () => {
    const t = setup({
      media: { objectKey: 'posts/v.mp4', mimeType: 'video/mp4' },
    });
    await t.service.processImageJob(imageJob, false);
    expect(t.storageExists).toHaveBeenCalledWith('posts/v_thumb.webp');
    expect(t.openaiCall.mock.calls[0][0]).toEqual({
      url: 'https://signed/posts/v_thumb.webp',
      mimeType: 'image/webp',
    });
  });

  it('skips a video that has no poster frame', async () => {
    const t = setup({
      media: { objectKey: 'posts/v.mp4', mimeType: 'video/mp4' },
    });
    t.storageExists.mockResolvedValueOnce(false);
    await t.service.processImageJob(imageJob, false);
    expect(t.openaiCall).not.toHaveBeenCalled();
  });

  it('does not retry an image every provider refused as input', async () => {
    const t = setup({
      openai: () =>
        Promise.reject(
          new ProviderInputError(ModerationSource.OPENAI, 'HTTP 400'),
        ),
      azure: null,
    });
    await expect(
      t.service.processImageJob(imageJob, false),
    ).resolves.toBeUndefined();
    expect(t.flagCreate).not.toHaveBeenCalled();
  });

  it('records the rules at once when the text was refused as input', async () => {
    const t = setup({
      openai: () =>
        Promise.reject(
          new ProviderInputError(ModerationSource.OPENAI, 'HTTP 400'),
        ),
      azure: null,
    });
    await t.service.processTextJob(textJob, false);
    expect(writtenData(t.flagCreate)).toMatchObject({
      source: ModerationSource.RULES,
    });
  });

  it('queues images once each and text with its own snapshot', async () => {
    const t = setup({});
    await t.service.enqueueImage(imageJob);
    await t.service.enqueueText(textJob);
    const [imageName, , imageOpts] = t.queueAdd.mock.calls[0] as [
      string,
      unknown,
      { jobId?: string; attempts: number },
    ];
    expect(imageName).toBe(JOB_CHECK_IMAGE);
    expect(imageOpts.jobId).toBe(`${JOB_CHECK_IMAGE}-media-1`);
    expect(imageOpts.attempts).toBe(CHECK_ATTEMPTS);
    const [textName, textData, textOpts] = t.queueAdd.mock.calls[1] as [
      string,
      unknown,
      { jobId?: string },
    ];
    expect(textName).toBe(JOB_CHECK_TEXT);
    expect(textData).toMatchObject({ text: 'tu chutiya hai' });
    expect(textOpts.jobId).toBeUndefined();
  });

  it('queues nothing when off', async () => {
    const t = setup({ mode: 'off' });
    await t.service.enqueueText(textJob);
    await t.service.enqueueImage(imageJob);
    expect(t.queueAdd).not.toHaveBeenCalled();
  });

  it('does not throw when the queue is unavailable', async () => {
    const t = setup({});
    t.queueAdd.mockRejectedValueOnce(new Error('Queue connection not ready'));
    await expect(t.service.enqueueText(textJob)).resolves.toBeUndefined();
  });
});

describe('isModeratableKey', () => {
  it('allows public content and refuses every private prefix', () => {
    expect(isModeratableKey('posts/a.jpg')).toBe(true);
    expect(isModeratableKey('avatars/a.jpg')).toBe(true);
    expect(isModeratableKey('verification/a.jpg')).toBe(false);
    expect(isModeratableKey('voice/a.webm')).toBe(false);
  });
});

describe('ContentModerationService image lookups', () => {
  const target = {
    targetType: PROFILE,
    targetId: 'user-1',
    field: 'avatar',
    authorId: 'user-1',
  };

  it('finds an image by its storage key', async () => {
    const t = setup({});
    await t.service.processImageJob(
      { ...target, mediaId: null, objectKey: 'posts/abc.jpg' },
      false,
    );
    expect(t.mediaFind.mock.calls[0][0]).toEqual(
      expect.objectContaining({ where: { objectKey: 'posts/abc.jpg' } }),
    );
    expect(t.openaiCall).toHaveBeenCalledTimes(1);
  });

  it('skips platform presets, which belong to no one', async () => {
    const t = setup({ media: { ownerId: null } });
    await t.service.processImageJob({ ...target, mediaId: 'media-1' }, false);
    expect(t.openaiCall).not.toHaveBeenCalled();
  });
});

describe('ContentModerationService.screen and settle', () => {
  const target = { targetType: POST, field: 'text', authorId: 'user-1' };

  it('adds no latency in shadow mode: nothing inline, queued after', async () => {
    const t = setup({ mode: 'shadow' });
    const screening = await t.service.screen(target, 'tu chutiya hai');
    expect(screening.check).toBeNull();
    expect(t.openaiCall).not.toHaveBeenCalled();
    await t.service.settle(screening, 'post-1');
    expect(t.flagCreate).not.toHaveBeenCalled();
    const [name, data] = t.queueAdd.mock.calls[0] as [string, unknown];
    expect(name).toBe(JOB_CHECK_TEXT);
    expect(data).toMatchObject({ targetId: 'post-1', text: 'tu chutiya hai' });
  });

  it('does nothing at all when off', async () => {
    const t = setup({ mode: 'off' });
    const screening = await t.service.screen(target, 'tu chutiya hai');
    await t.service.settle(screening, 'post-1');
    expect(t.queueAdd).not.toHaveBeenCalled();
    expect(t.flagCreate).not.toHaveBeenCalled();
  });

  it('checks inline when enforcing and records the flag after the write', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HARASSMENT: 0.7 })),
    });
    const screening = await t.service.screen(target, 'text');
    expect(screening.check?.effectiveAction).toBe('FLAG');
    await t.service.settle(screening, 'post-1');
    expect(writtenData(t.flagCreate)).toMatchObject({
      targetId: 'post-1',
      autoAction: ModerationAutoAction.NONE,
    });
    expect(t.queueAdd).not.toHaveBeenCalled();
  });

  it('refuses a BLOCK before anything is written, and records it', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(
          verdict(ModerationSource.OPENAI, { SEXUAL_MINORS: 0.9 }),
        ),
    });
    await expect(t.service.screen(target, 'text')).rejects.toThrow(
      ContentBlockedException,
    );
    expect(writtenData(t.flagCreate)).toMatchObject({
      targetId: null,
      autoAction: ModerationAutoAction.BLOCKED,
      excerpt: 'text',
    });
  });

  it('asks for a hidden confession and records the hide', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HATE: 0.95 })),
    });
    const screening = await t.service.screen(
      { ...target, targetType: CONFESSION },
      'text',
    );
    expect(screening.hide).toBe(true);
    await t.service.settle(screening, 'confession-1');
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.HIDDEN,
    });
  });

  it('queues a re-check when the inline check was incomplete', async () => {
    const t = setup({ mode: 'enforce', openai: hang, azure: null });
    jest.replaceProperty(config.moderation, 'inlineTimeoutMs', 50);
    const screening = await t.service.screen(target, 'hello');
    expect(screening.check?.complete).toBe(false);
    await t.service.settle(screening, 'post-1');
    expect(t.queueAdd).toHaveBeenCalledTimes(1);
  });

  it('never lets settle throw', async () => {
    const t = setup({ mode: 'shadow' });
    t.queueAdd.mockRejectedValueOnce(new Error('redis down'));
    const screening = await t.service.screen(target, 'hello');
    await expect(
      t.service.settle(screening, 'post-1'),
    ).resolves.toBeUndefined();
  });

  it.each([
    ['/api/media/avatars/abc.jpg', 'avatars/abc.jpg'],
    ['events/poster.png', 'events/poster.png'],
  ])('queues the stored image %p', async (ref, key) => {
    const t = setup({});
    await t.service.screenImage(
      { ...target, targetType: PROFILE, targetId: 'user-1', field: 'avatar' },
      { objectKey: ref },
    );
    expect(t.queueAdd.mock.calls[0][1]).toMatchObject({ objectKey: key });
  });

  it.each([
    'https://cdn.meetifyy.app/presets/a.jpg',
    'linear-gradient(90deg, #fff, #000)',
    'data:image/png;base64,AAAA',
    '',
  ])('does not queue %p', async (ref) => {
    const t = setup({});
    await t.service.screenImage(
      { ...target, targetType: PROFILE, targetId: 'user-1', field: 'cover' },
      { objectKey: ref },
    );
    expect(t.queueAdd).not.toHaveBeenCalled();
  });
});

describe('automatic actions from queued checks', () => {
  const confessionJob = {
    targetType: CONFESSION,
    targetId: 'confession-1',
    field: 'text',
    authorId: 'user-1',
    text: 'text',
  };

  it('hides a visible confession when enforcing', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HATE: 0.95 })),
    });
    await t.service.processTextJob(confessionJob, false);
    expect(t.confessionUpdateMany.mock.calls[0][0]).toEqual({
      where: { id: 'confession-1', status: 'VISIBLE' },
      data: { status: 'HIDDEN' },
    });
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.HIDDEN,
    });
  });

  it('records no action when the confession was no longer visible', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HATE: 0.95 })),
    });
    t.confessionUpdateMany.mockResolvedValueOnce({ count: 0 });
    await t.service.processTextJob(confessionJob, false);
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.NONE,
    });
  });

  it('never acts again on content a moderator restored or dismissed', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HATE: 0.95 })),
    });
    t.flagCount.mockResolvedValueOnce(1);
    await t.service.processTextJob(confessionJob, false);
    expect(t.confessionUpdateMany).not.toHaveBeenCalled();
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.NONE,
    });
  });

  it('takes no action in shadow mode', async () => {
    const t = setup({
      mode: 'shadow',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { HATE: 0.95 })),
    });
    await t.service.processTextJob(confessionJob, false);
    expect(t.confessionUpdateMany).not.toHaveBeenCalled();
    expect(t.actionsRemove).not.toHaveBeenCalled();
  });

  it('removes an explicit image and keeps the file for review', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { SEXUAL: 0.95 })),
    });
    await t.service.processImageJob(
      {
        targetType: POST,
        targetId: 'post-1',
        field: 'media',
        authorId: 'user-1',
        mediaId: 'media-1',
      },
      false,
    );
    expect(t.actionsRemove).toHaveBeenCalledWith(
      {
        targetType: POST,
        targetId: 'post-1',
        field: 'media',
        authorId: 'user-1',
      },
      { notify: true, purgeMedia: false },
    );
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.BLOCKED,
    });
  });

  it('purges the file when minors are involved', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(
          verdict(ModerationSource.OPENAI, { SEXUAL_MINORS: 0.9 }),
        ),
    });
    await t.service.processImageJob(
      {
        targetType: POST,
        targetId: 'post-1',
        field: 'media',
        authorId: 'user-1',
        mediaId: 'media-1',
      },
      false,
    );
    expect(t.actionsRemove.mock.calls[0][1]).toEqual({
      notify: true,
      purgeMedia: true,
    });
  });

  it('still records the flag when the automatic action fails', async () => {
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { SEXUAL: 0.95 })),
    });
    t.actionsRemove.mockRejectedValueOnce(new Error('post gone'));
    await t.service.processImageJob(
      {
        targetType: POST,
        targetId: 'post-1',
        field: 'media',
        authorId: 'user-1',
        mediaId: 'media-1',
      },
      false,
    );
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.NONE,
    });
  });

  it('records no automatic block when the content was already gone', async () => {
    // BLOCKED is restore()'s proof of a moderation removal: claiming it for
    // an author's own deletion would let a restore bring that back.
    const t = setup({
      mode: 'enforce',
      openai: () =>
        Promise.resolve(verdict(ModerationSource.OPENAI, { SEXUAL: 0.95 })),
    });
    t.actionsRemove.mockResolvedValueOnce(false);
    await t.service.processImageJob(
      {
        targetType: POST,
        targetId: 'post-1',
        field: 'media',
        authorId: 'user-1',
        mediaId: 'media-1',
      },
      false,
    );
    expect(t.actionsRemove).toHaveBeenCalledTimes(1);
    expect(writtenData(t.flagCreate)).toMatchObject({
      autoAction: ModerationAutoAction.NONE,
    });
  });

  it('keeps an earlier automatic action when a re-check updates the flag', async () => {
    const t = setup({ existingFlag: { id: 'flag-old' } });
    const check = await t.service.checkText(POST, 'tu chutiya hai');
    await t.service.recordFlag(
      { targetType: POST, targetId: 'post-1', field: 'text', authorId: null },
      check,
      { autoAction: ModerationAutoAction.NONE },
    );
    expect(writtenData(t.flagUpdate)).not.toHaveProperty('autoAction');
  });
});

describe('joinFields', () => {
  it('joins the non-empty fields and names them', () => {
    expect(
      joinFields({ name: ' Coders ', description: '', bio: undefined }),
    ).toEqual({ field: 'name', text: 'Coders' });
    expect(joinFields({ title: 'A', description: 'B' })).toEqual({
      field: 'title+description',
      text: 'A\nB',
    });
    expect(joinFields({ a: null, b: '  ' })).toBeNull();
  });
});

describe('videoPosterKey', () => {
  it.each([
    ['posts/abc.mp4', 'posts/abc_thumb.webp'],
    ['posts/a.b.MOV', 'posts/a.b_thumb.webp'],
    ['posts/abc.jpg', null],
    ['../etc/x.mp4', null],
    ['abc.mp4', null],
  ])('%p → %p', (key, poster) => {
    expect(videoPosterKey(key)).toBe(poster);
  });
});

describe('changedFields', () => {
  it('keeps only submitted fields whose text changed', () => {
    expect(
      changedFields(
        { name: 'Coders ', description: 'new', bio: undefined },
        { name: 'Coders', description: 'old', bio: 'kept' },
      ),
    ).toEqual({ description: 'new' });
  });

  it('treats clearing a field as a change, and everything as new without a row', () => {
    expect(changedFields({ bio: null }, { bio: 'old' })).toEqual({ bio: null });
    expect(changedFields({ title: 'A' }, null)).toEqual({ title: 'A' });
  });
});
