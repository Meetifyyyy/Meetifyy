import { create } from 'zustand';
import { getAccessToken, getBackendUrl, getNativeSessionId, isApiFailoverActive, API_PROXY_PREFIX, sessionsApi, whenSessionReady } from '@shared/api/apiClient';

/**
 * socket.io-client, loaded on the first connect rather than with the app.
 *
 * It is only ever used signed in, so a signed-out launch never needed it, and
 * a signed-in one needs it after the session is restored — not while the entry
 * bundle is being parsed under the splash.
 */
let _ioPromise = null;
const loadIo = () => {
  if (!_ioPromise) {
    _ioPromise = import('socket.io-client')
      .then((m) => m.io)
      .catch((err) => { _ioPromise = null; throw err; });
  }
  return _ioPromise;
};

// Bumped by every connect and disconnect, so a connect whose library load
// resolves after something newer has happened does nothing.
let _refusedAt = 0;
let _connectSeq = 0;

export const useGlobalSocketStore = create((set, get) => ({
  socket: null,
  isConnected: false,
  reconnectCount: 0,
  // When the socket last dropped, recorded in the handler itself so a paused
  // WebView cannot delay it the way a React effect cleanup can.
  lastDisconnectAt: 0,
  _lastToken: null,
  _lastOrigin: null,
  _lastDeviceId: null,
  // The native session id the current socket connected under (installed app
  // only; see `revive`).
  _lastSessionId: null,
  _gaveUp: false,

  connect: (token, deviceId) => {
    const { socket, _lastToken, _lastOrigin } = get();
    const targetOrigin = getBackendUrl();

    // Singleton Guard: skip if a socket is already live for this token AND this
    // origin. The origin is part of the guard because API failover can move the
    // backend mid-session, and the existing socket is then pointed at a host
    // this network cannot reach.
    if (socket && token === _lastToken && targetOrigin === _lastOrigin && !socket.disconnected) {
      return;
    }

    if (socket) {
      try {
        socket.removeAllListeners();
        socket.disconnect();
      } catch {}
      // Not left pointing at the socket just closed while the replacement loads.
      set({ socket: null, isConnected: false });
    }

    const seq = ++_connectSeq;
    // With the stored credential loaded: the installed app shows its saved
    // account before the Keystore has been read, and a handshake sent in that
    // window names no token and is refused. Resolves at once on the website.
    const credentialLoaded = Promise.resolve(whenSessionReady?.()).catch(() => {});
    return Promise.all([loadIo(), credentialLoaded]).then(([io]) => {
      if (seq !== _connectSeq) return;
      build(io);
    }).catch(() => {
      // The chunk could not load (offline mid-deploy). Realtime is an
      // enhancement; the next connect — on reconnect or resume — tries again.
    });

    function build(io) {
      const socketUrl = getBackendUrl();
      // When the API has failed over to the same-origin proxy, realtime has to go
      // with it — the direct host is unreachable on this network. The proxy is an
      // HTTP rewrite, so the WebSocket upgrade will not complete through it and
      // the connection stays on long-polling. Degraded, but live.
      const viaProxy = isApiFailoverActive();
      const newSocket = io(socketUrl, {
        path: viaProxy ? `${API_PROXY_PREFIX}/socket.io` : '/socket.io',
        // A function, so every (re)connection sends the CURRENT credentials.
        //
        // The installed app has no session cookie to carry them, and its tokens
        // live in secure storage rather than in the `session` object the caller
        // holds — `token` is undefined there — so they are read from the API
        // client, which also means a reconnect after a token refresh does not
        // present the stale one. The gateway disconnects a handshake that names
        // no token or no session.
        auth: (send) => send({
          token: token || getAccessToken() || undefined,
          deviceId,
          sessionId: getNativeSessionId() || undefined,
        }),
        // Start on long-polling and let engine.io upgrade to WebSocket once it has
        // proved the upgrade actually completes.
        //
        // WebSocket-first saves a round-trip on a clean network, but on the
        // filtered networks this app has to work on — college and public Wi-Fi
        // behind an intercepting proxy — the upgrade does not fail fast. The
        // proxy accepts the TCP connection and then resets or silently drops it,
        // so every connect burned the full handshake timeout before falling back,
        // and reconnects repeated that. Polling connects immediately on those
        // networks, and `upgrade: true` still gets a real WebSocket everywhere
        // that allows one, a few hundred milliseconds later.
        transports: ['polling', 'websocket'],
        upgrade: true,
        // Don't sit on a hung upgrade behind a middlebox that never answers.
        timeout: 8000,
        withCredentials: true,
        autoConnect: true,
        reconnection: true,
        reconnectionAttempts: 15,
        reconnectionDelay: 1000,
        reconnectionDelayMax: 10000,
      });

      newSocket.on('connect', () => {
        set((state) => ({
          isConnected: true,
          reconnectCount: state.reconnectCount + 1,
          _gaveUp: false,
        }));
      });

      // The built-in loop has spent its attempts and stopped; see `revive`.
      newSocket.io.on('reconnect_failed', () => set({ _gaveUp: true }));

      newSocket.on('disconnect', (reason) => {
        set({ isConnected: false, lastDisconnectAt: Date.now() });
        // Refused by the server, most often because the session cookie ran out
        // while this tab was idle. A signed-in request renews it, or signs this
        // device out; only then is it worth connecting again, once a minute.
        if (reason !== 'io server disconnect' || Date.now() - _refusedAt < 60_000) return;
        _refusedAt = Date.now();
        Promise.resolve(sessionsApi.list())
          .then(() => { if (get().socket === newSocket) newSocket.connect(); })
          .catch(() => {});
      });

      // The server closed this socket because this device's login was signed
      // out (Settings > Devices on another device, a password change). It is
      // not taken on the socket's word: one signed-in request is made, and if
      // the session really is gone the API's 401 path signs this device out at
      // once instead of whenever its next request happened to run. A session
      // that is fine answers normally and nothing changes.
      newSocket.on('session:revoked', () => {
        Promise.resolve(sessionsApi.list()).catch(() => {});
      });

      // Refreshed on every (re)connect: `auth` reads the session id afresh.
      newSocket.on('connect', () => set({ _lastSessionId: getNativeSessionId() || null }));

      set({ socket: newSocket, _lastToken: token, _lastOrigin: socketUrl, _lastDeviceId: deviceId, _lastSessionId: getNativeSessionId() || null });
    }
  },

  disconnect: () => {
    _connectSeq += 1;
    const { socket } = get();
    if (socket) {
      try {
        socket.removeAllListeners();
        socket.disconnect();
        socket.close();
      } catch {}
      set({ socket: null, isConnected: false, _lastToken: null, _lastOrigin: null, _lastDeviceId: null, _lastSessionId: null, reconnectCount: 0, _gaveUp: false });
    }
  },
}));

/**
 * Revives a socket that has given up.
 *
 * The reconnect loop stops after `reconnectionAttempts` (about two minutes of
 * backoff), and nothing else ever called `connect()` again — so a phone that
 * spent a few minutes underground, or in the background, came back with
 * realtime silently dead until the token next rotated. Coming back to the app
 * or regaining the network is exactly when it is worth one more try.
 *
 * Only after the manager reports `reconnect_failed`, so this never races a
 * loop that is still backing off — and never re-dials a socket the SERVER
 * disconnected for a session that is still the one it named: the `disconnect`
 * handler has already asked the API about that session. The `connect` handler re-runs the missed-message sync on its own.
 *
 * One exception, installed app only: a socket the server closed whose session
 * has since been REPLACED. A token refresh rotates the session id, and a
 * server that judged the old id alone closed the socket within a minute of
 * every refresh, leaving every live feature dead until a restart. The server
 * now follows the rotation; this covers a socket closed before it did. It
 * dials once per new id: a real sign-out has no new id to dial with.
 */
if (typeof window !== 'undefined') {
  const revive = () => {
    if (typeof document !== 'undefined' && document.visibilityState === 'hidden') return;
    const { socket, _gaveUp, _lastSessionId } = useGlobalSocketStore.getState();
    if (!socket || socket.connected) return;
    if (_gaveUp) {
      useGlobalSocketStore.setState({ _gaveUp: false });
      try { socket.connect(); } catch {}
      return;
    }
    const sessionId = getNativeSessionId() || null;
    if (!socket.active && sessionId && sessionId !== _lastSessionId) {
      useGlobalSocketStore.setState({ _lastSessionId: sessionId });
      try { socket.connect(); } catch {}
    }
  };
  document.addEventListener('visibilitychange', revive);
  window.addEventListener('online', revive);
}

// API failover moves the backend to the same-origin proxy mid-session. The
// socket that is open at that moment is pointed at a host this network cannot
// reach, and its own reconnect loop would retry that same host forever — so
// rebuild it against the new origin.
if (typeof window !== 'undefined') {
  window.addEventListener('api:origin-changed', () => {
    const { socket, _lastToken, _lastDeviceId, connect } = useGlobalSocketStore.getState();
    // Signed in means a socket exists, not that a token was passed: the website
    // connects on its session cookie with no token at all, and gating on one
    // left its socket dialing the unreachable host after every failover.
    if (!socket && !_lastToken) return;
    if (socket) {
      try {
        socket.removeAllListeners();
        socket.disconnect();
      } catch {}
      useGlobalSocketStore.setState({ socket: null, isConnected: false });
    }
    connect(_lastToken, _lastDeviceId);
  });
}
