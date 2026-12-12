// Development only: serves the web preview build and relays its network
// requests, which browsers would otherwise block (CORS, forbidden headers).
//   flutter build web --dart-define=INK_DEV_PROXY=http://localhost:8787
//   node tools/devproxy.mjs
// Listens on 127.0.0.1 only.
import http from 'node:http';
import { readFile } from 'node:fs/promises';
import { extname, join, normalize, resolve } from 'node:path';

const PORT = Number(process.env.PORT || 8787);
const ROOT = resolve(process.argv[2] || 'build/web');
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.json': 'application/json', '.wasm': 'application/wasm', '.png': 'image/png', '.ttf': 'font/ttf', '.otf': 'font/otf', '.css': 'text/css', '.ico': 'image/x-icon', '.svg': 'image/svg+xml' };
const DROP = new Set(['connection', 'accept-encoding', 'content-length', 'host']);

async function relay({ url, method = 'GET', headers = {}, body }) {
  const h = Object.fromEntries(Object.entries(headers).filter(([k]) => !DROP.has(k.toLowerCase())));
  const res = await fetch(url, { method, headers: h, body: body ? Buffer.from(body, 'base64') : undefined, redirect: 'follow' });
  return { res, buf: Buffer.from(await res.arrayBuffer()) };
}

http.createServer(async (req, res) => {
  const u = new URL(req.url, `http://${req.headers.host}`);
  // Allow a `flutter run -d web-server` debug session on another localhost port to use the relay.
  const origin = req.headers.origin || '';
  if (/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin)) {
    res.setHeader('access-control-allow-origin', origin);
    res.setHeader('access-control-allow-headers', 'content-type');
  }
  if (req.method === 'OPTIONS') { res.writeHead(204); res.end(); return; }
  try {
    if (u.pathname === '/fetch' && req.method === 'POST') {
      let raw = '';
      for await (const c of req) raw += c;
      try {
        const { res: r, buf } = await relay(JSON.parse(raw));
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ status: r.status, statusText: r.statusText, url: r.url, headers: Object.fromEntries(r.headers), body: buf.toString('base64') }));
      } catch (e) {
        res.writeHead(200, { 'content-type': 'application/json' });
        res.end(JSON.stringify({ error: String(e.cause?.message || e.message) }));
      }
      return;
    }
    if (u.pathname === '/img') {
      const headers = u.searchParams.get('h') ? JSON.parse(Buffer.from(u.searchParams.get('h'), 'base64url').toString()) : {};
      const { res: r, buf } = await relay({ url: u.searchParams.get('u'), headers });
      res.writeHead(r.status, { 'content-type': r.headers.get('content-type') || 'application/octet-stream', 'cache-control': 'max-age=3600' });
      res.end(buf);
      return;
    }
    let path = normalize(join(ROOT, decodeURIComponent(u.pathname)));
    if (!path.startsWith(ROOT)) { res.writeHead(403); res.end(); return; }
    if (u.pathname === '/' || !extname(path)) path = join(ROOT, 'index.html');
    const data = await readFile(path);
    res.writeHead(200, { 'content-type': TYPES[extname(path)] || 'application/octet-stream' });
    res.end(data);
  } catch (e) {
    res.writeHead(e.code === 'ENOENT' ? 404 : 502);
    res.end(String(e.message));
  }
}).listen(PORT, '127.0.0.1', () => console.log(`devproxy: http://localhost:${PORT} serving ${ROOT}`));
