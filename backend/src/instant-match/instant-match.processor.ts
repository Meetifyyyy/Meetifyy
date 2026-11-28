import { Processor, OnWorkerEvent } from '@nestjs/bullmq';
import { DrainingWorkerHost } from '../common/queues/draining-worker-host';
import { Logger } from '@nestjs/common';
import { Job } from 'bullmq';
import { InstantMatchService } from './instant-match.service';
import { InstantMatchAlertsService } from './alerts/instant-match-alerts.service';
import {
  INSTANT_MATCH_QUEUE,
  JOB_EXPIRE_REQUEST,
  JOB_EXPIRE_STALE,
  JOB_SEARCH_ALERT,
} from './instant-match.queue';

export {
  INSTANT_MATCH_QUEUE,
  JOB_EXPIRE_REQUEST,
  JOB_EXPIRE_STALE,
  JOB_SEARCH_ALERT,
};

/**
 * Runs the expiry sweep on the shared BullMQ queue rather than on a per-process
 * timer, so a multi-instance deployment reconciles each timed-out match exactly
 * once instead of emitting duplicate notifications from every replica.
 */
@Processor(INSTANT_MATCH_QUEUE)
export class InstantMatchProcessor extends DrainingWorkerHost {
  private readonly logger = new Logger(InstantMatchProcessor.name);

  constructor(
    private readonly instantMatchService: InstantMatchService,
    private readonly alerts: InstantMatchAlertsService,
  ) {
    super();
  }

  async process(job: Job): Promise<void> {
    if (job.name === JOB_EXPIRE_STALE) {
      await this.instantMatchService.expireStale();
    } else if (job.name === JOB_SEARCH_ALERT) {
      const data: unknown = job.data;
      if (
        typeof data === 'object' &&
        data !== null &&
        'searcherId' in data &&
        'searchStartedAt' in data &&
        typeof data.searcherId === 'string' &&
        typeof data.searchStartedAt === 'number'
      ) {
        await this.alerts.fanOut({
          searcherId: data.searcherId,
          searchStartedAt: data.searchStartedAt,
        });
      }
    } else if (job.name === JOB_EXPIRE_REQUEST) {
      const data: unknown = job.data;
      const sessionId =
        typeof data === 'object' && data !== null && 'sessionId' in data
          ? data.sessionId
          : null;
      if (typeof sessionId === 'string') {
        await this.instantMatchService.expireRequest(sessionId);
      }
    }
  }

  @OnWorkerEvent('failed')
  onFailed(job: Job, err: Error) {
    this.logger.error(`Job ${job?.name} failed: ${err?.message}`, err?.stack);
  }
}
