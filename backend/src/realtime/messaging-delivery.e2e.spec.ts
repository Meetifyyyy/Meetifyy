import { FakeRedisServer } from './testing/fake-redis';
import {
  Device,
  MessageStore,
  startReplica,
  sleep,
  waitFor,
  type Replica,
  type WireMessage,
} from './testing/messaging-harness';

/**
 * Messaging delivery end to end, over real Socket.IO connections.
 *
 * Simulated users run the app's sync rules against the real gateway handlers
 * and relay (see testing/messaging-harness.ts). The invariant every scenario
 * checks at the end: each device holds exactly the persisted messages of its
 * chats, once each, in server order, and its list preview is the chat's last
 * message.
 */

jest.setTimeout(30_000);

const DM = { id: 'int-dm', publicId: 'pub-dm' };
const GROUP = { id: 'int-g', publicId: 'pub-g' };

let store: MessageStore;
let replicas: Replica[];
let devices: Device[];
let seq = 0;
const cid = () => `c-${++seq}`;

beforeEach(() => {
  store = new MessageStore();
  store.addConversation(DM.id, DM.publicId, ['alice', 'bob']);
  store.addConversation(GROUP.id, GROUP.publicId, ['alice', 'bob', 'carol']);
  replicas = [];
  devices = [];
});

afterEach(async () => {
  devices.forEach((d) => d.close());
  await Promise.all(replicas.map((r) => r.close()));
});

async function replica(opts: Partial<Parameters<typeof startReplica>[0]> = {}) {
  const r = await startReplica({ store, ...opts });
  replicas.push(r);
  return r;
}

async function device(
  r: Replica,
  userId: string,
  transports?: ('polling' | 'websocket')[],
) {
  const d = new Device(r.url, userId, store, transports);
  devices.push(d);
  await d.connected();
  return d;
}

/** Every persisted message of `conv`, once, in order, preview = last. */
function expectConsistent(d: Device, conv: { id: string }) {
  const persisted = store.messages
    .filter((m) => m.conversationId === conv.id)
    .map((m) => m.id);
  const shown = d.messagesIn(conv.id).map((m) => m.id);
  expect(shown).toEqual(persisted);
  if (persisted.length > 0) {
    expect(d.preview.get(conv.id)?.id).toBe(persisted[persisted.length - 1]);
  }
}

const has = (d: Device, id: string | undefined) => () =>
  Boolean(id && d.chat.has(id));

describe('online delivery', () => {
  it('B sees A’s message at once, and A’s ack comes only after it is stored', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');

    const ack = await alice.send(DM.publicId, 'hi bob', cid());
    expect(ack.status).toBe('ok');
    // Persisted before the ack.
    expect(store.messages.map((m) => m.id)).toContain(ack.message?.id);
    await waitFor(has(bob, ack.message?.id), 1_000);
    expect(bob.deliveries[0]).toMatchObject({ alert: true, text: 'hi bob' });
    expectConsistent(bob, DM);
  });

  it('reaches B while B is looking at a different chat (personal room, not the chat room)', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    // Bob is "in" the group; the DM message must still arrive.
    await alice.send(GROUP.publicId, 'group', cid());
    const ack = await alice.send(DM.publicId, 'dm', cid());
    await waitFor(has(bob, ack.message?.id));
    expectConsistent(bob, DM);
    expectConsistent(bob, GROUP);
  });

  it('works over long-polling as well as WebSocket', async () => {
    const r = await replica();
    const alice = await device(r, 'alice', ['polling']);
    const bob = await device(r, 'bob', ['polling']);
    const ack = await alice.send(DM.publicId, 'over polling', cid());
    await waitFor(has(bob, ack.message?.id));
    expectConsistent(bob, DM);
  });
});

describe('multiple devices', () => {
  it('every device of both people converges, the sender’s other device included', async () => {
    const r = await replica();
    const a1 = await device(r, 'alice');
    const a2 = await device(r, 'alice');
    const b1 = await device(r, 'bob');
    const b2 = await device(r, 'bob');

    const ack = await a1.send(DM.publicId, 'to all devices', cid());
    const id = ack.message?.id;
    await waitFor(() => [a2, b1, b2].every((d) => has(d, id)()));
    // The sending socket is not echoed (it has the ack); the others are, and
    // the sender's own other device is never alerted.
    expect(a1.deliveries).toHaveLength(0);
    expect(a2.deliveries[0].alert).toBe(false);
    expect(b1.deliveries[0].alert).toBe(true);
  });
});

describe('simultaneous sends', () => {
  it('two people sending at once end with the same messages in the same order everywhere', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    const carol = await device(r, 'carol');

    await Promise.all([
      ...Array.from({ length: 25 }, (_, i) =>
        alice.send(GROUP.publicId, `a${i}`, cid()),
      ),
      ...Array.from({ length: 25 }, (_, i) =>
        bob.send(GROUP.publicId, `b${i}`, cid()),
      ),
    ]);
    expect(store.messages).toHaveLength(50);
    // Senders do not get their own socket's echo; the ack is their copy.
    // Here the devices only learn the others' messages live, then a resume
    // catch-up proves the full set lines up.
    await waitFor(() => carol.chat.size === 50);
    await Promise.all([alice.catchup(), bob.catchup()]);
    [alice, bob, carol].forEach((d) => expectConsistent(d, GROUP));
  });
});

describe('retries and lost acknowledgements', () => {
  it('a send retried after an ack timeout is stored once and shown once', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    store.commitDelayMs = 300; // slower than the client's ack timeout

    const ack = await alice.send(DM.publicId, 'slow', cid(), {
      ackTimeoutMs: 100,
    });
    store.commitDelayMs = 0;
    expect(ack.status).toBe('ok');
    expect(store.messages).toHaveLength(1);
    await waitFor(has(bob, ack.message?.id));
    await sleep(100);
    expect(bob.chat.size).toBe(1);
    expectConsistent(bob, DM);
  });

  it('a message stored but never fanned out (crash after commit) reaches B on the retry', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    store.failAfterCommit = 1;

    const ack = await alice.send(DM.publicId, 'committed, then lost', cid());
    expect(ack.status).toBe('ok');
    expect(store.messages).toHaveLength(1);
    // Before: the retry returned the stored row with no recipients, so B saw
    // nothing until its next reconnect. Now the replay is delivered, silently.
    await waitFor(has(bob, ack.message?.id), 1_000);
    expect(bob.deliveries.map((m) => m.alert)).toEqual([false]);
  });

  it('a repeated delivery of the same message never duplicates it on screen', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    const id = cid();
    await alice.send(DM.publicId, 'once', id);
    await alice.send(DM.publicId, 'once', id); // a late duplicate retry
    await waitFor(() => bob.deliveries.length === 2);
    expect(bob.chat.size).toBe(1);
    expect(store.messages).toHaveLength(1);
  });
});

describe('disconnect and catch-up', () => {
  it('B gets everything sent while it was away on reconnect, without duplicates', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    await alice.send(DM.publicId, 'before', cid());
    await waitFor(() => bob.chat.size === 1);

    bob.socket.disconnect();
    for (let i = 0; i < 30; i += 1)
      await alice.send(DM.publicId, `away ${i}`, cid());
    bob.caughtUpAt = 0;
    bob.socket.connect();
    await bob.connected();
    expectConsistent(bob, DM);
  });

  it('the first catch-up after a connect is answered, not refused while the handshake is still running', async () => {
    const r = await replica({ authDelayMs: 150 });
    const bob = await device(r, 'bob');
    expect(bob.catchupRefusals).toBe(0);
  });

  it('before the fix: an ungated server refused the first catch-up of every connect', async () => {
    const r = await replica({ authDelayMs: 150, ungated: true });
    const bob = new Device(r.url, 'bob', store);
    bob.retryBaseMs = 100;
    devices.push(bob);
    await bob.connected();
    expect(bob.catchupRefusals).toBeGreaterThan(0);
  });

  it('a large absence pages through the history and then falls back to a refetch', async () => {
    const r = await replica();
    const bob = await device(r, 'bob');
    bob.socket.disconnect();
    store.insertDirect(DM.id, 'alice', 1_400); // > 5 pages of 200
    store.insertDirect(GROUP.id, 'carol', 150);
    bob.caughtUpAt = 0;
    bob.socket.connect();
    await bob.connected();
    expectConsistent(bob, DM);
    expectConsistent(bob, GROUP);
  });

  it('messages committed during the reconnect window are neither lost nor doubled', async () => {
    const r = await replica({ authDelayMs: 80 });
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    bob.socket.disconnect();
    bob.caughtUpAt = 0;
    bob.socket.connect();
    // Sent while Bob's handshake is still in progress.
    const sends = Array.from({ length: 10 }, (_, i) =>
      alice.send(DM.publicId, `window ${i}`, cid()),
    );
    await Promise.all(sends);
    await bob.connected();
    await waitFor(() => bob.chat.size === 10);
    expectConsistent(bob, DM);
  });
});

describe('backend restart', () => {
  it('B recovers messages sent around a restart once it reconnects', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const bob = await device(r, 'bob');
    await alice.send(DM.publicId, 'before restart', cid());
    await waitFor(() => bob.chat.size === 1);

    const port = r.port;
    await r.close();
    replicas = replicas.filter((x) => x !== r);
    bob.caughtUpAt = 0;
    alice.caughtUpAt = 0;
    const next = await replica({ port });
    await alice.connected();
    await alice.send(DM.publicId, 'after restart', cid());
    await bob.connected();
    await waitFor(() => bob.chat.size === 2);
    expectConsistent(bob, DM);
    void next;
  });
});

describe('several replicas and Redis', () => {
  async function pair() {
    const redis = new FakeRedisServer();
    const r1 = await replica({ redis });
    const r2 = await replica({ redis });
    await sleep(20);
    return { redis, r1, r2 };
  }

  it('A on one replica reaches B on another', async () => {
    const { r1, r2 } = await pair();
    const alice = await device(r1, 'alice');
    const bob = await device(r2, 'bob');
    const ack = await alice.send(DM.publicId, 'cross replica', cid());
    await waitFor(has(bob, ack.message?.id));
    expect(bob.deliveries).toHaveLength(1);
  });

  it('a silently dead subscriber no longer swallows delivery to the same replica', async () => {
    const { r1 } = await pair();
    const alice = await device(r1, 'alice');
    const bob = await device(r1, 'bob');
    // The server forgot this replica's subscription; the client still says
    // `ready` (an idle-cut TCP connection). Before: published, never delivered.
    r1.redis?.sub.silentDrop();
    const ack = await alice.send(DM.publicId, 'still arrives', cid());
    await waitFor(has(bob, ack.message?.id), 1_000);
    expect(bob.deliveries).toHaveLength(1);
  });

  it('during a Redis outage the other replica’s users recover from the database', async () => {
    const { r1, r2 } = await pair();
    const alice = await device(r1, 'alice');
    const bob = await device(r2, 'bob');
    const publish = r1.redis?.pub.redis.publish;
    if (publish)
      jest.mocked(publish).mockRejectedValue(new Error('ECONNRESET'));

    const ack = await alice.send(DM.publicId, 'redis is down', cid());
    expect(ack.status).toBe('ok');
    await sleep(100);
    expect(bob.chat.has(ack.message?.id ?? '')).toBe(false); // live path lost
    await bob.catchup(); // resume / reconnect / online
    expectConsistent(bob, DM);
  });
});

describe('authorization', () => {
  it('a non-member cannot send into a chat, and never receives it', async () => {
    const r = await replica();
    const alice = await device(r, 'alice');
    const carol = await device(r, 'carol');
    const refused = await carol.send(DM.publicId, 'let me in', cid());
    expect(refused).toMatchObject({ status: 'error', code: 'REJECTED' });
    await alice.send(DM.publicId, 'private', cid());
    await sleep(100);
    await carol.catchup();
    const leaked: WireMessage[] = [...carol.chat.values()].filter(
      (m) => m.internalId === DM.id,
    );
    expect(leaked).toEqual([]);
    expect(store.messages).toHaveLength(1);
  });
});
