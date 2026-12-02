import { ModerationTargetType } from '@prisma/client';
import type { Job } from 'bullmq';
import { stub } from '../common/testing/stub';
import {
  JOB_CHECK_IMAGE,
  JOB_CHECK_TEXT,
} from './content-moderation.constants';
import {
  ContentModerationProcessor,
  parseImageJob,
  parseTextJob,
} from './content-moderation.processor';
import type { ContentModerationService } from './content-moderation.service';

const text = {
  targetType: ModerationTargetType.COMMENT,
  targetId: 'c-1',
  field: 'text',
  authorId: 'u-1',
  text: 'hello',
};

describe('job parsing', () => {
  it('accepts a well-formed text job', () => {
    expect(parseTextJob(text)).toEqual({ ...text, mediaId: null });
  });

  it.each([
    null,
    'text',
    { ...text, targetType: 'MESSAGE' },
    { ...text, field: '' },
    { ...text, text: 42 },
  ])('rejects %p', (raw) => {
    expect(parseTextJob(raw)).toBeNull();
  });

  it('needs a media id for an image job', () => {
    expect(parseImageJob({ ...text, mediaId: 'm-1' })).toMatchObject({
      mediaId: 'm-1',
    });
    expect(parseImageJob(text)).toBeNull();
  });
});

describe('ContentModerationProcessor', () => {
  const setup = () => {
    const processTextJob = jest.fn(
      (_data: unknown, _final: boolean): Promise<void> => Promise.resolve(),
    );
    const processImageJob = jest.fn(
      (_data: unknown, _final: boolean): Promise<void> => Promise.resolve(),
    );
    const processor = new ContentModerationProcessor(
      stub<ContentModerationService>({ processTextJob, processImageJob }),
    );
    return { processor, processTextJob, processImageJob };
  };

  const job = (name: string, data: unknown, attemptsMade: number) =>
    stub<Job<unknown>>({ name, data, attemptsMade, opts: { attempts: 5 } });

  it('marks only the fifth attempt as final', async () => {
    const t = setup();
    await t.processor.process(job(JOB_CHECK_TEXT, text, 3));
    await t.processor.process(job(JOB_CHECK_TEXT, text, 4));
    expect(t.processTextJob.mock.calls.map((c) => c[1])).toEqual([false, true]);
  });

  it('routes image jobs and drops malformed ones', async () => {
    const t = setup();
    await t.processor.process(
      job(JOB_CHECK_IMAGE, { ...text, mediaId: 'm-1' }, 0),
    );
    await t.processor.process(job(JOB_CHECK_IMAGE, text, 0));
    expect(t.processImageJob).toHaveBeenCalledTimes(1);
  });
});
