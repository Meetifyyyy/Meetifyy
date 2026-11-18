// The mock API (mock_api.mjs) over plain HTTP on 127.0.0.1, for the Flutter
// app on the phone: a debug build with MEETIFYY_API_URL=http://localhost:4000
// and `adb reverse tcp:4000 tcp:4000`. Invented data only; nothing leaves the
// machine. Every request is printed.
//
//   node mock_server.mjs [--port 4000] [--scenario update-blocked|update-outdated]
import http from 'node:http';
import { parseArgs } from 'node:util';
import { createMockApi } from './mock_api.mjs';

const { values: a } = parseArgs({
  options: { port: { type: 'string', default: '4000' }, scenario: { type: 'string', default: '' } },
});
const mock = createMockApi({ scenario: a.scenario });

http
  .createServer((req, res) => {
    const chunks = [];
    req.on('data', (c) => chunks.push(c));
    req.on('end', () => {
      const { status, body } = mock.handle({
        method: req.method,
        url: `http://localhost:${a.port}${req.url}`,
        postData: chunks.length ? Buffer.concat(chunks).toString('utf8') : undefined,
      });
      console.log(`${status} ${req.method} ${req.url}`);
      res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify(body));
    });
  })
  .listen(Number(a.port), '127.0.0.1', () => console.log(`mock API on ${a.port}${a.scenario ? ` (${a.scenario})` : ''}`));
