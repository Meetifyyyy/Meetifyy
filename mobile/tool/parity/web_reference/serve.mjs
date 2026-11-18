// Serves a built SPA directory on 127.0.0.1:<port>, falling back to index.html.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
const [given, port = '5179'] = process.argv.slice(2);
// Absolute, so the containment check below compares like with like.
const dir = path.resolve(given);
const types = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.svg': 'image/svg+xml', '.png': 'image/png', '.webp': 'image/webp', '.woff2': 'font/woff2', '.woff': 'font/woff', '.ico': 'image/x-icon', '.webmanifest': 'application/manifest+json' };
http.createServer((req, res) => {
  const clean = decodeURIComponent(new URL(req.url, 'http://x').pathname);
  let file = path.join(dir, clean);
  if (!file.startsWith(dir + path.sep) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) file = path.join(dir, 'index.html');
  res.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream' });
  fs.createReadStream(file).pipe(res);
}).listen(Number(port), '127.0.0.1', () => console.log('serving', dir, 'on', port));
