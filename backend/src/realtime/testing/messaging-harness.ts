import { createServer, type Server as HttpServer } from 'http';
import type { AddressInfo } from 'net';
import type { ExecutionContext } from '@nestjs/common';
import {
  ForbiddenException,
  ServiceUnavailableException,
} from '@nestjs/common';
import { lastValueFrom, from } from 'rxjs';
import { Server } from 'socket.io';
import {
  io as connectClient,
  type Socket as ClientSocket,
} from 'socket.io-client';
import { buildGateway } from './gateway.fixture';
import type { FakeRedisServer } from './fake-redis';
import { SocketTraceInterceptor } from '../socket-trace.interceptor';
import type { AppSocket } from '../socket-types';
import type { SocketIdentity } from '../../common/types/authenticated-request';
import type { DefaultEventsMap } from 'socket.io';
import { stub } from '../../common/testing/stub';

/**
 * End-to-end messaging rig: the real RealtimeGateway handlers and SocketRelay
 * behind real Socket.IO servers ("replicas", optionally sharing one in-memory
 * Redis), and real socket.io-client devices that run the app's own sync rules
 * (catch-up from a server sync point on every connect, dedupe by id, forward-
 * only preview, at-least-once send with a stable client id).
 *
 * Persistence is an in-memory store with the server's contract: a message is
 * stored before the send is acknowledged; (sender, clientId) is unique and a
 * repeat returns the stored row with its recipients and no alert list; catch-
 * up pages by (createdAt, id) from `since` minus a 10 s overlap. The real
 * queries behind that contract are covered by the messages service specs.
 */

export interface WireMessage {
  id: string;
  conversationId: string;
  publicId: string;
  internalId: string;
  senderId: string;
  createdAt: string;
  text: string;
  clientId: string | null;
  alert?: boolean;
}

interface StoredMessage {
  id: string;
  conversationId: string;
  senderId: string;
  clientMessageId: string | null;
  createdAt: Date;
  text: string;
}

interface Conversation {
  id: string;
  publicId: string;
  members: string[];
}

const OVERLAP_MS = 10_000;

export const sleep = (ms: number) =>
  new Promise<void>((resolve) => setTimeout(resolve, ms));

export class MessageStore {
  readonly conversations = new Map<string, Conversation>();
  readonly messages: StoredMessage[] = [];
  /** Catch-up page size; the server's is 200. */
  pageSize = 200;
  /** Delay before a send commits (a slow database). */
  commitDelayMs = 0;
  /**
   * Fail the next N sends AFTER they committed, as a crash between the commit
   * and the fan-out does: stored, but the sender gets an error and nobody is
   * told.
   */
  failAfterCommit = 0;
  private seq = 0;
  private anonymous = 0;
  private lastAt = 0;
  private readonly locks = new Map<string, Promise<unknown>>();

  addConversation(id: string, publicId: string, members: string[]): void {
    this.conversations.set(id, { id, publicId, members });
  }

  private resolve(idOrPublic: string): Conversation | undefined {
    return (
      this.conversations.get(idOrPublic) ??
      [...this.conversations.values()].find((c) => c.publicId === idOrPublic)
    );
  }

  membershipsOf(userId: string) {
    return [...this.conversations.values()]
      .filter((c) => c.members.includes(userId))
      .map((c) => ({
        conversationId: c.id,
        conversation: { publicId: c.publicId },
      }));
  }

  /** Strictly increasing server time, as rows ordered by (createdAt, id). */
  private now(): Date {
    this.lastAt = Math.max(Date.now(), this.lastAt + 1);
    return new Date(this.lastAt);
  }

  /** Writes rows directly (a long absence's worth of history). */
  insertDirect(conversationId: string, senderId: string, count: number): void {
    for (let i = 0; i < count; i += 1) {
      this.messages.push({
        id: `m-${String(++this.seq).padStart(7, '0')}`,
        conversationId,
        senderId,
        clientMessageId: null,
        createdAt: this.now(),
        text: `bulk ${i}`,
      });
    }
  }

  private format(
    m: StoredMessage,
    conv: Conversation,
    recipientIds: string[],
    unmutedRecipientIds: string[],
  ) {
    return {
      id: m.id,
      conversationId: conv.publicId,
      publicId: conv.publicId,
      internalId: conv.id,
      senderId: m.senderId,
      createdAt: m.createdAt.toISOString(),
      text: m.text,
      clientId: m.clientMessageId,
      tempId: m.clientMessageId,
      isInstantMatch: false,
      recipientIds,
      unmutedRecipientIds,
    };
  }

  /** Same-client-id sends run one at a time, as withClientSendLock makes them. */
  send(senderId: string, conversationId: string, dto: unknown) {
    const body = (dto ?? {}) as { clientId?: unknown; text?: unknown };
    const clientId = typeof body.clientId === 'string' ? body.clientId : null;
    const key = `${senderId}|${clientId ?? `anon-${++this.anonymous}`}`;
    const previous = this.locks.get(key) ?? Promise.resolve();
    const run = previous.then(
      () => this.sendOnce(senderId, conversationId, clientId, body.text),
      () => this.sendOnce(senderId, conversationId, clientId, body.text),
    );
    this.locks.set(
      key,
      run.catch(() => undefined),
    );
    return run;
  }

  private async sendOnce(
    senderId: string,
    conversationId: string,
    clientId: string | null,
    text: unknown,
  ) {
    const conv = this.resolve(conversationId);
    if (!conv) throw new ForbiddenException('Conversation not found');
    const recipients = conv.members.filter((u) => u !== senderId);
    const existing = clientId
      ? this.messages.find(
          (m) => m.senderId === senderId && m.clientMessageId === clientId,
        )
      : undefined;
    if (existing) return this.format(existing, conv, recipients, []);
    if (!conv.members.includes(senderId)) {
      throw new ForbiddenException({
        code: 'NOT_A_MEMBER',
        message: 'You are not a member of this conversation',
      });
    }
    if (this.commitDelayMs > 0) await sleep(this.commitDelayMs);
    const row: StoredMessage = {
      id: `m-${String(++this.seq).padStart(7, '0')}`,
      conversationId: conv.id,
      senderId,
      clientMessageId: clientId,
      createdAt: this.now(),
      text: typeof text === 'string' ? text : '',
    };
    this.messages.push(row);
    if (this.failAfterCommit > 0) {
      this.failAfterCommit -= 1;
      throw new ServiceUnavailableException('lost after commit');
    }
    return this.format(row, conv, recipients, recipients);
  }

  catchup(userId: string, since: string, after?: string) {
    const syncedAt = new Date().toISOString();
    let from = new Date(Date.parse(since) - OVERLAP_MS).getTime();
    let fromId: string | null = null;
    if (after) {
      const [d, id] = after.split('|');
      from = Date.parse(d);
      fromId = id;
    }
    const mine = new Set(
      this.membershipsOf(userId).map((m) => m.conversationId),
    );
    const rows = this.messages
      .filter((m) => mine.has(m.conversationId))
      .filter((m) => {
        const t = m.createdAt.getTime();
        return t > from || (fromId !== null && t === from && m.id > fromId);
      })
      .sort(
        (a, b) =>
          a.createdAt.getTime() - b.createdAt.getTime() ||
          a.id.localeCompare(b.id),
      );
    const page = rows.slice(0, this.pageSize);
    const hasMore = rows.length > this.pageSize;
    const last = page[page.length - 1];
    return {
      messages: page.map((m) => {
        const conv = this.conversations.get(m.conversationId);
        if (!conv) throw new Error('orphan row');
        return this.format(m, conv, [], []);
      }),
      hasMore,
      cursor:
        hasMore && last ? `${last.createdAt.toISOString()}|${last.id}` : null,
      syncedAt,
    };
  }

  /** What a REST history fetch of every chat would return for this user. */
  historyFor(userId: string): WireMessage[] {
    const mine = new Set(
      this.membershipsOf(userId).map((m) => m.conversationId),
    );
    return this.messages
      .filter((m) => mine.has(m.conversationId))
      .map((m) => {
        const conv = this.conversations.get(m.conversationId);
        if (!conv) throw new Error('orphan row');
        return {
          id: m.id,
          conversationId: conv.publicId,
          publicId: conv.publicId,
          internalId: conv.id,
          senderId: m.senderId,
          createdAt: m.createdAt.toISOString(),
          text: m.text,
          clientId: m.clientMessageId,
        };
      });
  }
}

export interface ReplicaOptions {
  store: MessageStore;
  redis?: FakeRedisServer;
  /** Reuse a port (a restart of the same backend). */
  port?: number;
  /** Simulated handshake latency (session/profile lookups), ms. */
  authDelayMs?: number;
  /** Bind handlers without the connect gate: how the server behaved before. */
  ungated?: boolean;
}

export interface Replica {
  url: string;
  port: number;
  redis: {
    pub: ReturnType<FakeRedisServer['connection']>;
    sub: ReturnType<FakeRedisServer['connection']>;
  } | null;
  close(): Promise<void>;
}

interface ProfileRow {
  accountStatus: string;
  username: string;
  displayName: string | null;
}

type Membership = ReturnType<MessageStore['membershipsOf']>[number];

type IoServer = Server<
  DefaultEventsMap,
  DefaultEventsMap,
  DefaultEventsMap,
  SocketIdentity
>;

export async function startReplica(opts: ReplicaOptions): Promise<Replica> {
  const { store } = opts;
  const pub = opts.redis?.connection() ?? null;
  const sub = opts.redis?.connection() ?? null;
  const authDelay = opts.authDelayMs ?? 0;
  const gateway = buildGateway({
    supabase: { isConfigured: true },
    jwtGuard: {
      validateToken: async (token: string) => {
        await sleep(authDelay);
        return { id: token };
      },
    },
    prisma: {
      userSession: {
        findUnique: (args: { where: { id?: string } }) =>
          Promise.resolve({
            revoked: false,
            expiresAt: new Date(Date.now() + 3_600_000),
            userId: String(args.where.id).replace(/^s-/, ''),
          }),
      },
      user: {
        findUnique: jest.fn<Promise<ProfileRow>, []>(() =>
          Promise.resolve({
            accountStatus: 'ACTIVE',
            username: 'someone',
            displayName: null,
          }),
        ),
      },
      conversationParticipant: {
        findMany: jest.fn<
          Promise<Membership[]>,
          [{ where: { userId?: unknown } }]
        >((args) =>
          Promise.resolve(store.membershipsOf(String(args.where.userId))),
        ),
      },
    },
    presence: {
      setOnline: () => Promise.resolve(),
      setOffline: () => Promise.resolve(),
      registerSocketValidator: () => undefined,
      onStatusChange: () => undefined,
    },
    instantMatchLimiter: { consume: () => true },
    messages: {
      sendMessage: jest.fn<
        ReturnType<MessageStore['send']>,
        [string, string, unknown]
      >((senderId, conversationId, dto) =>
        store.send(senderId, conversationId, dto),
      ),
      getCatchupMessages: jest.fn<
        Promise<ReturnType<MessageStore['catchup']>>,
        [string, string, string?]
      >((userId, since, after) =>
        Promise.resolve(store.catchup(userId, since, after)),
      ),
    },
    redis:
      pub && sub
        ? { getPubClient: () => pub.redis, getSubClient: () => sub.redis }
        : {},
  });

  const http: HttpServer = createServer();
  const io: IoServer = new Server(http, {
    pingInterval: 500,
    pingTimeout: 500,
  });
  gateway.server = io;
  gateway.afterInit();
  const interceptor = new SocketTraceInterceptor();

  io.on('connection', (socket: AppSocket) => {
    // As Nest does it: the connect is not awaited before events are bound.
    void gateway.handleConnection(socket);
    const bind = (
      event: string,
      handle: (data: unknown) => Promise<unknown>,
    ) => {
      socket.on(event, (data: unknown, ack?: (res: unknown) => void) => {
        const ctx = stub<ExecutionContext>({
          getType: <T extends string>() => 'ws' as T,
          switchToWs: () => ({
            getPattern: () => event,
            getClient: () => socket,
          }),
        });
        const result = opts.ungated
          ? handle(data)
          : lastValueFrom(
              interceptor.intercept(ctx, { handle: () => from(handle(data)) }),
              { defaultValue: undefined },
            );
        void result.then((res) => ack?.(res));
      });
    };
    bind('message:send', (d) => gateway.handleSendMessage(socket, d));
    bind('message:catchup', (d) => gateway.handleMessageCatchup(socket, d));
    socket.on('disconnect', () => void gateway.handleDisconnect(socket));
  });

  await new Promise<void>((resolve, reject) => {
    http.once('error', reject);
    http.listen(opts.port ?? 0, '127.0.0.1', () => resolve());
  });
  const port = (http.address() as AddressInfo).port;
  return {
    url: `http://127.0.0.1:${port}`,
    port,
    redis: pub && sub ? { pub, sub } : null,
    close: async () => {
      gateway.onModuleDestroy();
      // As a process exit does: transports close, clients reconnect.
      await new Promise<void>((resolve) => {
        void io.close(() => resolve());
      });
    },
  };
}

interface CatchupReply {
  status?: string;
  messages?: WireMessage[];
  hasMore?: boolean;
  cursor?: string | null;
  syncedAt?: string;
}

interface SendAck {
  status?: string;
  code?: string;
  message?: WireMessage;
}

/**
 * One signed-in device running the app's sync rules: catch-up from the last
 * server `syncedAt` on every connect (paged, up to 5 pages, then a history
 * refetch), a failed catch-up retried with backoff, dedupe by id, and a
 * forward-only list preview per chat.
 */
export class Device {
  readonly socket: ClientSocket;
  readonly chat = new Map<string, WireMessage>();
  /** Every `message:new` as delivered, repeats included. */
  readonly deliveries: WireMessage[] = [];
  readonly preview = new Map<string, WireMessage>();
  catchupRuns = 0;
  catchupRefusals = 0;
  lastSync: string | null = null;
  /** When the most recent catch-up finished. */
  caughtUpAt = 0;
  retryBaseMs = 5_000;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private running: Promise<void> | null = null;

  constructor(
    url: string,
    readonly userId: string,
    private readonly store: MessageStore,
    transports: ('polling' | 'websocket')[] = ['websocket'],
  ) {
    this.socket = connectClient(url, {
      auth: { token: userId, sessionId: `s-${userId}` },
      transports,
      forceNew: true,
      reconnectionDelay: 50,
      reconnectionDelayMax: 200,
    });
    this.socket.on('message:new', (m: WireMessage) => {
      this.deliveries.push(m);
      this.apply(m);
    });
    // The app's catch-up runs on every connect, the first included.
    this.socket.on('connect', () => void this.catchup());
  }

  apply(m: WireMessage): void {
    this.chat.set(m.id, m);
    const key = m.internalId;
    const shown = this.preview.get(key);
    const newer =
      !shown ||
      Date.parse(m.createdAt) > Date.parse(shown.createdAt) ||
      (m.createdAt === shown.createdAt && m.id > shown.id);
    if (newer) this.preview.set(key, m);
  }

  /** The chat's messages in server order. */
  messagesIn(internalId: string): WireMessage[] {
    return [...this.chat.values()]
      .filter((m) => m.internalId === internalId)
      .sort(
        (a, b) =>
          Date.parse(a.createdAt) - Date.parse(b.createdAt) ||
          a.id.localeCompare(b.id),
      );
  }

  catchup(): Promise<void> {
    if (this.running) return this.running;
    this.running = this.runCatchup().finally(() => {
      this.running = null;
    });
    return this.running;
  }

  private async runCatchup(): Promise<void> {
    this.catchupRuns += 1;
    if (this.retryTimer) clearTimeout(this.retryTimer);
    const since = this.lastSync ?? new Date(Date.now() - 300_000).toISOString();
    let after: string | undefined;
    let syncedAt: string | null = null;
    for (let page = 0; page < 5; page += 1) {
      let res: CatchupReply;
      try {
        res = (await this.socket
          .timeout(5_000)
          .emitWithAck(
            'message:catchup',
            after ? { since, after } : { since },
          )) as CatchupReply;
      } catch {
        res = {};
      }
      if (res.status !== 'ok' || !Array.isArray(res.messages)) {
        this.catchupRefusals += 1;
        this.retryTimer = setTimeout(() => {
          if (this.socket.connected) void this.catchup();
        }, this.retryBaseMs);
        return;
      }
      res.messages.forEach((m) => this.apply(m));
      if (syncedAt === null) syncedAt = res.syncedAt ?? '';
      if (!res.hasMore || !res.cursor) {
        this.lastSync = syncedAt || new Date().toISOString();
        this.caughtUpAt = Date.now();
        return;
      }
      after = res.cursor;
    }
    // Too large to replay: refetch every chat's history (REST).
    this.store.historyFor(this.userId).forEach((m) => this.apply(m));
    this.lastSync = syncedAt || new Date().toISOString();
    this.caughtUpAt = Date.now();
  }

  /** At-least-once send with a stable client id, as the app's outbox does. */
  async send(
    conversationId: string,
    text: string,
    clientId: string,
    { ackTimeoutMs = 2_000, attempts = 5 } = {},
  ): Promise<SendAck> {
    let last: SendAck = {};
    for (let i = 0; i < attempts; i += 1) {
      try {
        last = (await this.socket
          .timeout(ackTimeoutMs)
          .emitWithAck('message:send', {
            conversationId,
            clientId,
            tempId: clientId,
            text,
          })) as SendAck;
        if (last.status === 'ok' || last.code === 'REJECTED') return last;
      } catch {
        last = { status: 'timeout' };
      }
      await sleep(50);
    }
    return last;
  }

  connected(): Promise<void> {
    if (this.socket.connected && this.caughtUpAt) return Promise.resolve();
    return waitFor(() => this.socket.connected && this.caughtUpAt > 0);
  }

  close(): void {
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.socket.removeAllListeners();
    this.socket.disconnect();
  }
}

export async function waitFor(
  check: () => boolean,
  timeoutMs = 8_000,
): Promise<void> {
  const started = Date.now();
  while (!check()) {
    if (Date.now() - started > timeoutMs) throw new Error('waitFor timed out');
    await sleep(10);
  }
}
