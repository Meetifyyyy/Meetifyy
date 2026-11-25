import type { CallHandler, ExecutionContext } from '@nestjs/common';
import { lastValueFrom, of, throwError } from 'rxjs';
import type { BackgroundWork } from '../observability/background-trace';
import { stub } from '../common/testing/stub';

const units: BackgroundWork[] = [];
jest.mock('../observability/background-trace', () => ({
  traceBackground: jest.fn(
    (work: BackgroundWork, run: () => Promise<unknown>) => {
      units.push(work);
      return run();
    },
  ),
}));

import {
  SOCKET_TRACE_RATES,
  SocketTraceInterceptor,
} from './socket-trace.interceptor';
import { trackConnection } from './connection-ready';

function wsContext(
  event: string,
  type = 'ws',
  client: object = {},
): ExecutionContext {
  return stub<ExecutionContext>({
    getType: <T extends string>() => type as T,
    switchToWs: () => ({ getPattern: () => event, getClient: () => client }),
  });
}

const handler = (result: unknown): CallHandler =>
  stub<CallHandler>({ handle: () => of(result) });

describe('SocketTraceInterceptor', () => {
  const interceptor = new SocketTraceInterceptor();
  beforeEach(() => {
    units.length = 0;
  });

  it('traces an event as one unit and passes its ack through', async () => {
    const ack = { status: 'ok' };
    const result = await lastValueFrom(
      interceptor.intercept(wsContext('message:send'), handler(ack)),
    );
    expect(result).toBe(ack);
    expect(units).toEqual([
      { name: 'ws message:send', op: 'websocket.server', traceRate: undefined },
    ]);
  });

  it('caps frequent events at their own rate', async () => {
    await lastValueFrom(
      interceptor.intercept(wsContext('typing:start'), handler(undefined)),
    );
    expect(units[0].traceRate).toBe(SOCKET_TRACE_RATES['typing:start']);
    expect(units[0].traceRate).toBeLessThan(0.1);
  });

  it('does not trace ping at all', async () => {
    const pong = { event: 'pong' };
    const result = await lastValueFrom(
      interceptor.intercept(wsContext('ping'), handler(pong)),
    );
    expect(result).toBe(pong);
    expect(units).toEqual([]);
  });

  it('a handler with no ack still completes', async () => {
    const result = await lastValueFrom(
      interceptor.intercept(
        wsContext('post:leave'),
        stub<CallHandler>({
          handle: () => of(),
        }),
      ),
      { defaultValue: 'nothing' },
    );
    expect(result).toBeUndefined();
  });

  it("lets a handler's error reach the gateway as before", async () => {
    const failure = new Error('handler failed');
    await expect(
      lastValueFrom(
        interceptor.intercept(
          wsContext('message:send'),
          stub<CallHandler>({ handle: () => throwError(() => failure) }),
        ),
      ),
    ).rejects.toBe(failure);
  });

  it('leaves non-socket contexts alone', async () => {
    await lastValueFrom(
      interceptor.intercept(wsContext('x', 'http'), handler(1)),
    );
    expect(units).toEqual([]);
  });

  it('holds an event until its socket has finished connecting', async () => {
    // Nest runs handlers without awaiting handleConnection; a catch-up sent
    // on `connect` used to find no user and be refused.
    const socket = {};
    let finishConnect = () => {};
    trackConnection(
      socket,
      new Promise<void>((resolve) => (finishConnect = resolve)),
    );
    const order: string[] = [];
    const run = lastValueFrom(
      interceptor.intercept(wsContext('message:catchup', 'ws', socket), {
        handle: () => {
          order.push('handler');
          return of('ack');
        },
      }),
    );
    await new Promise((r) => setTimeout(r, 5));
    expect(order).toEqual([]);
    order.push('connected');
    finishConnect();
    await expect(run).resolves.toBe('ack');
    expect(order).toEqual(['connected', 'handler']);
  });

  it('still runs the handler when the connect failed', async () => {
    const socket = {};
    trackConnection(socket, Promise.reject(new Error('lookup failed')));
    await expect(
      lastValueFrom(
        interceptor.intercept(wsContext('ping', 'ws', socket), handler('pong')),
      ),
    ).resolves.toBe('pong');
  });
});
