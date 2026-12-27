// SPDX-License-Identifier: AGPL-3.0-or-later
// Answers the page's requests from the copy in this browser. What the copy consists of and when it changes is up to the page
// (src/offline/keeper.js); this file only reads the record it wrote. So it rarely changes, and it holds no version of its own.
// Whatever goes wrong here, the request goes to the network as if there were no service worker.
//
// Ways out of a copy that does not work: files missing from it, or three starts in a row that the page did not report as
// successful, let the network answer first until the page has made a new copy. Opening the page with ?fresh drops the copy,
// once the server has answered: without a network the copy is all there is.
const ROOT = new URL(registration.scope), NAME = `ada-web-ide offline ${ROOT.pathname}`, at = name => new URL('.kept/' + name, ROOT).href
// Files whose address has a checksum: next to a release, and one level up from the beta, because both share them.
const SHARED = new URL(ROOT.pathname.endsWith('/beta/') ? '../files/' : 'files/', ROOT).pathname
const FAILURES = 2, APART = 5000                   // ms: tabs that open together count as one start
let state = null                                   // of the copy: a promise of { list, doubt }

const read = async name => { const r = await caches.match(at(name), { cacheName: NAME }); return r ? r.json() : null }
const write = async (name, value) => (await caches.open(NAME)).put(at(name), new Response(JSON.stringify(value)))
/** opening: the page is being opened, which counts as a start until it says that it runs. */
async function look(opening) {
  const list = await read('current'); if (!list) return { list: null }
  const there = new Set((await (await caches.open(NAME)).keys()).map(k => k.url)), whole = Object.entries(list.files).every(([p, [hash]]) => list.later.includes(p) || there.has(at(`${hash}/${p}`)))
  let s = await read('starts'); if (s?.version !== list.version) s = { version: list.version, n: 0, when: 0 }
  if (opening && Date.now() - s.when > APART) { s.n++; s.when = Date.now(); await write('starts', s).catch(() => {}) }
  return { list, paths: new Map(Object.entries(list.files).map(([p, [, , address]]) => [new URL(address ?? p, ROOT).pathname, p])), doubt: !whole || s.n > FAILURES }
}
/** path: of the file, or undefined for one of the shared files, which only the list can name */
async function answer(q, path) {
  const opening = q.mode === 'navigate' && path === 'index.html'
  const { list, paths, doubt } = await (opening ? state = look(true) : state ||= look(false)); path ??= paths?.get(new URL(q.url).pathname)
  const hash = list && Object.hasOwn(list.files, path) && list.files[path][0]
  if (!hash) return fetch(q)
  const kept = () => caches.match(at(`${hash}/${path}`), { cacheName: NAME })
  if (!doubt) return await kept() || fetch(q)
  try { const r = await (q.mode === 'navigate' ? fetch(q) : fetch(q, { cache: 'no-cache' })); if (r.ok) return r } catch { /* no network: better an incomplete copy than nothing */ }
  return await kept() || Response.error()
}
async function fresh(q, path) {
  const r = await fetch(q).catch(() => null); if (!r?.ok) return answer(q, path).catch(() => r || Response.error())
  await caches.delete(NAME).catch(() => {}); state = null; return r
}

addEventListener('install', () => skipWaiting())   // safe at any time: which version the page gets is in the record, not here
addEventListener('fetch', e => {
  const q = e.request, u = new URL(q.url)
  // Only files of the IDE itself. Git hosts, tokens and anything that is sent never pass through here. "?v=" is the page fetching a file for a copy.
  if (q.method !== 'GET' || u.origin !== ROOT.origin || ![ROOT.pathname, SHARED].some(p => u.pathname.startsWith(p)) || u.searchParams.has('v') || q.headers.has('range') || q.headers.has('authorization')) return
  if (u.pathname.startsWith(SHARED)) { e.respondWith(answer(q).catch(() => { state = null; return fetch(q) })); return }
  let path; try { path = decodeURIComponent(u.pathname.slice(ROOT.pathname.length)) || 'index.html' } catch { return }
  // The beta next to a release is an app of its own, but until it has its own service worker its requests come here.
  if (path === 'sw.js' || path === 'files.json' || path.startsWith('beta/')) return
  if (q.mode === 'navigate' && u.searchParams.has('fresh')) { e.respondWith(fresh(q, path)); return }
  e.respondWith(answer(q, path).catch(() => { state = null; return fetch(q) }))
})
const does = {
  /** The page runs. -> whether it came from the network because the copy is in doubt */
  async started() { const { doubt } = await (state ||= look(false)); if (!doubt) await (await caches.open(NAME)).delete(at('starts')); return !!doubt },
  async changed() { state = null },
  async claim() { await clients.claim() },
  async tabs() { return (await clients.matchAll({ type: 'window', includeUncontrolled: true })).filter(c => { const p = new URL(c.url).pathname; return p === ROOT.pathname || p === ROOT.pathname + 'index.html' }).length },
}
addEventListener('message', e => { const f = Object.hasOwn(does, e.data?.do) && does[e.data.do]; if (f) e.waitUntil(f().then(value => e.ports[0]?.postMessage({ value }), x => e.ports[0]?.postMessage({ error: String(x) }))) })
