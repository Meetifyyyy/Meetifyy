import { OnWorkerEvent, Processor } from '@nestjs/bullmq';
import { Logger } from '@nestjs/common';
import { ModerationTargetType } from '@prisma/client';
import type { Job } from 'bullmq';
import { DrainingWorkerHost } from '../common/queues/draining-worker-host';
import {
  CONTENT_MODERATION_QUEUE,
  JOB_CHECK_IMAGE,
  JOB_CHECK_TEXT,
  WORKER_CONCURRENCY,
  WORKER_RATE_MAX,
  WORKER_RATE_WINDOW_MS,
} from './content-moderation.constants';
import {
  ContentModerationService,
  type FlagTarget,
  type ImageJobData,
  type TextJobData,
} from './content-moderation.service';

/** Runs queued checks: images, and text whose inline check did not finish. */
@Processor(CONTENT_MODERATION_QUEUE, {
  concurrency: WORKER_CONCURRENCY,
  limiter: { max: WORKER_RATE_MAX, duration: WORKER_RATE_WINDOW_MS },
})
export class ContentModerationProcessor extends DrainingWorkerHost {
  private readonly logger = new Logger(ContentModerationProcessor.name);

  constructor(private readonly moderation: ContentModerationService) {
    super();
  }

  async process(job: Job<unknown>): Promise<void> {
    // attemptsMade counts finished attempts, so this one is attemptsMade + 1.
    const finalAttempt = job.attemptsMade + 1 >= (job.opts.attempts ?? 1);
    if (job.name === JOB_CHECK_TEXT) {
      const data = parseTextJob(job.data);
      if (!data) return this.dropMalformed(job);
      await this.moderation.processTextJob(data, finalAttempt);
    } else if (job.name === JOB_CHECK_IMAGE) {
      const data = parseImageJob(job.data);
      if (!data) return this.dropMalformed(job);
      await this.moderation.processImageJob(data, finalAttempt);
    }
  }

  @OnWorkerEvent('failed')
  onFailed(job: Job | undefined, err: Error): void {
    this.logger.warn(
      `Moderation ${job?.name ?? 'job'} attempt ${job?.attemptsMade ?? '?'} failed: ${err.message}`,
    );
  }

  private dropMalformed(job: Job<unknown>): void {
    this.logger.error(`Dropped a malformed ${job.name} job ${job.id ?? ''}`);
  }
}

const TARGET_TYPES = new Set<string>(Object.values(ModerationTargetType));

/** Job data comes back from Redis: narrowed, never trusted. */
function parseTarget(raw: unknown): FlagTarget | null {
  if (!raw || typeof raw !== 'object') return null;
  const o = raw as Record<string, unknown>;
  if (typeof o.targetType !== 'string' || !TARGET_TYPES.has(o.targetType)) {
    return null;
  }
  if (typeof o.field !== 'string' || !o.field) return null;
  const optionalString = (v: unknown) => (typeof v === 'string' ? v : null);
  return {
    targetType: o.targetType as ModerationTargetType,
    targetId: optionalString(o.targetId),
    field: o.field,
    authorId: optionalString(o.authorId),
    mediaId: optionalString(o.mediaId),
  };
}

export function parseTextJob(raw: unknown): TextJobData | null {
  const target = parseTarget(raw);
  const text = (raw as Record<string, unknown> | null)?.text;
  if (!target || typeof text !== 'string') return null;
  return { ...target, text };
}

export function parseImageJob(raw: unknown): ImageJobData | null {
  const target = parseTarget(raw);
  if (!target) return null;
  const objectKey = (raw as Record<string, unknown>).objectKey;
  const key = typeof objectKey === 'string' && objectKey ? objectKey : null;
  if (!target.mediaId && !key) return null;
  return { ...target, objectKey: key };
}
