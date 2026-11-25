import type Redis from 'ioredis';
import { stub } from '../../common/testing/stub';

type Listener = (channel: string, message: string) => void;
type Handler = (...args: string[]) => void;

/**
 * An in-memory stand-in for one Redis server: every connection subscribed to
 * a channel hears every publish on it, the publisher's own included, and
 * delivery is asynchronous — as with real pub/sub. A connection can drop and
 * come back (`close`/`ready`), and its SUBSCRIBE acknowledgements can be held
 * back to reproduce the reconnect race.
 */
export class FakeRedisServer {
  private readonly subscribers = new Map<string, Set<Listener>>();
  published = 0;

  connection(status: Redis['status'] = 'ready') {
    const handlers = new Map<string, Set<Handler>>();
    let current = status;
    let holdAcks = false;
    const heldAcks: Array<() => void> = [];
    const fire = (event: string, ...args: string[]) =>
      handlers.get(event)?.forEach((h) => h(...args));
    const dispatch: Listener = (ch, msg) => fire('message', ch, msg);
    const redis: Redis = stub<Redis>({
      get status() {
        return current;
      },
      on: jest.fn((event: string, handler: Handler): Redis => {
        const set = handlers.get(event) ?? new Set<Handler>();
        set.add(handler);
        handlers.set(event, set);
        return redis;
      }),
      off: jest.fn((event: string, handler: Handler): Redis => {
        handlers.get(event)?.delete(handler);
        return redis;
      }),
      subscribe: jest.fn((channel: string) => {
        const ack = () => {
          const set = this.subscribers.get(channel) ?? new Set<Listener>();
          set.add(dispatch);
          this.subscribers.set(channel, set);
        };
        if (!holdAcks) {
          ack();
          return Promise.resolve(1);
        }
        return new Promise<number>((resolve) =>
          heldAcks.push(() => {
            ack();
            resolve(1);
          }),
        );
      }),
      publish: jest.fn((channel: string, message: string) => {
        this.published += 1;
        const set = this.subscribers.get(channel) ?? new Set<Listener>();
        setTimeout(() => set.forEach((l) => l(channel, message)), 0);
        return Promise.resolve(set.size);
      }),
    });
    return {
      redis,
      setStatus: (s: Redis['status']) => (current = s),
      /** The connection drops: the server forgets its subscriptions. */
      drop: () => {
        current = 'reconnecting';
        this.subscribers.forEach((set) => set.delete(dispatch));
        fire('close');
      },
      /**
       * The server has forgotten this connection's subscriptions, but the
       * client has not noticed: no event, status still `ready`. An idle TCP
       * connection cut by a middlebox looks like this until the next PING.
       */
      silentDrop: () => {
        this.subscribers.forEach((set) => set.delete(dispatch));
      },
      /** Reconnected; SUBSCRIBE acks are held until `releaseAcks`. */
      reconnect: () => {
        holdAcks = true;
        current = 'ready';
        fire('ready');
      },
      releaseAcks: () => {
        holdAcks = false;
        heldAcks.splice(0).forEach((ack) => ack());
      },
      listenerCount: (event: string) => handlers.get(event)?.size ?? 0,
    };
  }
}
