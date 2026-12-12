// Web APIs that LNReader plugins expect but QuickJS does not provide.
// Everything here is pure JS; network and timers go through the host bridge.
import 'core-js/actual/url';
import 'core-js/actual/url-search-params';
import 'core-js/actual/structured-clone';

const g = globalThis;

// ---------- console ----------
// Plugins get this console as a scoped variable; the global console is left alone.
const fmt = v => {
  if (typeof v === 'string') return v;
  if (v instanceof Error) return `${v.name}: ${v.message}`;
  try { return JSON.stringify(v); } catch (_) { return String(v); }
};
const send = level => (...args) => {
  try { g.__inkHost('log', JSON.stringify({ level, msg: args.map(fmt).join(' ') })); } catch (_) {}
};
export const inkConsole = { log: send('log'), info: send('info'), warn: send('warn'), error: send('error'), debug: send('debug') };
if (!g.console) g.console = inkConsole;

// ---------- base64 ----------
const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
g.btoa = g.btoa || function (input) {
  const str = String(input);
  let out = '';
  for (let i = 0; i < str.length; i += 3) {
    const a = str.charCodeAt(i), b = str.charCodeAt(i + 1), c = str.charCodeAt(i + 2);
    if (a > 255 || b > 255 || c > 255) throw new Error('btoa: character out of range');
    const n = (a << 16) | ((b || 0) << 8) | (c || 0);
    out += B64[(n >> 18) & 63] + B64[(n >> 12) & 63] +
      (i + 1 < str.length ? B64[(n >> 6) & 63] : '=') +
      (i + 2 < str.length ? B64[n & 63] : '=');
  }
  return out;
};
g.atob = g.atob || function (input) {
  const str = String(input).replace(/[\s=]+/g, '').replace(/-/g, '+').replace(/_/g, '/');
  let out = '';
  let buf = 0, bits = 0;
  for (let i = 0; i < str.length; i++) {
    const v = B64.indexOf(str[i]);
    if (v < 0) throw new Error('atob: invalid character');
    buf = (buf << 6) | v; bits += 6;
    if (bits >= 8) { bits -= 8; out += String.fromCharCode((buf >> bits) & 255); }
  }
  return out;
};

export function bytesToBase64(bytes) {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
  return g.btoa(s);
}
export function base64ToBytes(b64) {
  const s = g.atob(b64);
  const out = new Uint8Array(s.length);
  for (let i = 0; i < s.length; i++) out[i] = s.charCodeAt(i);
  return out;
}

// ---------- TextEncoder / TextDecoder (UTF-8 only; other charsets are decoded by the host) ----------
if (!g.TextEncoder) {
  g.TextEncoder = class TextEncoder {
    get encoding() { return 'utf-8'; }
    encode(str = '') {
      const out = [];
      for (const ch of String(str)) {
        let c = ch.codePointAt(0);
        if (c < 0x80) out.push(c);
        else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 63));
        else if (c < 0x10000) out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
        else out.push(0xf0 | (c >> 18), 0x80 | ((c >> 12) & 63), 0x80 | ((c >> 6) & 63), 0x80 | (c & 63));
      }
      return new Uint8Array(out);
    }
  };
}
if (!g.TextDecoder) {
  g.TextDecoder = class TextDecoder {
    constructor(label = 'utf-8') { this.encoding = String(label).toLowerCase(); }
    decode(input) {
      if (!input) return '';
      const b = input instanceof Uint8Array ? input : new Uint8Array(input.buffer || input);
      let out = '', i = 0;
      while (i < b.length) {
        const c = b[i++];
        let cp;
        if (c < 0x80) cp = c;
        else if (c < 0xe0) cp = ((c & 31) << 6) | (b[i++] & 63);
        else if (c < 0xf0) cp = ((c & 15) << 12) | ((b[i++] & 63) << 6) | (b[i++] & 63);
        else cp = ((c & 7) << 18) | ((b[i++] & 63) << 12) | ((b[i++] & 63) << 6) | (b[i++] & 63);
        out += String.fromCodePoint(cp);
      }
      return out;
    }
  };
}

// ---------- timers ----------
// Scoped to plugin code (never installed globally: in a browser that would hijack the host's own timers).
const timers = new Map();
let timerSeq = 0;
export function inkSetTimeout(fn, ms = 0, ...args) {
  const id = ++timerSeq;
  timers.set(id, () => fn(...args));
  g.__inkHost('timer', JSON.stringify({ id, ms: Number(ms) || 0 }));
  return id;
}
export function inkClearTimeout(id) { timers.delete(id); }
export function fireTimer(id) {
  const fn = timers.get(id);
  timers.delete(id);
  if (fn) fn();
}
if (!g.setTimeout) { g.setTimeout = inkSetTimeout; g.clearTimeout = inkClearTimeout; }

// ---------- Headers ----------
class Headers {
  constructor(init) {
    this._m = new Map();
    if (!init) return;
    if (init instanceof Headers) init.forEach((v, k) => this.set(k, v));
    else if (Array.isArray(init)) init.forEach(([k, v]) => this.append(k, v));
    else Object.keys(init).forEach(k => this.set(k, init[k]));
  }
  append(k, v) { k = String(k).toLowerCase(); const p = this._m.get(k); this._m.set(k, p ? `${p}, ${v}` : String(v)); }
  set(k, v) { this._m.set(String(k).toLowerCase(), String(v)); }
  get(k) { const v = this._m.get(String(k).toLowerCase()); return v === undefined ? null : v; }
  has(k) { return this._m.has(String(k).toLowerCase()); }
  delete(k) { this._m.delete(String(k).toLowerCase()); }
  forEach(cb) { this._m.forEach((v, k) => cb(v, k, this)); }
  entries() { return this._m.entries(); }
  keys() { return this._m.keys(); }
  values() { return this._m.values(); }
  [Symbol.iterator]() { return this._m.entries(); }
  toObject() { const o = {}; this._m.forEach((v, k) => { o[k] = v; }); return o; }
}
g.Headers = g.Headers || Headers;

// ---------- FormData ----------
class FormData {
  constructor() { this._e = []; }
  append(k, v) { this._e.push([String(k), String(v)]); }
  set(k, v) { this.delete(k); this.append(k, v); }
  get(k) { const e = this._e.find(x => x[0] === k); return e ? e[1] : null; }
  getAll(k) { return this._e.filter(x => x[0] === k).map(x => x[1]); }
  has(k) { return this._e.some(x => x[0] === k); }
  delete(k) { this._e = this._e.filter(x => x[0] !== k); }
  entries() { return this._e[Symbol.iterator](); }
  [Symbol.iterator]() { return this._e[Symbol.iterator](); }
  toString() { return '[object FormData]'; }
}
g.FormData = g.FormData || FormData;

// ---------- AbortController (no-op; the host owns request timeouts) ----------
g.AbortController = g.AbortController || class AbortController {
  constructor() { this.signal = { aborted: false, addEventListener() {}, removeEventListener() {} }; }
  abort() { this.signal.aborted = true; }
};

// ---------- Response ----------
class Response {
  constructor(raw) {
    this._raw = raw;
    this.status = raw.status;
    this.statusText = raw.statusText || '';
    this.ok = raw.status >= 200 && raw.status < 300;
    this.url = raw.url || '';
    this.redirected = !!raw.redirected;
    this.headers = new g.Headers(raw.headers || {});
    this.bodyUsed = false;
  }
  async text() { this.bodyUsed = true; return this._raw.text ?? ''; }
  async json() { return JSON.parse(await this.text()); }
  async arrayBuffer() {
    this.bodyUsed = true;
    if (this._raw.b64 != null) return base64ToBytes(this._raw.b64).buffer;
    return new g.TextEncoder().encode(this._raw.text ?? '').buffer;
  }
  async blob() {
    // Plugins only read blobs back as text/base64, so a thin wrapper is enough.
    const buf = await this.arrayBuffer();
    return { size: buf.byteLength, type: this.headers.get('content-type') || '', arrayBuffer: async () => buf, text: async () => this._raw.text ?? '' };
  }
  clone() { return new Response(this._raw); }
}
g.Response = g.Response || Response;
export { Response, Headers, FormData };
