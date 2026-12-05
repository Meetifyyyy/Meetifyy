// The mock API (mock_api.mjs) over plain HTTP on 127.0.0.1, for the Flutter
// app on the phone: a debug build with MEETIFYY_API_URL=http://localhost:4000
// and `adb reverse tcp:4000 tcp:4000`. Invented data only; nothing leaves the
// machine. Every request is printed.
//
//   node mock_server.mjs [--port 4000] [--scenario update-blocked|update-outdated]
//                        [--latency <ms>] [--jitter <ms>] [--fail-rate <0..1>]
//
// --latency/--jitter delay every response by latency ± jitter ms (a slow
// network on demand, for the instant-startup measurements); --fail-rate
// drops that share of requests with a 503 (a flaky one).
import http from 'node:http';
import { parseArgs } from 'node:util';
import { createMockApi } from './mock_api.mjs';

const { values: a } = parseArgs({
  options: {
    port: { type: 'string', default: '4000' },
    scenario: { type: 'string', default: '' },
    latency: { type: 'string', default: '0' },
    jitter: { type: 'string', default: '0' },
    'fail-rate': { type: 'string', default: '0' },
  },
});
const mock = createMockApi({ scenario: a.scenario });
const latency = Math.max(0, Number(a.latency) || 0);
const jitter = Math.max(0, Number(a.jitter) || 0);
const failRate = Math.min(1, Math.max(0, Number(a['fail-rate']) || 0));
const delay = () => Math.max(0, latency + (jitter ? (Math.random() * 2 - 1) * jitter : 0));

http
  .createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => setTimeout(() => {
      if (failRate && Math.random() < failRate) {
        console.log(`503 ${req.method} ${req.url} (dropped)`);
        res.writeHead(503, { 'Content-Type': 'application/json; charset=utf-8' });
        res.end(JSON.stringify({ message: 'Service unavailable (mock --fail-rate)' }));
        return;
      }
      const { status, body } = mock.handle({
        method: req.method,
        url: `http://localhost:${a.port}${req.url}`,
        postData: chunks.length ? Buffer.concat(chunks).toString('utf8') : undefined,
      });
      console.log(`${status} ${req.method} ${req.url}`);
      res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify(body));
    }, delay()));
  })
  .listen(Number(a.port), '127.0.0.1', () => console.log(`mock API on ${a.port}${a.scenario ? ` (${a.scenario})` : ''}${latency || jitter ? ` latency ${latency}±${jitter} ms` : ''}${failRate ? ` fail-rate ${failRate}` : ''}`));
