/** @vitest-environment jsdom */
import { describe, it, expect, vi } from 'vitest';

/**
 * API failover moves the backend mid-session; the socket must follow it. The
 * website connects on its session cookie and passes no token, and the rebuild
 * used to require one, so the web socket kept dialing the unreachable host.
 */
const accessToken = { current: '' };
const ioMock = vi.fn(() => ({ on: vi.fn(), io: { on: vi.fn() }, removeAllListeners: vi.fn(), disconnect: vi.fn(), disconnected: false }));

vi.mock('socket.io-client', () => ({ io: (...args) => ioMock(...args) }));
vi.mock('@shared/api/apiClient', () => ({
  getBackendUrl: () => 'https://dev-api.meetifyy.app',
  getNativeSessionId: () => '',
  getAccessToken: () => accessToken.current,
  isApiFailoverActive: () => false,
  API_PROXY_PREFIX: '/proxy',
  whenSessionReady: () => null,
}));

const { useGlobalSocketStore } = await import('../useGlobalSocketStore');

describe('API failover rebuilds the socket', () => {
  it('rebuilds a cookie-session socket (connected with no token) against the new origin', async () => {
    ioMock.mockClear();
    useGlobalSocketStore.setState({ socket: null, _lastToken: null, _lastOrigin: null });
    accessToken.current = '';
    // The website: signed in on its cookie, no token passed.
    await useGlobalSocketStore.getState().connect(undefined, 'dev-1');
    expect(ioMock).toHaveBeenCalledTimes(1);
    window.dispatchEvent(new Event('api:origin-changed'));
    await vi.waitFor(() => expect(ioMock).toHaveBeenCalledTimes(2));
  });

  it('does nothing when signed out (no socket)', async () => {
    ioMock.mockClear();
    useGlobalSocketStore.setState({ socket: null, _lastToken: null, _lastOrigin: null });
    window.dispatchEvent(new Event('api:origin-changed'));
    await new Promise((r) => setTimeout(r, 10));
    expect(ioMock).not.toHaveBeenCalled();
  });
});
