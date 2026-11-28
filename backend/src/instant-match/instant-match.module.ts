import { Module, OnModuleInit, OnModuleDestroy, Logger } from '@nestjs/common';
import { InjectQueue } from '@nestjs/bullmq';
import {
  registerInBackground,
  type BackgroundRegistration,
} from '../common/queues/background-registration';
import { registerProducerQueue } from '../common/queues/producer-queue';
import { Queue } from 'bullmq';
import {
  InstantMatchService,
  setRequestExpiryScheduler,
} from './instant-match.service';
import { MatchHistoryRetentionService } from './match-history-retention.service';
import { InstantMatchController } from './instant-match.controller';
import { InstantMatchRateLimiter } from './instant-match.rate-limiter';
import {
  InstantMatchProcessor,
  INSTANT_MATCH_QUEUE,
  JOB_EXPIRE_STALE,
  JOB_EXPIRE_REQUEST,
} from './instant-match.processor';
import { EXPIRY_SWEEP_MS } from './instant-match.constants';
import { traceBackground } from '../observability/background-trace';
import { SWEEP_TRACE_RATE } from '../observability/trace-sampler';
import { PrismaModule } from '../prisma/prisma.module';
import { MessagesModule } from '../messages/messages.module';
import { RedisModule } from '../redis/redis.module';
import { BlocksService } from '../users/blocks.service';
import { PushModule } from '../push/push.module';
import { InstantMatchAlertsService } from './alerts/instant-match-alerts.service';

@Module({
  imports: [
    PrismaModule,
    MessagesModule,
    RedisModule,
    PushModule,
    registerProducerQueue({ name: INSTANT_MATCH_QUEUE }),
  ],
  // BlocksService is provided here rather than by importing UsersModule (which
  // would drag in notifications, presence and a queue registration this module
  // has no use for). Its cache is deliberately static, so this copy shares one
  // map — and one Redis invalidation channel — with every other copy.
  controllers: [InstantMatchController],
  providers: [
    InstantMatchService,
    InstantMatchProcessor,
    InstantMatchRateLimiter,
    MatchHistoryRetentionService,
    BlocksService,
    InstantMatchAlertsService,
  ],
  exports: [InstantMatchService, InstantMatchRateLimiter],
})
export class InstantMatchModule implements OnModuleInit, OnModuleDestroy {
  private readonly logger = new Logger(InstantMatchModule.name);

  /** In-process fallback sweep, armed only if BullMQ scheduling failed. */
  private fallbackTimer: NodeJS.Timeout | null = null;
  private registration: BackgroundRegistration | null = null;

  constructor(
    @InjectQueue(INSTANT_MATCH_QUEUE) private readonly queue: Queue,
    private readonly instantMatchService: InstantMatchService,
  ) {}

  onModuleInit(): void {
    // A request is withdrawn at its own deadline by a delayed job; the sweep
    // below is the backstop if that job never runs.
    setRequestExpiryScheduler((sessionId, delayMs) => {
      this.queue
        .add(
          JOB_EXPIRE_REQUEST,
          { sessionId },
          {
            delay: delayMs,
            jobId: `${JOB_EXPIRE_REQUEST}-${sessionId}`,
            removeOnComplete: true,
            removeOnFail: 50,
          },
        )
        .catch((err: unknown) => {
          this.logger.warn(
            `Could not schedule the request expiry for ${sessionId}; the sweep will withdraw it`,
            err,
          );
        });
    });

    // Behind boot, retried until Redis accepts it (see registerInBackground).
    this.registration = registerInBackground({
      description: 'the Instant Match expiry sweep',
      logger: this.logger,
      attempt: async () => {
        // Repeatable jobs are keyed by name + pattern, so re-registering on
        // every boot is a no-op rather than a duplicate schedule.
        await this.queue.add(
          JOB_EXPIRE_STALE,
          {},
          {
            repeat: { every: EXPIRY_SWEEP_MS },
            jobId: JOB_EXPIRE_STALE,
            removeOnComplete: true,
            removeOnFail: 50,
          },
        );
        this.logger.log(
          `Instant Match expiry sweep scheduled every ${EXPIRY_SWEEP_MS}ms`,
        );
      },
      firstFailureNote: 'falling back to an in-process timer meanwhile',
      // Without a sweep, an unanswered match never expires: both users stay
      // locked out of re-queueing and neither is put back in the queue. A
      // single-process timer is a worse sweep than the queue (it can double
      // up across replicas) but every transition it drives is claimed by a
      // conditional update, so duplicates are dropped rather than
      // double-notifying. Far better than no expiry at all.
      onFirstFailure: () => this.armFallbackTimer(),
    });
  }

  private armFallbackTimer(): void {
    if (this.fallbackTimer) return;
    this.fallbackTimer = setInterval(() => {
      // Every 10 s, like the queued sweep, so traced at the same 1%.
      void traceBackground(
        {
          name: 'task instant-match.expiry-sweep',
          op: 'task',
          traceRate: SWEEP_TRACE_RATE,
        },
        () => this.instantMatchService.expireStale(),
      ).catch((sweepErr) => {
        this.logger.error('Fallback expiry sweep failed', sweepErr);
      });
    }, EXPIRY_SWEEP_MS);
    this.fallbackTimer.unref?.();
  }

  onModuleDestroy() {
    this.registration?.stop();
    setRequestExpiryScheduler(null);
    if (this.fallbackTimer) clearInterval(this.fallbackTimer);
  }
}
