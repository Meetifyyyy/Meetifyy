// Measures one route of the shipped Capacitor bundle in an already-running
// headless Chrome (CDP on 127.0.0.1:9333), emulating the I2208. Writes
// <out>.png (screenshot) and <out>.json (every visible element: tag, class
// without hashes, own text, box, computed styles). See README.md.
//
//   node capture.mjs --url http://127.0.0.1:5179/home --out <dir>/home-light
//        [--theme light|dark] [--insets 30,48] [--native] [--signed-in] [--mock] [--session json]
//        [--frontend ../../../../frontend] [--wait 4000] [--root body]
//        [--eval "<js run before measuring>"] [--log-requests] [--scenario update-blocked]
//
// --native     inject Capacitor's bridge + plugin headers with fake native
//              plugins (native_shim.mjs), so the bundle runs as in the app;
// --signed-in  seed a throwaway session and answer the API from mock_api.mjs;
// --mock       answer the API from mock_api.mjs without a session (sign-up,
//              password reset), Supabase's auth calls included;
// --session '{"key":"value"}'  seed the tab's sessionStorage before the route
//              loads (a sign-up part-way through: meetifyy_signup_data/_step/_time).
// API requests are answered in the browser (CDP Fetch); start Chrome with
// --host-resolver-rules="MAP * ~NOTFOUND , EXCLUDE 127.0.0.1" so nothing else
// can leave the machine.
import { writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { execFileSync } from 'node:child_process';
import { parseArgs } from 'node:util';
import { buildNativeShim } from './native_shim.mjs';
import { createMockApi } from './mock_api.mjs';

const here = dirname(fileURLToPath(import.meta.url));
const { values: a } = parseArgs({
  options: {
    url: { type: 'string' },
    out: { type: 'string' },
    theme: { type: 'string', default: 'light' },
    insets: { type: 'string', default: '0,0' },
    native: { type: 'boolean', default: false },
    'signed-in': { type: 'boolean', default: false },
    mock: { type: 'boolean', default: false },
    session: { type: 'string', default: '' },
    frontend: { type: 'string', default: resolve(here, '../../../../frontend') },
    wait: { type: 'string', default: '4000' },
    root: { type: 'string', default: 'body' },
    eval: { type: 'string' },
    'log-requests': { type: 'boolean', default: false },
    scenario: { type: 'string', default: '' },
  },
});
if (!a.url || !a.out) throw new Error('--url and --out are required');
const [insetTop, insetBottom] = a.insets.split(',').map(Number);

const list = await (await fetch('http://127.0.0.1:9333/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(list.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r, { once: true }));
let id = 0;
const pending = new Map();
const listeners = new Map();
ws.addEventListener('message', (e) => {
  const m = JSON.parse(e.data);
  if (m.id && pending.has(m.id)) {
    pending.get(m.id)(m);
    pending.delete(m.id);
  } else if (m.method && listeners.has(m.method)) listeners.get(m.method)(m.params);
});
const send = (method, params = {}) =>
  new Promise((r) => {
    const i = ++id;
    if (process.env.CAPTURE_DEBUG) console.error(`→ ${method}`);
    pending.set(i, r);
    ws.send(JSON.stringify({ id: i, method, params }));
  });
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

await send('Emulation.setDeviceMetricsOverride', { width: 393, height: 876, deviceScaleFactor: 2.75, mobile: true });
await send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: a.theme }] });
await send('Emulation.setUserAgentOverride', {
  userAgent:
    'Mozilla/5.0 (Linux; Android 15; I2208 Build/AP3A; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 Mobile Safari/537.36',
});
if (process.env.CAPTURE_DEBUG) {
  listeners.set('Runtime.consoleAPICalled', (p) =>
    console.error(`[console.${p.type}]`, p.args.map((x) => x.value ?? x.description ?? '').join(' ').slice(0, 300)));
  listeners.set('Runtime.exceptionThrown', (p) =>
    console.error('[exception]', (p.exceptionDetails.exception?.description ?? p.exceptionDetails.text).slice(0, 500)));
}
// A JavaScript dialog would block every later call; dismiss and report it.
listeners.set('Page.javascriptDialogOpening', (p) => {
  console.error(`[dialog ${p.type}] ${p.message}`);
  void send('Page.handleJavaScriptDialog', { accept: false });
});
await send('Page.enable');
await send('Runtime.enable');

const mock = createMockApi({ scenario: a.scenario });
if (a['signed-in'] || a.mock) {
  listeners.set('Fetch.requestPaused', async ({ requestId, request }) => {
    const { status, body } = mock.handle(request);
    await send('Fetch.fulfillRequest', {
      requestId,
      responseCode: status,
      responseHeaders: [
        { name: 'Content-Type', value: 'application/json; charset=utf-8' },
        { name: 'Access-Control-Allow-Origin', value: '*' },
      ],
      body: Buffer.from(JSON.stringify(body)).toString('base64'),
    });
  });
  await send('Fetch.enable', { patterns: [{ urlPattern: '*://dev-api.meetifyy.app/*' }, { urlPattern: '*://localhost:4000/*' }, { urlPattern: '*://*.supabase.co/*' }] });
}

const origin = new URL(a.url).origin;
if (a.native) {
  const headers = JSON.parse(
    execFileSync(process.execPath, [join(here, 'plugin_headers.mjs'), a.frontend], { encoding: 'utf8' }),
  );
  const source = buildNativeShim({
    frontend: a.frontend,
    headers,
    insets: { top: insetTop, bottom: insetBottom },
    signedIn: a['signed-in'],
    offline: a.scenario === 'offline',
  });
  await send('Page.addScriptToEvaluateOnNewDocument', { source });
}

// Theme first (the bundle reads it from localStorage on boot), then the route.
await send('Page.navigate', { url: `${origin}/__blank__` });
await sleep(800);
await send('Runtime.evaluate', {
  expression: `localStorage.clear(); sessionStorage.clear(); localStorage.setItem('theme', '${a.theme}'); localStorage.setItem('theme_preference_set', 'true');${a['signed-in'] ? " localStorage.setItem('loggedIn', 'true');" : ''}${
    a.session ? ` for (const [k, v] of Object.entries(${a.session})) sessionStorage.setItem(k, typeof v === 'string' ? v : JSON.stringify(v));` : ''
  }`,
});
await send('Page.navigate', { url: a.url });
await sleep(Number(a.wait));
if (!a.native) {
  await send('Runtime.evaluate', {
    expression: `document.documentElement.style.setProperty('--status-bar-inset','${insetTop}px');document.documentElement.style.setProperty('--navigation-bar-inset','${insetBottom}px');`,
  });
}
if (a.eval) {
  await send('Runtime.evaluate', { expression: a.eval, awaitPromise: true });
}
await sleep(900);

const shot = await send('Page.captureScreenshot', { format: 'png' });
writeFileSync(`${a.out}.png`, Buffer.from(shot.result.data, 'base64'));
const expr = `(() => {
  const props = ['display','position','font-family','font-size','font-weight','line-height','letter-spacing','color','background-color','background-image','border-top','border-bottom','border-left','border-right','border-radius','padding','margin','box-shadow','opacity','transform','text-align','gap','backdrop-filter','object-fit','object-position','z-index','overflow','width','height'];
  const root = document.querySelector(${JSON.stringify(a.root)});
  const out = [];
  const walk = (el, depth) => {
    const r = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    if (cs.display !== 'none' && r.width > 0 && r.height > 0) {
      const o = { d: depth, tag: el.tagName.toLowerCase(), cls: (el.className && el.className.baseVal === undefined ? el.className : '').toString().replace(/_[A-Za-z0-9]{5,}/g, ''), aria: el.getAttribute('aria-label') || '', text: el.children.length === 0 ? (el.textContent || '').trim().slice(0, 60) : '', rect: [r.x, r.y, r.width, r.height].map((v) => Math.round(v * 100) / 100) };
      const st = {}; for (const p of props) { const v = cs.getPropertyValue(p); if (v && !['none','normal','auto','0px','static','visible','rgba(0, 0, 0, 0)','start'].includes(v)) st[p] = v; }
      o.style = st; out.push(o);
    }
    for (const c of el.children) walk(c, depth + 1);
  };
  if (root) walk(root, 0);
  return JSON.stringify({ url: location.pathname, theme: document.documentElement.getAttribute('data-theme'), vw: innerWidth, vh: innerHeight, native: (window.__nativeCalls || []).length, nodes: out });
})()`;
const res = await send('Runtime.evaluate', { expression: expr, returnByValue: true });
const value = res.result.result.value;
writeFileSync(`${a.out}.json`, value);
const parsed = JSON.parse(value);
console.log(`captured ${a.out}: ${parsed.url}, ${parsed.nodes.length} nodes, theme ${parsed.theme}, ${parsed.native} native calls`);
if (a['log-requests']) console.log(mock.requests.join('\n'));
await send('Target.closeTarget', { targetId: list.id });
ws.close();
process.exit(0);
