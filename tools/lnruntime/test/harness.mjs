// Runs real LNReader plugins through dist/ln_runtime.js inside QuickJS (WASM build),
// using the same host contract the Flutter app implements. Usage:
//   node test/harness.mjs [pluginId ...]
import { getQuickJS } from 'quickjs-emscripten';
import { readFileSync } from 'node:fs';

const INDEX = 'https://raw.githubusercontent.com/LNReader/lnreader-plugins/plugins/v3.0.0/.dist/plugins.min.json';
const wanted = process.argv.slice(2).length ? process.argv.slice(2) : ['royalroad', 'novelbin', 'scribblehub'];

const QuickJS = await getQuickJS();
const rt = QuickJS.newRuntime();
rt.setMemoryLimit(256 * 1024 * 1024);
rt.setMaxStackSize(4 * 1024 * 1024);
const vm = rt.newContext();

const calls = new Map();
let inflight = 0;

function evalJs(code) {
  const r = vm.evalCode(code);
  if (r.error) { const e = vm.dump(r.error); r.error.dispose(); throw new Error(JSON.stringify(e)); }
  const v = vm.dump(r.value); r.value.dispose();
  pump();
  return v;
}
function pump() {
  const r = rt.executePendingJobs();
  if (r.error) { console.error('job error', vm.dump(r.error)); r.error.dispose(); }
}

async function doFetch(req) {
  inflight++;
  try {
    const init = { method: req.method, headers: req.headers, redirect: 'follow' };
    if (req.body) {
      if (req.body.type === 'text') init.body = req.body.value;
      else if (req.body.type === 'form') { const f = new FormData(); req.body.entries.forEach(([k, v]) => f.append(k, v)); init.body = f; }
      else if (req.body.type === 'bytes') init.body = Buffer.from(req.body.b64, 'base64');
    }
    delete init.headers['Connection']; delete init.headers['Accept-Encoding'];
    const res = await fetch(req.url, init);
    const buf = Buffer.from(await res.arrayBuffer());
    const ct = res.headers.get('content-type') || '';
    const charset = req.encoding || (ct.match(/charset=([^;]+)/i) || [])[1] || 'utf-8';
    let text;
    try { text = new TextDecoder(charset.trim()).decode(buf); } catch { text = buf.toString('utf8'); }
    const textual = /text|json|xml|javascript|html/i.test(ct) || !ct;
    if (process.env.DEBUG) console.log(`  [fetch] ${req.method} ${res.status} ${req.url.slice(0,110)}`);
    return { status: res.status, statusText: res.statusText, url: res.url, redirected: res.redirected, headers: Object.fromEntries(res.headers), text, b64: textual ? null : buf.toString('base64') };
  } catch (e) {
    return { error: String(e.message || e) };
  } finally { inflight--; }
}

const hostFn = vm.newFunction('__inkHost', (chH, pH) => {
  const ch = vm.getString(chH), p = JSON.parse(vm.getString(pH));
  switch (ch) {
    case 'fetch':
      doFetch(p).then(resp => evalJs(`__ink.onFetch(${p.id}, ${JSON.stringify(JSON.stringify(resp))})`));
      break;
    case 'timer':
      setTimeout(() => evalJs(`__ink.onTimer(${p.id})`), p.ms);
      break;
    case 'done': {
      const c = calls.get(p.callId); calls.delete(p.callId);
      p.ok ? c.resolve(p.value) : c.reject(Object.assign(new Error(p.error.message), p.error));
      break;
    }
    case 'log': console.log(`  [plugin ${p.level}] ${p.msg}`); break;
    case 'storage': break;
  }
  return vm.newString('');
});
vm.setProp(vm.global, '__inkHost', hostFn);
hostFn.dispose();

evalJs(readFileSync(new URL('../dist/ln_runtime.js', import.meta.url), 'utf8'));
console.log('runtime', evalJs('__ink.version'));

let callSeq = 0;
function call(pluginId, method, ...args) {
  const id = ++callSeq;
  return new Promise((resolve, reject) => {
    calls.set(id, { resolve, reject });
    evalJs(`__ink.call(${id}, ${JSON.stringify(pluginId)}, ${JSON.stringify(method)}, ${JSON.stringify(JSON.stringify(args))})`);
  });
}

const index = await (await fetch(INDEX)).json();
console.log(`index: ${index.length} plugins`);
let failures = 0;
for (const id of wanted) {
  const item = index.find(p => p.id === id);
  if (!item) { console.log(`!! ${id} not in index`); failures++; continue; }
  console.log(`\n== ${item.name} (${item.id} v${item.version})`);
  try {
    const code = await (await fetch(item.url)).text();
    const info = JSON.parse(evalJs(`__ink.load(${JSON.stringify(id)}, ${JSON.stringify(code)}, null)`));
    console.log(`  loaded: site=${info.site} filters=${info.filters ? Object.keys(info.filters).length : 0} parsePage=${info.capabilities.parsePage}`);
    const popular = await call(id, 'popularNovels', 1, { showLatestNovels: false });
    console.log(`  popular: ${popular.length} novels, first="${popular[0]?.name}"`);
    const search = await call(id, 'searchNovels', 'sword', 1);
    console.log(`  search "sword": ${search.length} results`);
    const novel = await call(id, 'parseNovel', popular[0].path);
    console.log(`  novel: "${novel.name}" status=${novel.status} chapters=${novel.chapters?.length} totalPages=${novel.totalPages ?? '-'}`);
    let chapters = novel.chapters || [];
    if (!chapters.length && info.capabilities.parsePage) chapters = (await call(id, 'parsePage', popular[0].path, '1')).chapters;
    const html = await call(id, 'parseChapter', chapters[0].path);
    const text = html.replace(/<[^>]+>/g, ' ').replace(/\s+/g, ' ').trim();
    console.log(`  chapter "${chapters[0].name}": ${text.length} chars of text`);
    if (text.length < 200) throw new Error('chapter text suspiciously short');
    console.log('  OK');
  } catch (e) {
    failures++;
    console.log(`  FAIL: ${e.message}`);
  }
}
while (inflight) await new Promise(r => setTimeout(r, 50));
vm.dispose(); rt.dispose();
console.log(failures ? `\n${failures} plugin(s) failed` : '\nall plugins passed');
process.exit(failures ? 1 : 0);
