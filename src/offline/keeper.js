// SPDX-License-Identifier: AGPL-3.0-or-later
// The copy of the IDE in this browser, from which sw.js answers. It holds files of the IDE and nothing else.
// Files are kept under their checksum, so two versions lie next to each other and share what they have in common.
// Which version is in use is one record, written after all its files are there: a download that breaks off changes nothing.
// This is JavaScript, not Ada, because it has to work when the Ada modules cannot be loaded.

/** The server has other files than the version in use. */
export class Changed extends Error { constructor() { super('The server has another version of the IDE.') } }
const hex = b => Array.from(new Uint8Array(b), x => x.toString(16).padStart(2, '0')).join('')
const join = l => { const b = new Uint8Array(l.reduce((n, x) => n + x.length, 0)); let o = 0; for (const x of l) { b.set(x, o); o += x.length } return b }
const fits = l => l && typeof l === 'object' && typeof l.version === 'string' && l.files && Array.isArray(l.later) && Object.values(l.files).every(f => Array.isArray(f) && /^[0-9a-f]{64}$/.test(f[0]) && f[1] >= 0 && (f[2] === undefined || /^(\.\.\/)?files\/[0-9a-f]+\/[^/]+$/.test(f[2])))
export const size = (list, paths) => paths.reduce((n, p) => n + list.files[p][1], 0)
/** What is kept without asking */
export const core = list => Object.keys(list.files).filter(p => !list.later.includes(p))

const KIND = 'ada-web-ide offline '

export class Keeper {
  /** root: address of the folder with index.html. Several sites can share one origin on GitHub Pages, so the path is part of the name. */
  constructor(root, { caches = globalThis.caches, fetch = (...a) => globalThis.fetch(...a) } = {}) { this.root = new URL(root); this.caches = caches; this.fetch = fetch; this.name = KIND + this.root.pathname }
  at(name) { return new URL('.kept/' + name, this.root).href }
  key(list, path) { return this.at(`${list.files[path][0]}/${path}`) }
  store() { return this.caches.open(this.name) }
  /** The version in use: { version, files, later }, or null */
  async current() { if (!await this.caches.has(this.name)) return null; const r = await (await this.store()).match(this.at('current')); return r ? r.json() : null }
  /** What the server has now. null: it wants no copies, or has a list this version cannot read. Without an answer that makes sense: an error. */
  async published() {
    const r = await this.fetch(new URL('files.json', this.root).href, { cache: 'no-store' }); if (r.status === 404 || r.status === 410) return null
    if (!r.ok) throw new Error(`files.json: the server answered ${r.status}`)
    const l = await r.json(); const known = [1, 2].includes(l?.format); if (known && l.version !== null && !fits(l)) throw new Error('files.json is damaged'); return known && l.version ? l : null
  }
  /** Those of the paths that are kept as this version has them */
  async kept(list, paths = Object.keys(list.files)) { const there = await this.keys(); return paths.filter(p => there.has(this.key(list, p))) }
  async keys() { return new Set(await this.caches.has(this.name) ? (await (await this.store()).keys()).map(k => k.url) : []) }

  async right(list, path, bytes) { return hex(await crypto.subtle.digest('SHA-256', bytes)) === list.files[path][0] }
  async put(list, path, bytes, type) { await (await this.store()).put(this.key(list, path), new Response(bytes, { headers: { 'content-type': type || 'application/octet-stream', 'content-length': String(bytes.length) } })) }
  /** Where the server has it. Files whose address has a checksum are shared by all versions, the others lie under their path. */
  address(list, path) { return new URL(list.files[path][2] ?? path, this.root).href }
  /** An address that no cache on the way has an older file for, and that sw.js leaves alone */
  fresh(list, path) { return `${this.address(list, path)}?v=${list.files[path][0].slice(0, 16)}` }
  /** The same file from the copy of another version at this origin, such as the release for the beta: { bytes, type }, or null */
  async borrow(list, path) {
    for (const n of await this.caches.keys()) if (n.startsWith(KIND) && n !== this.name) {
      const r = await (await this.caches.open(n)).match(new URL(`.kept/${list.files[path][0]}/${path}`, new URL(n.slice(KIND.length), this.root)).href), bytes = r && new Uint8Array(await r.arrayBuffer())
      if (bytes && await this.right(list, path, bytes)) return { bytes, type: r.headers.get('content-type') }
    }
    return null
  }
  /** Loads what is missing of these files. note(bytes so far, of) */
  async fill(list, paths, { note = () => {}, signal } = {}) {
    const there = await this.keys(), need = paths.filter(p => !there.has(this.key(list, p))), all = size(list, need); let got = 0, failed = false
    const one = async path => {
      const b = await this.borrow(list, path); if (b) { await this.put(list, path, b.bytes, b.type); got += b.bytes.length; note(got, all); return }
      // What the browser has at hand is tried first, except for the large files.
      for (const [url, o] of [...(list.later.includes(path) ? [] : [[this.address(list, path), {}]]), [this.fresh(list, path), { cache: 'no-store' }]]) {
        let r; try { r = await this.fetch(url, { ...o, signal }) } catch (e) { if (o.cache || signal?.aborted) throw e; continue }
        if (!r.ok) { if (o.cache) throw r.status === 404 ? new Changed() : new Error(`${path}: the server answered ${r.status}`); await r.body?.cancel(); continue }
        const parts = []; let n = 0
        for (const reader = r.body.getReader(); ;) { const { done, value } = await reader.read(); if (done) break; parts.push(value); n += value.length; if (o.cache) note(Math.min(all, got + n), all) }
        const bytes = join(parts); if (!await this.right(list, path, bytes)) continue
        await this.put(list, path, bytes, r.headers.get('content-type')); got += bytes.length; note(got, all); return
      }
      throw new Changed()
    }
    const queue = [...need]; await Promise.all(Array.from({ length: 6 }, async () => { while (queue.length && !failed) try { await one(queue.shift()) } catch (e) { failed = true; throw e } }))
  }
  /** Puts a version into use. Refused unless all of it is there. */
  async use(list) {
    const c = core(list); if ((await this.kept(list, c)).length !== c.length) throw new Error('The copy is not complete.')
    const s = await this.store(); await s.put(this.at('current'), new Response(JSON.stringify(list))); await s.delete(this.at('starts'))
  }
  /** Removes files that none of these versions has. */
  async clean(...lists) {
    const wanted = new Set([this.at('current'), this.at('starts'), ...lists.filter(Boolean).flatMap(l => Object.keys(l.files).map(p => this.key(l, p)))]), s = await this.store()
    for (const k of await this.keys()) if (!wanted.has(k)) await s.delete(k)
  }
  async remove(list, paths) { const s = await this.store(); for (const p of paths) await s.delete(this.key(list, p)) }
  /** All that lies here, also of a version that is not complete or not in use yet: { files, size } */
  async weight() {
    const n = { files: 0, size: 0 }; if (!await this.caches.has(this.name)) return n; const s = await this.store()
    for (const k of await s.keys()) { n.files++; n.size += +(await s.match(k))?.headers.get('content-length') || 0 } return n
  }
  drop() { return this.caches.delete(this.name) }

  /**
   * One of the large files, from the copy or else from the server; then it is kept for the next time, also when the page is not
   * controlled by sw.js. strict: a file of another version ends with an error instead of being used, and changed() is called, because
   * whoever reads the file may get to see another error. wanted() is asked at the end: the copy may have been deleted in the meantime.
   */
  async open(list, path, strict, { wanted = () => true, changed = () => {} } = {}) {
    const hit = await (await this.store()).match(this.key(list, path)); if (hit) return hit
    const b = await this.borrow(list, path); if (b) { if (wanted()) await this.put(list, path, b.bytes, b.type).catch(e => console.info('not kept', e)); return new Response(b.bytes, { headers: { 'content-length': String(b.bytes.length) } }) }
    const r = await this.fetch(this.fresh(list, path), { cache: 'no-store' }); if (!r.ok) return r
    const parts = [], self = this
    return new Response(r.body.pipeThrough(new TransformStream({
      transform(x, out) { parts.push(x); out.enqueue(x) },
      async flush() { const bytes = join(parts); if (await self.right(list, path, bytes)) { if (wanted()) await self.put(list, path, bytes, r.headers.get('content-type')).catch(e => console.info('not kept', e)) } else if (strict) { changed(); throw new Changed() } },
    })), { headers: r.headers })
  }
}
