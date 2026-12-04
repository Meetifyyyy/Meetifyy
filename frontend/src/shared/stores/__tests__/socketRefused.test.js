/** @vitest-environment jsdom */
import { it, expect, vi } from 'vitest';

/** A server that closes the socket has most often seen an expired cookie. */
const handlers = {};
const socket = {
  on: (event, run) => { handlers[event] = run; },
  io: { on: vi.fn() },
  connect: vi.fn(),
  removeAllListeners: vi.fn(),
  disconnect: vi.fn(),
};
const list = vi.fn(async () => []);

vi.mock('socket.io-client', () => ({ io: () => socket }));
vi.mock('@shared/api/apiClient', () => ({
  getBackendUrl: () => 'https://api.test',
  getNativeSessionId: () => '',
  getAccessToken: () => '',
  isApiFailoverActive: () => false,
  API_PROXY_PREFIX: '/proxy',
  whenSessionReady: () => null,
  sessionsApi: { list: () => list() },
}));

const { useGlobalSocketStore } = await import('../useGlobalSocketStore');

it('renews the session and connects again, at most once a minute', async () => {
  await useGlobalSocketStore.getState().connect(undefined, 'dev-1');

  handlers.disconnect('transport close');
  expect(list).not.toHaveBeenCalled();

  handlers.disconnect('io server disconnect');
  await vi.waitFor(() => expect(socket.connect).toHaveBeenCalledTimes(1));

  handlers.disconnect('io server disconnect');
  await new Promise((r) => { setTimeout(r, 10); });
  expect(list).toHaveBeenCalledTimes(1);
});
