// SPDX-License-Identifier: AGPL-3.0-or-later
// A folder of this computer over the File System Access API. Same interface as the Git hosts in hosts.js.
import { StoreProblem, textOf, pooled } from './problem.js'
import { SPACE } from '../core/edition.js'

export const supported = () => typeof window !== 'undefined' && 'showDirectoryPicker' in window

/** What no project of the IDE needs to have read. .git in particular is never opened. */
const SKIP = /^(\.|(obj|bin|lib|alire|config|node_modules)$)/, DEPTH = 5, MOST = 4000

export class Folder {
  constructor(handle) { this.handle = handle }
  async list(root = '') {
    const paths = []
    const walk = async (dir, at, depth) => {
      for await (const [name, h] of dir.entries()) {
        if (h.kind === 'file') { if (!name.startsWith('.')) paths.push(at + name) } else if (!SKIP.test(name) && depth < DEPTH) await walk(h, `${at}${name}/`, depth + 1)
        if (paths.length > MOST) throw new StoreProblem('other', 'This folder holds too many files. Choose the folder of one project, the one with alire.toml in it.')
      }
    }
    await this.guarded(async () => { const d = await this.dir(root); if (d) await walk(d, root && root + '/', 0) }); return { head: null, paths: paths.sort() }
  }
  async dir(path, create = false) { let d = this.handle; for (const p of path.split('/').filter(Boolean)) { try { d = await d.getDirectoryHandle(p, { create }) } catch (e) { if (e.name === 'NotFoundError') return null; throw e } } return d }
  /** The file, or null if there is none */
  async file(path, create = false) {
    const cut = path.lastIndexOf('/'), d = await this.dir(path.slice(0, Math.max(0, cut)), create); if (!d) return null
    try { return await d.getFileHandle(path.slice(cut + 1), { create }) } catch (e) { if (e.name === 'NotFoundError') return null; throw e }
  }
  async bytes(path) { const h = await this.file(path); return h && new Uint8Array(await (await h.getFile()).arrayBuffer()) }
  async remove(path) { const cut = path.lastIndexOf('/'); await (await this.dir(path.slice(0, Math.max(0, cut)))).removeEntry(path.slice(cut + 1)) }
  read(paths) {
    return this.guarded(async () => { const files = {}, unreadable = []; await pooled(paths, async p => { const b = await this.bytes(p); if (!b) return; const t = textOf(b); if (t === null) unreadable.push(p); else files[p] = t }); return { files, unreadable } })
  }
  /** Every file is compared with what was read before the first one is written. Chrome replaces a file only when it is complete. */
  write(files, _, seen) {
    return this.guarded(async () => {
      const now = await this.read(files.map(f => f.path)), moved = files.find(f => now.unreadable.includes(f.path) || now.files[f.path] !== (f.action === 'create' ? undefined : seen.files[f.path]))
      if (moved) throw new StoreProblem('moved', `${moved.path} was changed by another program just now. Try again.`)
      const done = []
      try {
        for (const f of files) {
          if (f.action === 'delete') await this.remove(f.path); else {
            const h = await this.file(f.path, true); let w = null
            try { w = await h.createWritable(); await w.write(f.text); await w.close() } catch (e) {
              await w?.abort().catch(() => {}); if (f.action === 'create') await this.remove(f.path).catch(() => {}); throw e      // it is still empty
            }
          }
          done.push(f.path)
        }
      } catch (e) { if (!done.length) throw e; throw new StoreProblem('other', `Only ${done.join(', ')} could be written, then the folder refused: ${e.message} Try again.`, e) }
      return { head: null }
    })
  }
  async guarded(f) {
    try { return await f() } catch (e) {
      if (e instanceof StoreProblem) throw e
      if (e.name === 'NotAllowedError' || e.name === 'SecurityError') throw new StoreProblem('away', `Chrome no longer allows access to the folder ${this.handle.name}. Press Reconnect.`, e)
      if (e.name === 'NotFoundError') throw new StoreProblem('away', `The folder ${this.handle.name} has been moved or deleted, or its drive is missing.`, e)
      throw new StoreProblem('other', `The folder ${this.handle.name} cannot be used: ${e.message}`, e)
    }
  }
  /** Asks only if `ask` is set, which needs a click. */
  async allowed(ask = false) { const o = { mode: 'readwrite' }; let s = await this.handle.queryPermission(o); if (s !== 'granted' && ask) s = await this.handle.requestPermission(o); return s === 'granted' }
}

// A handle cannot be written as text, so it is kept in IndexedDB. There is one: that of the project whose draft this browser holds.
const db = (mode, f) => new Promise((ok, no) => {
  const r = indexedDB.open(SPACE, 1); r.onupgradeneeded = () => r.result.createObjectStore('folders'); r.onerror = () => no(r.error)
  r.onsuccess = () => { const t = r.result.transaction('folders', mode), q = f(t.objectStore('folders')); t.oncomplete = () => { r.result.close(); ok(q.result) }; t.onerror = () => { r.result.close(); no(t.error) } }
})
export const keep = (key, handle) => db('readwrite', s => s.put({ key, handle }, 'current'))
export const kept = async key => { const x = await db('readonly', s => s.get('current')).catch(() => null); return x?.key === key ? x.handle : null }
/** The folder the browser holds for the page, whichever project it belongs to, or null */
export const held = async () => (await db('readonly', s => s.get('current')))?.handle ?? null
export const forget = () => db('readwrite', s => s.delete('current')).catch(() => {})
