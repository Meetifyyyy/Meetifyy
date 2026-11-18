// A real Socket.IO server (the backend's own socket.io 4.8.x) for the Dart
// client's interop tests. Prints {"port": n} once listening. Behaviour mirrors
// the gateway where it matters: a handshake without the right token is
// disconnected by the server.
//
//   node server.mjs [--hang-upgrade | --reject-upgrade] [--ping-interval ms] [--ping-timeout ms]
import { createServer } from 'node:http';
import { createRequire } from 'node:module';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const require = createRequire(resolve(here, '../../../../../backend/package.json'));
const { Server } = require('socket.io');

const args = process.argv.slice(2);
const flag = (name) => args.includes(name);
const value = (name, fallback) => {
  const i = args.indexOf(name);
  return i >= 0 ? Number(args[i + 1]) : fallback;
};

const http = createServer();
const io = new Server(http, {
  pingInterval: value('--ping-interval', 25000),
  pingTimeout: value('--ping-timeout', 20000),
  cors: { origin: true },
});

if (flag('--hang-upgrade') || flag('--reject-upgrade')) {
  // A middlebox in front of the WebSocket upgrade: the handshake still offers
  // "websocket", but the upgrade request is held for ever, or refused.
  http.removeAllListeners('upgrade');
  const held = [];
  http.on('upgrade', (req, socket) => {
    if (flag('--reject-upgrade')) {
      socket.end('HTTP/1.1 400 Bad Request\r\n\r\n');
    } else {
      held.push(socket);
    }
  });
}

io.on('connection', (socket) => {
  if (socket.handshake.auth?.token !== 'good') {
    socket.disconnect(true);
    return;
  }
  socket.on('echo', (data, ack) => ack?.({ echo: data, transport: socket.conn.transport.name }));
  socket.on('whoami', (ack) =>
    ack?.({
      auth: socket.handshake.auth,
      origin: socket.handshake.headers.origin ?? null,
      userAgent: socket.handshake.headers['user-agent'] ?? null,
    }));
  socket.on('silent', () => {});
  socket.on('news-please', (count) => {
    for (let i = 0; i < count; i++) socket.emit('news', { n: i });
  });
  socket.on('kick', () => socket.disconnect(true));
  socket.on('drop', () => socket.conn.close());
});

http.listen(0, '127.0.0.1', () => {
  process.stdout.write(`${JSON.stringify({ port: http.address().port })}\n`);
});
