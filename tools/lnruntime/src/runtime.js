// Ink LNReader plugin host.
//
// Runs unmodified LNReader plugins (https://github.com/LNReader/lnreader-plugins)
// inside an embedded QuickJS engine. The embedding app supplies one synchronous
// function, globalThis.__inkHost(channel, json) -> string, and calls back into
// globalThis.__ink.* when async work (fetch, timers) completes.
//
// Host channels (JS -> host):
//   fetch   {id, url, method, headers, body, encoding}  host later calls __ink.onFetch(id, json)
//   timer   {id, ms}                                    host later calls __ink.onTimer(id)
//   done    {callId, ok, value | error}                 result of __ink.call()
//   storage {op:'set'|'delete'|'clear', plugin, key, value}
//   log     {level, msg}
import { Response, bytesToBase64, fireTimer, inkSetTimeout, inkClearTimeout, inkConsole } from './polyfills.js';
import { load } from 'cheerio';
import { Parser } from 'htmlparser2';
import dayjs from 'dayjs';
// urlencode: UTF-8 only (the npm package pulls in iconv-lite, which needs Node built-ins).
const encode = (s, charset) => { if (charset && !/^utf-?8$/i.test(charset)) console.warn('urlencode: charset ' + charset + ' treated as utf-8'); return encodeURIComponent(String(s)); };
const decode = s => decodeURIComponent(String(s).replace(/\+/g, ' '));
import { gcm } from '@noble/ciphers/aes.js';
import { utf8ToBytes, bytesToUtf8 } from '@noble/ciphers/utils.js';

const g = globalThis;
const host = (channel, payload) => g.__inkHost(channel, JSON.stringify(payload));

// ---------------------------------------------------------------- constants
const NovelStatus = {
  Unknown: 'Unknown', Ongoing: 'Ongoing', Completed: 'Completed', Licensed: 'Licensed',
  PublishingFinished: 'Publishing Finished', Cancelled: 'Cancelled', OnHiatus: 'On Hiatus',
  STUB: 'STUB', Inactive: 'Inactive',
};
const FilterTypes = {
  TextInput: 'Text', Picker: 'Picker', CheckboxGroup: 'Checkbox', Switch: 'Switch',
  ExcludableCheckboxGroup: 'XCheckbox', MultiText: 'MultiText',
};
const PluginError = {
  Captcha: 'Captcha error, please open in webview',
  Cloudflare: 'Cloudflare is blocking requests. Try again later.',
  RateLimited: 'Too many requests (429). Please try again later.',
  NotFound: 'Content not found (404), it may have been removed from this source.',
  NovelNotFound: 'Novel not found (404), it may have been removed from this source.',
  ChapterNotFound: 'Chapter not found (404), it may have been removed from this source.',
  AuthRequired: 'Authentication required. Please log in via WebView.',
  EmptyContent: 'No readable content was found.',
  InvalidResponse: 'Invalid response from source.',
  NetworkError: 'Could not reach site, please try to open in webview.',
};
const defaultCover =
  'https://github.com/lnreader/lnreader-plugins/blob/master/public/static/coverNotAvailable.webp?raw=true';
const DEFAULT_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
let userAgent = DEFAULT_UA;

// ---------------------------------------------------------------- errors
const STATUS_TO_CODE = { 401: PluginError.AuthRequired, 403: PluginError.Cloudflare, 404: PluginError.NotFound, 429: PluginError.RateLimited, 503: PluginError.Cloudflare };
const CHALLENGE_TITLES = ['bot verification', 'you are being redirected...', 'un instant...', 'one moment...', 'just a moment...', 'redirecting...', 'attention required! | cloudflare'];
const hostBase = url => {
  const m = String(url).match(/^https?:\/\/([^/?#]+)/i);
  const h = (m ? m[1] : '').toLowerCase().replace(/^www\./, '');
  const p = h.split('.');
  if (p.length > 1) p.pop();
  return p.join('.');
};
function createPluginError(code, o = {}) {
  const e = new Error(o.message || code);
  e.name = 'PluginError'; e.code = code;
  if (o.status !== undefined) e.status = o.status;
  if (o.url) e.url = o.url;
  return e;
}
function httpError(status, message, url) {
  const code = STATUS_TO_CODE[status] ?? PluginError.NetworkError;
  const fallback = code === PluginError.NetworkError && status ? `Could not reach site (${status}), please try to open in webview.` : code;
  return createPluginError(code, { status, message: message || fallback, url });
}
function checkResponse(res, o = {}) {
  if (res.ok || (o.search && res.status === 404)) return res;
  if (res.status === 404 && o.notFoundCode) throw createPluginError(o.notFoundCode, { status: 404, message: o.message, url: res.url || undefined });
  throw httpError(res.status, o.message, res.url || undefined);
}
function isChallengeHtml(html, reqUrl, resUrl) {
  if (reqUrl && resUrl) {
    const a = hostBase(reqUrl), b = hostBase(resUrl);
    if (a && b && a !== b) return true;
  }
  const t = String(html).match(/<title[^>]*>([^<]*)<\/title>/i);
  const title = t ? t[1].trim().toLowerCase() : '';
  return !!title && (CHALLENGE_TITLES.includes(title) || /\bcloudflare\b/i.test(title));
}
function assertNoChallenge(html, reqUrl, resUrl) {
  if (isChallengeHtml(html, reqUrl, resUrl)) throw createPluginError(PluginError.Cloudflare, { url: resUrl || reqUrl });
}
const isPluginError = e => !!e && e.name === 'PluginError' && Object.values(PluginError).includes(e.code);

// ---------------------------------------------------------------- fetch bridge
const pendingFetch = new Map();
let fetchSeq = 0;

function serializeBody(body, headers) {
  if (body == null) return null;
  if (typeof body === 'string') return { type: 'text', value: body };
  if (body instanceof g.FormData) return { type: 'form', entries: Array.from(body) };
  if (body instanceof g.URLSearchParams) {
    if (!Object.keys(headers).some(k => k.toLowerCase() === 'content-type')) headers['Content-Type'] = 'application/x-www-form-urlencoded;charset=UTF-8';
    return { type: 'text', value: body.toString() };
  }
  if (body instanceof Uint8Array) return { type: 'bytes', b64: bytesToBase64(body) };
  if (body instanceof ArrayBuffer) return { type: 'bytes', b64: bytesToBase64(new Uint8Array(body)) };
  return { type: 'text', value: String(body) };
}

function rawFetch(input, init = {}, encoding) {
  const url = typeof input === 'string' ? input : (input && (input.href || input.url)) || String(input);
  let headers = init.headers || {};
  headers = headers instanceof g.Headers ? headers.toObject() : { ...headers };
  const body = serializeBody(init.body, headers);
  const id = ++fetchSeq;
  return new Promise((resolve, reject) => {
    pendingFetch.set(id, { resolve, reject });
    host('fetch', { id, url, method: (init.method || 'GET').toUpperCase(), headers, body, encoding: encoding || null });
  });
}
// Plugins see this as `fetch`; the host's global fetch (if any) is untouched.
const pluginFetch = (input, init) => rawFetch(input, init);

function makeInit(init) {
  const defaults = {
    'Connection': 'keep-alive', 'Accept': '*/*', 'Accept-Language': '*', 'Sec-Fetch-Mode': 'cors',
    'Accept-Encoding': 'gzip, deflate', 'Cache-Control': 'max-age=0', 'User-Agent': userAgent,
  };
  if (init && init.headers) {
    if (init.headers instanceof g.Headers) {
      if (!init.headers.get('User-Agent')) init.headers.set('User-Agent', userAgent);
    } else init = { ...init, headers: { ...defaults, ...init.headers } };
  } else init = { ...(init || {}), headers: defaults };
  return init;
}
const fetchApi = (url, init) => rawFetch(url, makeInit(init));
async function fetchText(url, init, encoding) {
  try {
    const res = await rawFetch(url, makeInit(init), encoding);
    if (!res.ok) return '';
    return await res.text();
  } catch (_) { return ''; }
}
async function fetchProto() { throw new Error('fetchProto is not supported by Ink yet'); }
async function fetchViaWebview(url, init) {
  // No hidden webview on desktop yet: fall back to a plain request.
  return fetchApi(url, init);
}

// ---------------------------------------------------------------- storage
const storageData = {}; // pluginId -> { key: StoredItem }
class Storage {
  constructor(id) { this.id = id; storageData[id] = storageData[id] || {}; }
  set(key, value, expires) {
    const item = { created: new Date().toISOString(), value, expires: expires instanceof Date ? expires.getTime() : expires };
    storageData[this.id][key] = item;
    host('storage', { op: 'set', plugin: this.id, key, value: item });
  }
  get(key, raw) {
    const item = storageData[this.id][key];
    if (!item) return undefined;
    if (item.expires && Date.now() > item.expires) { this.delete(key); return undefined; }
    return raw ? item : item.value;
  }
  delete(key) { delete storageData[this.id][key]; host('storage', { op: 'delete', plugin: this.id, key }); }
  clearAll() { storageData[this.id] = {}; host('storage', { op: 'clear', plugin: this.id }); }
  getAllKeys() { return Object.keys(storageData[this.id]); }
}
class WebStorage { constructor(id, k) { this.id = id; this.k = k; } get() { return storageData[this.id]?.[this.k]?.value; } }

// ---------------------------------------------------------------- modules
const packages = {
  'htmlparser2': { Parser },
  'cheerio': { load },
  'dayjs': dayjs,
  'urlencode': { encode, decode },
  '@libs/novelStatus': { NovelStatus },
  '@libs/pluginError': { PluginError, createPluginError, httpError, checkResponse, isChallengeHtml, assertNoChallenge, isPluginError },
  '@libs/isAbsoluteUrl': { isUrlAbsolute: url => !!url && (/^[a-z][a-z\d+\-.]*:/i.test(url) || url.startsWith('//')) },
  '@libs/filterInputs': { FilterTypes },
  '@libs/defaultCover': { defaultCover },
  '@libs/aes': { gcm },
  '@libs/utils': { utf8ToBytes, bytesToUtf8 },
};

// ---------------------------------------------------------------- plugin registry
const plugins = {};

function toPlain(v) { return v === undefined ? null : JSON.parse(JSON.stringify(v)); }

function describe(p) {
  return toPlain({
    id: p.id, name: p.name, icon: p.icon, site: p.site, version: p.version,
    filters: p.filters || null, pluginSettings: p.pluginSettings || null,
    imageRequestInit: p.imageRequestInit || null, webStorageUtilized: !!p.webStorageUtilized,
    customJS: p.customJS || null, customCSS: p.customCSS || null,
    capabilities: {
      parsePage: typeof p.parsePage === 'function',
      resolveUrl: typeof p.resolveUrl === 'function',
      latest: true,
    },
  });
}

const api = {
  version: '0.1.0',
  setUserAgent(ua) { userAgent = ua || DEFAULT_UA; },
  /** Load plugin source. `stored` is the plugin's persisted storage map. Returns JSON description. */
  load(pluginId, code, storedJson) {
    storageData[pluginId] = storedJson ? JSON.parse(storedJson) : {};
    const req = name => {
      if (name === '@libs/storage') return { storage: new Storage(pluginId), localStorage: new WebStorage(pluginId, '_LocalStorage'), sessionStorage: new WebStorage(pluginId, '_SessionStorage') };
      if (name === '@libs/fetch') return { fetchApi, fetchText, fetchProto, fetchViaWebview };
      if (name in packages) return packages[name];
      throw new Error(`Ink: plugin requires unknown module "${name}"`);
    };
    const factory = new Function('require', 'module', `const exports = module.exports = {};\n${code}\n;return exports.default;`);
    const plugin = factory(req, {});
    if (!plugin || !plugin.id) throw new Error('Plugin did not export a default instance');
    const ri = plugin.imageRequestInit || (plugin.imageRequestInit = {});
    ri.headers = ri.headers || {};
    if (!Object.keys(ri.headers).some(h => h.toLowerCase() === 'user-agent')) ri.headers['User-Agent'] = userAgent;
    plugins[pluginId] = plugin;
    return JSON.stringify(describe(plugin));
  },
  unload(pluginId) { delete plugins[pluginId]; delete storageData[pluginId]; },
  /** Host-side write (plugin settings screen). Does not echo back on the storage channel. */
  setStorage(pluginId, key, itemJson) { (storageData[pluginId] = storageData[pluginId] || {})[key] = JSON.parse(itemJson); },
  /** Invoke a plugin method asynchronously. Result is reported on the "done" channel. */
  call(callId, pluginId, method, argsJson) {
    const p = plugins[pluginId];
    const finish = (ok, payload) => host('done', ok ? { callId, ok, value: toPlain(payload) } : { callId, ok, error: payload });
    if (!p) return finish(false, { message: `Plugin ${pluginId} is not loaded` });
    if (typeof p[method] !== 'function') return finish(false, { message: `Plugin ${pluginId} has no method ${method}` });
    let args = argsJson ? JSON.parse(argsJson) : [];
    if (method === 'popularNovels') {
      // LNReader passes the plugin's own filter definitions when the user hasn't changed them.
      const opts = args[1] || {};
      if (!opts.filters && p.filters) opts.filters = p.filters;
      args = [args[0], opts];
    }
    Promise.resolve()
      .then(() => p[method](...args))
      .then(v => finish(true, v))
      .catch(e => finish(false, { message: (e && e.message) || String(e), code: e && e.code, status: e && e.status, url: e && e.url, stack: e && e.stack }));
  },
  onFetch(id, json) {
    const p = pendingFetch.get(id);
    if (!p) return;
    pendingFetch.delete(id);
    const raw = JSON.parse(json);
    if (raw.error) p.reject(new TypeError(raw.error));
    else p.resolve(new Response(raw));
  },
  onTimer(id) { fireTimer(id); },
};

g.__ink = api;
