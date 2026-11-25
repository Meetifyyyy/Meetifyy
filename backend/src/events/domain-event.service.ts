import { Injectable, Logger } from '@nestjs/common';
import { EventEmitter2 } from '@nestjs/event-emitter';
import { RedisService } from '../redis/redis.service';
import { messagingMetrics } from '../realtime/messaging-metrics';
import { isRecord } from '../common/utils/type-guards.util';
import {
  PROCESS_ORIGIN_ID,
  newMessageId,
} from '../common/utils/pubsub-dedupe.util';

/**
 * The local event the realtime gateway delivers this process's domain events
 * from. Local first: the gateway hands an event to its own sockets as it is
 * emitted, and the Redis copy (stamped with this process's origin) only
 * carries it to the other replicas. Waiting for the echo meant a subscriber
 * connection that was silently dead dropped every `message:new` sent over
 * REST for this replica's users while each publish reported success.
 */
export const DOMAIN_EVENT_LOCAL_BROADCAST = 'realtime.domain_broadcast';

export interface DomainEventPayload {
  type: string; // e.g., 'follow.created'
  timestamp: string; // ISO string
  data: unknown; // Arbitrary payload
  targetUserIds?: string[]; // Optional array of user IDs to strictly target (for private events)
}

@Injectable()
export class DomainEventService {
  private readonly logger = new Logger(DomainEventService.name);
  private readonly CHANNEL_NAME = 'meetifyy:domain_events';

  constructor(
    private readonly eventEmitter: EventEmitter2,
    private readonly redisService: RedisService,
  ) {}

  /**
   * Emits an event locally and publishes it to Redis Pub/Sub for horizontal scaling.
   */
  async emit(
    type: string,
    data: unknown,
    targetUserIds?: string[],
  ): Promise<void> {
    let resolvedTargets = targetUserIds;
    if (!resolvedTargets || resolvedTargets.length === 0) {
      if (isRecord(data)) {
        const candidates = [
          data.targetUserId,
          data.followingId,
          data.recipientId,
          data.followerId,
          data.userId,
          ...(Array.isArray(data.targetUserIds)
            ? (data.targetUserIds as unknown[])
            : []),
        ].filter((id): id is string => typeof id === 'string' && id !== '');
        if (candidates.length > 0) {
          resolvedTargets = [...new Set(candidates)];
        }
      }
    }

    const payload: DomainEventPayload = {
      type,
      timestamp: new Date().toISOString(),
      data,
      ...(resolvedTargets &&
        resolvedTargets.length > 0 && { targetUserIds: resolvedTargets }),
    };

    // 1. Emit locally via EventEmitter2 (for internal services like Notifications)
    //
    // Guarded because EventEmitter2 dispatches listeners synchronously and lets
    // a throw propagate back out of `emit`. Every caller of this method treats
    // it as fire-and-forget, so that throw became a rejection nobody was
    // waiting on — and an unhandled rejection ends the process under Node's
    // default. A listener that fails should lose its own notification, not the
    // request that triggered it and not the server.
    try {
      this.eventEmitter.emit(type, payload);
    } catch (err) {
      this.logger.error(`Local listener for domain event ${type} threw`, err);
    }
    try {
      this.eventEmitter.emit(DOMAIN_EVENT_LOCAL_BROADCAST, payload);
    } catch (err) {
      this.logger.error(`Local delivery of domain event ${type} threw`, err);
    }

    // 2. Publish to Redis Pub/Sub for RealtimeGateway to broadcast to clients
    const pubClient = this.redisService.getPubClient();
    if (pubClient) {
      try {
        // `eventId` lets each subscriber drop a publish ioredis re-sends after
        // a reconnect (pubsub-dedupe.util.ts). It rides on the Redis copy
        // only: the gateway strips it, so clients receive the payload exactly
        // as before, and local listeners above never see it.
        await pubClient.publish(
          this.CHANNEL_NAME,
          JSON.stringify({
            ...payload,
            eventId: newMessageId(),
            origin: PROCESS_ORIGIN_ID,
          }),
        );
      } catch (err) {
        messagingMetrics.increment('domain.publish_failed');
        this.logger.error(
          `Failed to publish domain event ${type} to Redis`,
          err,
        );
      }
    }
  }
}
