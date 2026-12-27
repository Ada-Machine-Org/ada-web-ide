// SPDX-License-Identifier: AGPL-3.0-or-later
// The compiler for a page: loads it once, keeps a few workers and one library per kit. Builds may overlap.
import { build } from './driver.js'
import { unpack } from './tools.js'
import { get } from '../core/files.js'

/** The caller no longer wants the result. */
export class Cancelled extends Error {}
const TOOLS = ['gnat1', 'gnatbind']

export class Compiler {
  /** Gets a file by its path; the page puts its offline copy in here. */
  get = get
  constructor(workers = Math.max(1, Math.min(4, navigator.hardwareConcurrency || 2))) { this.count = workers; this.packs = {}; this.idle = []; this.queue = []; this.units = {}; this.bytes = {} }
  /** All files are gzipped by us, so that their size does not depend on the server. */
  async fetch(name) {
    const r = await this.get(`compiler/${name}.gz`); if (!r.ok) throw new Error(`${name}.gz: the server answered ${r.status}`)
    const c = this.bytes[name] = { got: 0, total: +r.headers.get('content-length') || 0 }
    return r.body.pipeThrough(new TransformStream({ transform: (x, o) => { c.got += x.length; o.enqueue(x) } })).pipeThrough(new DecompressionStream('gzip'))
  }
  /** Bytes of the download so far, for the files this kit needs. */
  progress(kit) { const l = [...TOOLS.map(n => n + '.wasm'), kit + '.pack'].map(n => this.bytes[n]).filter(Boolean); return { got: l.reduce((s, c) => s + c.got, 0), total: l.reduce((s, c) => s + c.total, 0) } }
  // What failed to load is not kept: the next build tries again.
  once(o, key, f) { return o[key] ||= f().catch(e => { delete o[key]; throw e }) }
  load() {
    return this.once(this, 'loading', async () => {
      const mods = await Promise.all(TOOLS.map(async n => WebAssembly.compileStreaming(new Response(await this.fetch(n + '.wasm'), { headers: { 'content-type': 'application/wasm' } }))))
      this.modules = Object.fromEntries(TOOLS.map((n, i) => [n, mods[i]])); this.idle = await Promise.all(Array.from({ length: this.count }, () => this.worker())); this.running = this.count
    })
  }
  pack(kit) { return this.once(this.packs, kit, async () => new Uint8Array(await new Response(await this.fetch(kit + '.pack')).arrayBuffer())) }
  /** A worker that is known to run. */
  worker() {
    return new Promise((ok, no) => {
      const w = new Worker(new URL('worker.js', import.meta.url), { type: 'module' }); w.kits = new Set()
      w.onmessage = () => { w.postMessage({ modules: this.modules }); ok(w) }
      w.onerror = e => { e.preventDefault(); w.terminate(); no(Object.assign(new Error(e.message || 'worker.js did not load'), { unloaded: true })) }
    })
  }
  /** The last worker is gone and cannot be replaced: start over with the next build. */
  lost(e) { this.loading = null; for (const q of this.queue.splice(0)) q.no(e) }
  next() {
    while (this.idle.length && this.queue.length) {
      const { job, alive, ok, no } = this.queue.shift(); if (!alive()) { no(new Cancelled()); continue }
      const w = this.idle.pop()
      if (!w.kits.has(job.kit)) { w.kits.add(job.kit); w.postMessage({ kit: job.kit, pack: this.done[job.kit] }) }
      w.onmessage = e => { this.idle.push(w); ok(e.data); this.next() }
      w.onerror = e => { e.preventDefault(); w.terminate(); no(new Error(e.message || 'a worker of the compiler ended')); this.worker().then(x => { this.idle.push(x); this.next() }, x => { if (!--this.running) this.lost(x) }) }
      w.postMessage(job)
    }
  }
  /** program: { app, main }. alive() tells whether the result is still wanted; step(text, done, known). */
  async build(kit, program, step, alive = () => true) {
    const [, pack] = await Promise.all([this.load(), this.pack(kit)]); if (!alive()) throw new Cancelled()
    this.done = { ...this.done, [kit]: pack }
    let over = false                               // after a failure the rest of this build is of no interest
    const wanted = () => !over && alive(), exec = (tool, args, inputs, outputs) => new Promise((ok, no) => { this.queue.push({ job: { kit, tool, args, inputs, outputs }, alive: wanted, ok, no }); this.next() })
    try { return await build({ kit, ...program, library: unpack(pack), exec, step: (...a) => { if (!over) step(...a) }, units: this.units[kit] ||= new Map() }) } finally { over = true }
  }
}
