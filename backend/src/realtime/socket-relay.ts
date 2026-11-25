import type { Logger } from '@nestjs/common';
import type Redis from 'ioredis';
import { isRecord } from '../common/utils/type-guards.util';
import {
  SeenMessageIds,
  newMessageId,
} from '../common/utils/pubsub-dedupe.util';
import { messagingMetrics } from './messaging-metrics';

/**
 * Cluster-wide socket delivery for emits that do not come from a domain event.
 *
 * Domain events already reach every replica: DomainEventService publishes them
 * on Redis and each replica's gateway delivers them to the sockets it holds.
 * That is why this app does not use the Socket.IO Redis adapter — with it,
 * every replica handling the same event would broadcast it to the whole
 * cluster, and each user would receive it once per replica.
 *
 * Some emits do not go through that bus. A socket handler (`message:send`,
 * typing, receipts), the instant-match service and a presence change all run
 * on ONE replica, and a plain `server.to(room).emit()` there only reaches the
 * sockets that replica happens to hold. With more than one replica, everyone
 * connected elsewhere misses them.
 *
 * The relay closes that gap the same way the domain-event bus works: publish
 * the operation once, and let every replica — this one included — apply it to
 * its own sockets. Each socket lives on exactly one replica, so it receives the
 * operation exactly once.
 *
 * Local first: the publishing replica applies an operation to its own sockets
 * at once, and Redis only carries it to the OTHER replicas, which skip nothing
 * but their own echoes (`origin`). It used to wait for its own echo, so a
 * subscriber connection that was dead without knowing it (an idle-cut TCP
 * connection still reporting `ready`) dropped every relayed event for this
 * replica's users while every publish reported success; with one replica that
 * was every user. Each socket still lives on exactly one replica, so each
 * still receives an operation exactly once.
 *
 * Without Redis (local dev, Redis down) the local delivery is all there is,
 * which is the single-replica behaviour. The relay never drops an operation
 * because Redis is unavailable.
 */

export const SOCKET_RELAY_CHANNEL = 'meetifyy:socket_relay';

/** Emit `event` to the sockets in `rooms` (all sockets when `rooms` is empty),
 *  minus any in `except` (room names; a socket id is also a room). */
export interface RelayEmit {
  kind: 'emit';
  rooms: string[];
  except?: string[];
  event: string;
  payload: unknown;
}

/** Add every socket in `room` (typically a user's personal room) to `join`. */
export interface RelayJoin {
  kind: 'join';
  room: string;
  join: string[];
}

export type RelayOp = RelayEmit | RelayJoin;

function isStringArray(v: unknown): v is string[] {
  return Array.isArray(v) && v.every((s) => typeof s === 'string');
}

function readOp(v: unknown): RelayOp | null {
  if (!isRecord(v)) return null;
  if (v.kind === 'emit') {
    if (!isStringArray(v.rooms) || typeof v.event !== 'string') return null;
    if (v.except !== undefined && !isStringArray(v.except)) return null;
    return {
      kind: 'emit',
      rooms: v.rooms,
      ...(v.except ? { except: v.except } : {}),
      event: v.event,
      payload: v.payload,
    };
  }
  if (v.kind === 'join') {
    if (typeof v.room !== 'string' || !isStringArray(v.join)) return null;
    return { kind: 'join', room: v.room, join: v.join };
  }
  return null;
}

export interface RelayMessage {
  /** Set by every current publisher; absent only from an older build. */
  id: string | null;
  /** The publishing process; absent from an older build. */
  origin: string | null;
  ops: RelayOp[];
}

/** Parses a relay message. Anything malformed yields no operations. */
export function parseRelayMessage(raw: string): RelayMessage {
  let data: unknown;
  try {
    data = JSON.parse(raw);
  } catch {
    return { id: null, origin: null, ops: [] };
  }
  if (!isRecord(data) || !Array.isArray(data.ops))
    return { id: null, origin: null, ops: [] };
  const ops: RelayOp[] = [];
  for (const candidate of data.ops) {
    const op = readOp(candidate);
    if (op) ops.push(op);
  }
  const id = typeof data.id === 'string' && data.id ? data.id : null;
  const origin =
    typeof data.origin === 'string' && data.origin ? data.origin : null;
  return { id, origin, ops };
}

export interface SocketRelayDeps {
  /** Applies operations to the sockets held by THIS replica. */
  deliverLocally: (ops: RelayOp[]) => void;
  getPubClient: () => Redis | null;
  getSubClient: () => Redis | null;
  logger: Pick<Logger, 'error'>;
  /** This relay's id on the channel; a fresh random one by default. */
  origin?: string;
}

export class SocketRelay {
  private sub: Redis | null = null;
  private readonly seen = new SeenMessageIds();

  private readonly onMessage = (channel: string, message: string): void => {
    if (channel !== SOCKET_RELAY_CHANNEL) return;
    const { id, origin, ops } = parseRelayMessage(message);
    // Our own publish: already delivered locally when it was sent.
    if (origin && origin === this.origin) return;
    // A repeat is a publish ioredis re-sent after a reconnect; see
    // pubsub-dedupe.util.ts. Messages without an id (an older build mid-deploy)
    // are delivered as before.
    if (id && !this.seen.firstSighting(id)) return;
    if (ops.length > 0) this.deliver(ops);
  };

  private readonly onReady = (): void => {
    this.confirmSubscription();
  };

  private readonly origin: string;

  constructor(private readonly deps: SocketRelayDeps) {
    this.origin = deps.origin ?? newMessageId();
  }

  /**
   * Subscribes to the relay channel, to receive the other replicas'
   * operations. This replica's own are delivered without it.
   */
  start(): void {
    if (this.sub) return;
    const sub = this.deps.getSubClient();
    if (!sub) return;
    this.sub = sub;
    sub.on('message', this.onMessage);
    sub.on('ready', this.onReady);
    this.confirmSubscription();
  }

  /** Detaches from the shared subscriber connection (module shutdown). */
  stop(): void {
    const sub = this.sub;
    if (!sub) return;
    sub.off('message', this.onMessage);
    sub.off('ready', this.onReady);
    this.sub = null;
  }

  private confirmSubscription(): void {
    const sub = this.sub;
    if (!sub) return;
    // Re-subscribing to a channel this connection already has is a no-op on
    // the server, so this is safe on every `ready`.
    Promise.resolve(sub.subscribe(SOCKET_RELAY_CHANNEL)).then(
      () => undefined,
      (err: unknown) => {
        this.deps.logger.error(
          'Could not subscribe to the socket relay; other replicas cannot reach this one',
          err,
        );
      },
    );
  }

  /** True when a publish will reach the other replicas. */
  private canPublish(pub: Redis | null): pub is Redis {
    return pub !== null && pub.status === 'ready';
  }

  /**
   * Delivers `ops`, in order, to every replica: this one directly, the others
   * through Redis. Operations sent in one call stay together and in order (a
   * join before the emit that depends on it). Exactly once per socket: this
   * replica skips its own echo, and a publish ioredis re-sends after a
   * reconnect is dropped by id.
   */
  send(ops: RelayOp[]): void {
    if (ops.length === 0) return;
    this.deliver(ops);
    const pub = this.deps.getPubClient();
    if (!this.canPublish(pub)) return;
    let message: string;
    try {
      message = JSON.stringify({
        id: newMessageId(),
        origin: this.origin,
        ops,
      });
    } catch (err) {
      // Not serialisable (a cycle, a BigInt). Already delivered here; the
      // other replicas cannot be reached with it.
      this.deps.logger.error('Socket relay payload is not serialisable', err);
      return;
    }
    pub.publish(SOCKET_RELAY_CHANNEL, message).catch((err: unknown) => {
      // Delivered here already; only the other replicas miss it, and their
      // clients' catch-up recovers persisted messages.
      messagingMetrics.increment('relay.publish_failed');
      this.deps.logger.error(
        `Socket relay publish failed; ${ops.length} op(s) reached this replica only`,
        err,
      );
    });
  }

  private deliver(ops: RelayOp[]): void {
    try {
      this.deps.deliverLocally(ops);
    } catch (err) {
      this.deps.logger.error('Socket relay delivery failed', err);
    }
  }
}
