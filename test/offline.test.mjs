// SPDX-License-Identifier: AGPL-3.0-or-later
// The offline copy: the list of files, the keeper that makes the copy, and sw.js that answers from it, with a pretended browser.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import vm from 'node:vm'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { ROOT, paths, listing, NONE } from '../tools/site.mjs'
import { Keeper, Changed, core, size } from '../src/offline/keeper.js'
const text = f => fs.readFileSync(path.join(ROOT, f), 'utf8'), enc = new TextEncoder()

/** Cache storage of a browser, as far as it is used here. full: no more room */
class Caches {
  all = new Map(); full = false; broken = false
  async open(n) { if (this.broken) throw new Error('storage is broken'); if (!this.all.has(n)) this.all.set(n, new Map()); const m = this.all.get(n), url = q => typeof q === 'string' ? q : q.url, self = this
    return { async match(q) { const x = m.get(url(q)); return x && new Response(x.bytes, { headers: x.headers }) }, async put(q, r) { const bytes = new Uint8Array(await r.arrayBuffer()); if (self.full) throw new DOMException('full', 'QuotaExceededError'); m.set(url(q), { bytes, headers: [...r.headers] }) }, async delete(q) { return m.delete(url(q)) }, async keys() { return [...m.keys()].map(url => ({ url })) } } }
  async has(n) { return this.all.has(n) }
  async keys() { return [...this.all.keys()] }
  async delete(n) { return this.all.delete(n) }
  async match(q, { cacheName }) { if (this.broken) throw new Error('storage is broken'); return this.all.has(cacheName) ? (await this.open(cacheName)).match(q) : undefined }
}
/** A server with a site: { path: text } under an address. later: its large files */
class Server {
  asked = []; down = false; list = undefined
  constructor(base, files, later = ['compiler/big.gz']) { this.base = base; this.later = later; this.publish(files) }
  publish(files) { this.files = files; this.list = undefined; return this }
  get listing() { if (this.list !== undefined) return this.list; const l = {}; for (const [p, t] of Object.entries(this.files)) l[p] = [sha(t), enc.encode(t).length]; return { format: 1, version: sha(JSON.stringify(l)).slice(0, 12), files: l, later: this.later.filter(p => l[p]) } }
  fetch = async q => {
    const u = new URL(typeof q === 'string' ? q : q.url); this.asked.push(u.href); if (this.down) throw new TypeError('Failed to fetch')
    const p = decodeURIComponent(u.pathname.slice(new URL(this.base).pathname.length)) || 'index.html'
    if (p === 'files.json') { const l = this.listing; return l === null ? new Response('no', { status: 404 }) : new Response(typeof l === 'string' ? l : JSON.stringify(l)) }
    return this.files[p] === undefined ? new Response('no', { status: 404 }) : new Response(this.files[p], { headers: { 'content-type': 'text/x' } })
  }
}
const sha = t => createHash('sha256').update(t).digest('hex')
/** sw.js as the browser runs it. get(path) -> { text } from the copy or the server, or null if sw.js leaves the request alone */
function worker(base, caches, server) {
  const on = {}, w = { now: 1e6 }
  const start = () => { for (const k in on) delete on[k]; vm.runInNewContext(text('sw.js'), { registration: { scope: base }, caches, fetch: server.fetch, Response, URL, Object, JSON, Promise, Date: { now: () => w.now }, clients: { matchAll: async () => w.tabs || [], claim: async () => {} }, skipWaiting() {}, addEventListener: (n, f) => { on[n] = f } }) }; start()
  return Object.assign(w, {
    restart: start,
    async get(p, o = {}) { let r = null; const request = { method: 'GET', url: new URL(p, base).href, mode: p === '' ? 'navigate' : 'cors', ...o, headers: new Headers(o.headers) }; on.fetch({ request, respondWith: x => { r = x } }); if (!r) return null; r = await r; return r.type === 'error' ? 'error' : r.text() },
    open() { w.now += 60000; return w.get('') },
    async say(what) { let done, value; on.message({ data: { do: what }, ports: [{ postMessage: m => { value = m } }], waitUntil: p => { done = p } }); await done; return value?.value },
  })
}
const BASE = 'https://someone.github.io/ada-web-ide/', V1 = { 'index.html': 'page 1', 'src/a.js': 'a', 'src/b.js': 'b1', 'compiler/big.gz': 'big 1' }, V2 = { ...V1, 'index.html': 'page 2', 'src/b.js': 'b2', 'src/new.js': 'n', 'compiler/big.gz': 'big 2' }
async function setup(files = V1, base = BASE, caches = new Caches()) { const server = new Server(base, files), keeper = new Keeper(base, { caches, fetch: server.fetch }), sw = worker(base, caches, server), list = await keeper.published(); await keeper.fill(list, core(list)); await keeper.use(list); await sw.say('changed'); server.asked = []; return { server, keeper, sw, caches, list } }

test('the list names every file of the site with its checksum, and changes with any of them', () => {
  const l = listing(), names = Object.keys(l.files), site = paths()
  assert.deepEqual(names, site.filter(p => p !== 'sw.js')); for (const p of ['index.html', 'styles.css', 'manifest.webmanifest', 'LICENSE.txt', 'src/ui/main.js', 'src/compiler/worker.js', 'src/offline/keeper.js', 'vendor/codemirror.js', 'wasm/language.wasm', 'data/library.json', 'data/crates.json', 'assets/logo.png']) assert.ok(names.includes(p), p)
  assert.ok(!site.some(p => /selftest|(^|\/)\.|^test|^files\.json$/.test(p))); for (const p of names) assert.equal(new URL(p, 'https://x/').pathname, '/' + p, 'no name needs escaping')
  assert.deepEqual(l.later, fs.readdirSync(path.join(ROOT, 'compiler')).filter(f => f.endsWith('.gz')).map(f => 'compiler/' + f).sort())
  const sum = f => names.filter(f).reduce((n, p) => n + l.files[p][1], 0); assert.ok(sum(p => !l.later.includes(p)) < 9e6, 'what is kept unasked stays small')
  const other = listing(ROOT, p => p === 'styles.css' ? enc.encode('x') : fs.readFileSync(path.join(ROOT, p))); assert.notEqual(other.version, l.version); assert.equal(listing().version, l.version)
  assert.ok(!fs.existsSync(path.join(ROOT, 'files.json')), 'the list is made when the site is, not committed')
  // What the page loads from its own address is part of the site.
  for (const page of ['index.html', 'privacy.html']) for (const [, p] of text(page).matchAll(/(?:src|href)="((?!https?:|mailto:|#)[^"]+)"/g)) assert.ok(p === './' || names.includes(p), p)
  for (const [, p] of text('styles.css').matchAll(/url\(([^)]+)\)/g)) assert.ok(names.includes(p), p)
})
test('the tool writes the site with a list that fits', () => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'site-')), to = path.join(dir, '_site')
  try {
    execFileSync('node', [path.join(ROOT, 'tools/site.mjs'), to]); const l = JSON.parse(fs.readFileSync(path.join(to, 'files.json'))), there = fs.readdirSync(to, { recursive: true, withFileTypes: true }).filter(e => e.isFile()).map(e => path.relative(to, path.join(e.parentPath, e.name))).sort()
    assert.deepEqual(l, JSON.parse(JSON.stringify(listing()))); assert.deepEqual(there, [...Object.keys(l.files), 'files.json', 'sw.js'].sort()); for (const [p, [h]] of Object.entries(l.files)) assert.equal(createHash('sha256').update(fs.readFileSync(path.join(to, p))).digest('hex'), h, p)
  } finally { fs.rmSync(dir, { recursive: true }) }
})
test('the manifest works at any address, and its icons have the sizes it names', () => {
  const m = JSON.parse(text('manifest.webmanifest')); assert.equal(m.id, undefined, 'browsers resolve it at the root of the origin, where all project sites would be one app; without it the start address counts'); for (const k of ['start_url', 'scope']) assert.equal(new URL(m[k], BASE + 'manifest.webmanifest').href, BASE)
  for (const i of m.icons) { const b = fs.readFileSync(path.join(ROOT, i.src)); assert.equal(`${b.readUInt32BE(16)}x${b.readUInt32BE(20)}`, i.sizes, i.src) }
  assert.ok(m.icons.some(i => i.sizes === '192x192') && m.icons.some(i => i.sizes === '512x512' && !i.purpose) && m.icons.some(i => i.purpose === 'maskable'))
})
test('after the copy is made the page opens without a network, at both addresses', async () => {
  for (const base of [BASE, 'https://ide.ada-machine.org/']) {
    const { server, sw } = await setup(V1, base); server.down = true; sw.restart()
    assert.equal(await sw.open(), 'page 1'); assert.equal(await sw.get('index.html'), 'page 1'); assert.equal(await sw.get('src/b.js'), 'b1'); assert.deepEqual(server.asked, [])
    await assert.rejects(sw.get('compiler/big.gz'), /Failed to fetch/)
  }
})
test('only requests for files of the IDE are answered from the copy; nothing else passes through', async () => {
  const { server, sw, caches } = await setup()
  for (const [p, o] of [['https://api.github.com/repos/x/y'], ['https://someone.github.io/other/index.html'], ['src/a.js', { method: 'POST' }], ['src/a.js', { headers: { authorization: 'Bearer x' } }], ['src/a.js', { headers: { range: 'bytes=0-1' } }], ['files.json'], ['sw.js'], ['beta/'], ['beta/?fresh', { mode: 'navigate' }], ['beta/src/a.js'], ['src/a.js?v=1']]) assert.equal(await sw.get(p, o), null, p)
  // What the site has but the list does not comes from the server and is not kept.
  const before = [...caches.all.values()].map(m => m.size); server.files = { ...V1, 'extra.txt': 'x' }; assert.equal(await sw.get('extra.txt'), 'x'); assert.deepEqual([...caches.all.values()].map(m => m.size), before)
})
test('two sites at one origin keep separate copies', async () => {
  const a = await setup(), b = await setup({ ...V2 }, 'https://someone.github.io/fork/', a.caches); assert.equal(a.caches.all.size, 2); await b.keeper.drop(); assert.equal(await a.sw.open(), 'page 1')
})
test('files with their checksum in the address are shared by release and beta: loaded once, kept by each', async () => {
  const root = 'https://ide.ada-machine.org/', big = 'compiler/big.gz', name = (p, t) => `files/${sha(t).slice(0, 16)}/${path.basename(p)}`
  const site = (page, files, up) => { const l = { 'index.html': [sha(page), page.length] }; for (const [p, t] of Object.entries(files)) l[p] = [sha(t), t.length, up + name(p, t)]; return { format: 2, version: sha(JSON.stringify(l)).slice(0, 12), files: l, later: [big] } }
  const R = { 'wasm/a.wasm': 'same', 'wasm/b.wasm': 'old', [big]: 'big' }, B = { ...R, 'wasm/b.wasm': 'new' }, all = { 'index.html': 'release', 'beta/index.html': 'beta' }; for (const s of [R, B]) for (const [p, t] of Object.entries(s)) all[name(p, t)] = t
  const server = new Server(root, all), caches = new Caches(), get = server.fetch
  const open = async (base, list) => { const keeper = new Keeper(base, { caches, fetch: async (u, o) => String(u) === base + 'files.json' ? new Response(JSON.stringify(list)) : get(u, o) }), sw = worker(base, caches, server), l = await keeper.published(); server.asked = []; await keeper.fill(l, core(l)); await keeper.use(l); return { keeper, sw, l, asked: server.asked.map(u => u.slice(root.length)) } }
  const r = await open(root, site('release', R, '')); assert.deepEqual(r.asked.sort(), ['index.html', name('wasm/a.wasm', 'same'), name('wasm/b.wasm', 'old')].sort()); await (await r.keeper.open(r.l, big, true)).text()
  const b = await open(root + 'beta/', site('beta', B, '../')); assert.deepEqual(b.asked.sort(), ['beta/index.html', name('wasm/b.wasm', 'new')].sort(), 'only what differs is loaded')
  server.asked = []; assert.equal(await (await b.keeper.open(b.l, big, true)).text(), 'big'); assert.deepEqual(server.asked, []); assert.deepEqual(await b.keeper.kept(b.l, [big]), [big])
  // Each answers from its own copy, also when the other one is gone.
  server.down = true; await r.keeper.drop(); b.sw.restart(); assert.equal(await b.sw.open(), 'beta'); for (const [p, t] of Object.entries(B)) assert.equal(await b.sw.get('../' + name(p, t)), t); assert.equal(await b.sw.get('../index.html'), null, 'the page of the release is none of its business')
  // A file of the other version that was damaged is not taken over.
  server.down = false; await b.keeper.put(b.l, 'wasm/a.wasm', enc.encode('damaged')); const again = await open(root, site('release', R, '')); assert.ok(again.asked.includes(name('wasm/a.wasm', 'same'))); assert.equal(await again.sw.get(name('wasm/a.wasm', 'same')), 'same')
})
test('an update lies complete next to the old version before it is used, and shares what is the same', async () => {
  const { server, sw, keeper, list } = await setup(); server.publish(V2); const next = await keeper.published(); assert.notEqual(next.version, list.version)
  await assert.rejects(keeper.use(next), /not complete/); assert.equal((await keeper.current()).version, list.version)
  server.asked = []; await keeper.fill(next, core(next)); assert.ok(!server.asked.some(u => /src\/a\.js/.test(u)), 'unchanged files are not loaded again')
  assert.equal(await sw.open(), 'page 1'); assert.equal(await sw.get('src/b.js'), 'b1', 'the old version goes on, also for files loaded late')
  await keeper.use(next); await sw.say('changed'); server.down = true; assert.deepEqual([await sw.open(), await sw.get('src/a.js'), await sw.get('src/b.js'), await sw.get('src/new.js')], ['page 2', 'a', 'b2', 'n'])
  await keeper.clean(next); assert.equal((await keeper.kept(list, ['src/b.js'])).length, 0); assert.equal((await keeper.kept(next, core(next))).length, core(next).length)
  // Back to the old site: that is an update like any other.
  server.down = false; server.publish(V1); const back = await keeper.published(); assert.equal(back.version, list.version); await keeper.fill(back, core(back)); await keeper.use(back); await sw.say('changed'); assert.equal(await sw.open(), 'page 1'); assert.equal(await sw.get('src/b.js'), 'b1')
})
test('a download that breaks off, or meets files of another version, changes nothing', async () => {
  const { server, sw, keeper, caches } = await setup(); server.publish(V2); const next = await keeper.published(), { fetch } = server
  keeper.fetch = async (u, o) => { if (/src\/new/.test(u)) throw new TypeError('Failed to fetch'); return fetch(u, o) }; await assert.rejects(keeper.fill(next, core(next)), TypeError); assert.equal(await sw.open(), 'page 1')
  // Deployed again in the middle of it: the checksum of one file does not fit.
  keeper.fetch = fetch; server.files = { ...V2, 'src/new.js': 'other' }; await assert.rejects(keeper.fill(next, core(next)), Changed); await assert.rejects(keeper.use(next)); assert.equal(await sw.get('src/b.js'), 'b1')
  server.files = V2; server.asked = []; await keeper.fill(next, core(next)); assert.ok(server.asked.every(u => /src\/new/.test(u)), 'only what is missing is loaded'); await keeper.use(next)
  const n = await keeper.weight(); assert.ok(n.size > size(next, core(next)), 'what is there of all versions counts')
  caches.full = true; server.publish({ ...V2, 'src/b.js': 'b3' }); const more = await keeper.published(); await assert.rejects(keeper.fill(more, core(more)), { name: 'QuotaExceededError' }); assert.equal((await keeper.current()).version, next.version)
})
test('a copy with missing files gives way to the server, and without one shows what it has', async () => {
  const { server, sw, keeper, list } = await setup(); server.files = V2; await keeper.remove(list, ['src/b.js']); sw.restart()
  assert.equal(await sw.open(), 'page 2'); assert.equal(await sw.get('src/b.js'), 'b2', 'never a mixture of both versions'); assert.equal(await sw.say('started'), true); server.down = true
  assert.equal(await sw.open(), 'page 1'); assert.equal(await sw.get('src/b.js'), 'error')
  const c = await setup(); c.caches.broken = true; c.sw.restart(); assert.equal(await c.sw.open(), 'page 1'); assert.ok(c.server.asked.length, 'the storage of the browser is broken: from the server')
})
test('a version that does not start gives way to the server after three attempts', async () => {
  const { server, sw, keeper } = await setup(); server.publish(V2)
  assert.equal(await sw.open(), 'page 1'); assert.equal(await sw.open(), 'page 1'); sw.restart(); assert.equal(await sw.open(), 'page 2'); assert.equal(await sw.get('src/b.js'), 'b2'); assert.equal(await sw.say('started'), true)
  const next = await keeper.published(); await keeper.fill(next, core(next)); await keeper.use(next); await sw.say('changed'); server.publish(V1); assert.equal(await sw.open(), 'page 2'); assert.equal(await sw.say('started'), false)
  // Starts that worked are not counted, nor are tabs that open together.
  for (let i = 0; i < 5; i++) { assert.equal(await sw.open(), 'page 2'); assert.equal(await sw.say('started'), false) } for (let i = 0; i < 5; i++) assert.equal(await sw.get(''), 'page 2')
})
test('opening the page with ?fresh drops the copy', async () => {
  const { server, sw, keeper } = await setup(); server.publish(V2); assert.equal(await sw.get('?fresh', { mode: 'navigate' }), 'page 2'); assert.equal(await keeper.current(), null); assert.equal(await sw.get('src/b.js'), 'b2')
  // Not without a server: then the copy is all there is.
  const c = await setup(); c.server.down = true; assert.equal(await c.sw.get('?fresh', { mode: 'navigate' }), 'page 1'); assert.ok(await c.keeper.current()); assert.equal(await c.sw.open(), 'page 1')
})
test('what the server says about its version is only believed if it makes sense', async () => {
  const { server, keeper } = await setup(); server.list = null; assert.equal(await keeper.published(), null); server.list = NONE; assert.equal(await keeper.published(), null)
  server.list = { format: 3, whatever: 1 }; assert.equal(await keeper.published(), null, 'a later format: the way out is to drop the copy')
  for (const bad of ['<html>Sign in to this network</html>', { format: 1, version: 'x' }, { format: 1, version: 'x', later: [], files: { a: ['no', 1] } }, { format: 1, version: 'x', later: [], files: { a: ['0'.repeat(64), 1, 'https://elsewhere.example/a'] } }]) { server.list = bad; await assert.rejects(keeper.published()) }
  server.down = true; await assert.rejects(keeper.published(), TypeError)
})
test('a large file is kept once it was used, unless it belongs to another version', async () => {
  const { server, sw, keeper, list } = await setup(), big = 'compiler/big.gz'; assert.deepEqual(await keeper.kept(list, [big]), [])
  assert.equal(await (await keeper.open(list, big, true)).text(), 'big 1'); assert.deepEqual(await keeper.kept(list, [big]), [big]); server.down = true; assert.equal(await (await keeper.open(list, big, true)).text(), 'big 1'); assert.equal(await sw.get(big), 'big 1')
  server.down = false; await keeper.remove(list, [big]); server.files = V2; await assert.rejects((await keeper.open(list, big, true)).text(), Changed); assert.deepEqual(await keeper.kept(list, [big]), [])
  assert.equal(await (await keeper.open(list, big, false)).text(), 'big 2'); assert.deepEqual(await keeper.kept(list, [big]), [])
  let told = 0; await assert.rejects((await keeper.open(list, big, true, { changed: () => told++ })).text(), Changed); assert.equal(told, 1)
  // The copy is deleted while the file is on its way: nothing of it comes back.
  server.files = V1; const r = await keeper.open(list, big, true, { wanted: () => false }); await keeper.drop(); assert.equal(await r.text(), 'big 1'); assert.deepEqual(await keeper.weight(), { files: 0, size: 0 })
})
test('sw.js and the keeper name the copy alike', async () => { const { caches, keeper } = await setup(); assert.deepEqual([...caches.all.keys()], [keeper.name]); assert.equal(await worker(BASE, caches, new Server(BASE, {})).open(), 'page 1') })
