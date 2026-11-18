// Usage: node capture.mjs <url> <out-prefix> <theme: light|dark> [selector-root] [statusInset,navInset]
// Loads the page in an already-running headless Chrome (CDP on :9333) emulating
// the I2208 viewport, then writes <out>.png and <out>.json (boxes + computed styles).
const [url, out, theme = 'light', rootSel = 'body', insets = ''] = process.argv.slice(2);
const list = await (await fetch('http://127.0.0.1:9333/json/new?about:blank', { method: 'PUT' })).json();
const ws = new WebSocket(list.webSocketDebuggerUrl);
await new Promise((r) => ws.addEventListener('open', r, { once: true }));
let id = 0; const pending = new Map();
ws.addEventListener('message', (e) => { const m = JSON.parse(e.data); if (m.id && pending.has(m.id)) { pending.get(m.id)(m); pending.delete(m.id); } });
const send = (method, params = {}) => new Promise((r) => { const i = ++id; pending.set(i, r); ws.send(JSON.stringify({ id: i, method, params })); });
await send('Emulation.setDeviceMetricsOverride', { width: 393, height: 876, deviceScaleFactor: 2.75, mobile: true });
await send('Emulation.setTouchEmulationEnabled', { enabled: true });
await send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: theme }] });
await send('Page.enable'); await send('Runtime.enable');
const origin = new URL(url).origin;
await send('Page.navigate', { url: origin + '/' });
await new Promise((r) => setTimeout(r, 1500));
await send('Runtime.evaluate', { expression: `localStorage.setItem('theme', '${theme}'); localStorage.setItem('theme_preference_set', 'true');` });
await send('Page.navigate', { url });
await new Promise((r) => setTimeout(r, 2500));
if (insets) {
  const [top, bottom] = insets.split(',');
  await send('Runtime.evaluate', { expression: `document.documentElement.style.setProperty('--status-bar-inset','${top}px');document.documentElement.style.setProperty('--navigation-bar-inset','${bottom}px');` });
}
await new Promise((r) => setTimeout(r, 1500));
const shot = await send('Page.captureScreenshot', { format: 'png' });
(await import('node:fs')).writeFileSync(out + '.png', Buffer.from(shot.result.data, 'base64'));
const expr = `(() => {
  const props = ['display','position','font-family','font-size','font-weight','line-height','letter-spacing','color','background-color','background-image','border-top','border-bottom','border-left','border-radius','padding','margin','box-shadow','opacity','transform','text-align','gap','backdrop-filter','object-fit','object-position','z-index','overflow'];
  const root = document.querySelector(${JSON.stringify(rootSel)});
  const out = [];
  const walk = (el, depth) => {
    const r = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    if (cs.display !== 'none' && r.width > 0 && r.height > 0) {
      const o = { d: depth, tag: el.tagName.toLowerCase(), cls: (el.className && el.className.baseVal === undefined ? el.className : '').toString().replace(/_[A-Za-z0-9]{5,}/g, ''), text: el.children.length === 0 ? (el.textContent || '').trim().slice(0, 60) : '', rect: [r.x, r.y, r.width, r.height].map((v) => Math.round(v * 100) / 100) };
      const st = {}; for (const p of props) { const v = cs.getPropertyValue(p); if (v && !['none','normal','auto','0px','static','visible','rgba(0, 0, 0, 0)','start'].includes(v)) st[p] = v; }
      o.style = st; out.push(o);
    }
    for (const c of el.children) walk(c, depth + 1);
  };
  if (root) walk(root, 0);
  return JSON.stringify({ theme: document.documentElement.getAttribute('data-theme'), vw: innerWidth, vh: innerHeight, nodes: out });
})()`;
const res = await send('Runtime.evaluate', { expression: expr, returnByValue: true });
(await import('node:fs')).writeFileSync(out + '.json', res.result.result.value);
console.log('captured', out, JSON.parse(res.result.result.value).nodes.length, 'nodes, theme', JSON.parse(res.result.result.value).theme);
ws.close(); process.exit(0);
