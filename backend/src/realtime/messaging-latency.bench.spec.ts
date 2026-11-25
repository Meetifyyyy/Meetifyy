import { FakeRedisServer } from './testing/fake-redis';
import {
  Device,
  MessageStore,
  startReplica,
  waitFor,
  type Replica,
} from './testing/messaging-harness';

/**
 * Messaging latency over real sockets on loopback. Opt-in: set
 * MESSAGING_BENCH=1. Prints p50/p95/max; asserts nothing about speed, since
 * loopback numbers measure this code's own overhead, not a network.
 */
const bench = process.env.MESSAGING_BENCH === '1' ? describe : describe.skip;

jest.setTimeout(120_000);

function summary(samples: number[]) {
  const s = [...samples].sort((a, b) => a - b);
  const at = (p: number) =>
    s[Math.min(s.length - 1, Math.ceil(p * s.length) - 1)];
  return {
    n: s.length,
    p50: Math.round(at(0.5) * 10) / 10,
    p95: Math.round(at(0.95) * 10) / 10,
    max: Math.round(s[s.length - 1] * 10) / 10,
  };
}

bench('messaging latency (loopback)', () => {
  let store: MessageStore;
  const replicas: Replica[] = [];
  const devices: Device[] = [];
  const results: Record<string, unknown> = {};

  beforeEach(() => {
    store = new MessageStore();
    store.addConversation('int-dm', 'pub-dm', ['alice', 'bob']);
  });
  afterEach(async () => {
    devices.splice(0).forEach((d) => d.close());
    await Promise.all(replicas.splice(0).map((r) => r.close()));
  });
  afterAll(() => {
    console.log(`MESSAGING_BENCH ${JSON.stringify(results, null, 2)}`);
  });

  async function sendLoop(rA: Replica, rB: Replica, label: string) {
    const alice = new Device(rA.url, 'alice', store);
    const bob = new Device(rB.url, 'bob', store);
    devices.push(alice, bob);
    await Promise.all([alice.connected(), bob.connected()]);
    const ack: number[] = [];
    const deliver: number[] = [];
    for (let i = 0; i < 200; i += 1) {
      const t0 = performance.now();
      const pending = new Promise<number>((resolve) => {
        const onNew = () => {
          bob.socket.off('message:new', onNew);
          resolve(performance.now());
        };
        bob.socket.on('message:new', onNew);
      });
      const res = await alice.send('pub-dm', `m${i}`, `${label}-${i}`);
      ack.push(performance.now() - t0);
      if (res.status !== 'ok') throw new Error('send failed');
      deliver.push((await pending) - t0);
    }
    results[label] = { ack: summary(ack), delivered: summary(deliver) };
  }

  it('one replica: send → ack, send → receiver', async () => {
    const r = await startReplica({ store });
    replicas.push(r);
    await sendLoop(r, r, 'single_replica');
  });

  it('two replicas over pub/sub: send → ack, send → receiver', async () => {
    const redis = new FakeRedisServer();
    const r1 = await startReplica({ store, redis });
    const r2 = await startReplica({ store, redis });
    replicas.push(r1, r2);
    await sendLoop(r1, r2, 'cross_replica');
  });

  async function reconnectToCaughtUp(ungated: boolean) {
    // 40 ms of handshake lookups (session, profile, consent), and the app's
    // real 5 s retry backoff for a refused catch-up.
    const r = await startReplica({ store, authDelayMs: 40, ungated });
    replicas.push(r);
    const bob = new Device(r.url, 'bob', store);
    devices.push(bob);
    await bob.connected();
    const samples: number[] = [];
    for (let i = 0; i < 3; i += 1) {
      bob.socket.disconnect();
      store.insertDirect('int-dm', 'alice', 20);
      bob.caughtUpAt = 0;
      const t0 = Date.now();
      bob.socket.connect();
      await waitFor(() => bob.caughtUpAt > 0, 20_000);
      samples.push(bob.caughtUpAt - t0);
    }
    return summary(samples);
  }

  it('reconnect → every missed message on screen (gated, current)', async () => {
    results.reconnect_caught_up_ms_after = await reconnectToCaughtUp(false);
  });

  it('reconnect → every missed message on screen (ungated, previous server)', async () => {
    results.reconnect_caught_up_ms_before = await reconnectToCaughtUp(true);
  });
});
