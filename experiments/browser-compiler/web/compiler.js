// SPDX-License-Identifier: AGPL-3.0-or-later
// The compiler for a page: loads it once, keeps a few workers, one library per board.
import { build } from './driver.js'
import { unpack } from './tools.js'

export class Compiler {
  constructor(base = './', workers = Math.min(4, navigator.hardwareConcurrency || 2)) { this.base = new URL(base, location.href); this.count = workers; this.packs = {}; this.workers = []; this.bytes = 0 }
  /** All files are gzipped by us, so that their size does not depend on the server. */
  async fetch(name, onProgress) {
    const r = await fetch(new URL(name + '.gz', this.base)); if (!r.ok) throw new Error(`${name}: ${r.status}`)
    const total = +r.headers.get('content-length') || 0; let got = 0
    const count = new TransformStream({ transform: (c, o) => { got += c.length; this.bytes += c.length; onProgress?.(name, got, total); o.enqueue(c) } })
    return r.body.pipeThrough(count).pipeThrough(new DecompressionStream('gzip'))
  }
  load(onProgress) {
    return this.loading ||= (async () => {
      const names = ['gnat1', 'gnatbind'], mods = await Promise.all(names.map(async n => WebAssembly.compileStreaming(new Response(await this.fetch(n + '.wasm', onProgress), { headers: { 'content-type': 'application/wasm' } }))))
      this.modules = Object.fromEntries(names.map((n, i) => [n, mods[i]]))
      this.workers = Array.from({ length: this.count }, () => { const w = new Worker(new URL('worker.js', import.meta.url), { type: 'module' }); w.postMessage({ modules: this.modules }); return w })
    })()
  }
  pack(board, onProgress) { return this.packs[board] ||= (async () => new Uint8Array(await new Response(await this.fetch(board + '.pack', onProgress)).arrayBuffer()))() }
  async build(board, app, step, onProgress) {
    const [, pack] = await Promise.all([this.load(onProgress), this.pack(board, onProgress)])
    if (this.board !== board) { for (const w of this.workers) w.postMessage({ pack }); this.board = board }
    const idle = [...this.workers], queue = []
    const next = () => { while (idle.length && queue.length) { const w = idle.pop(), [m, done, fail] = queue.shift(); w.onmessage = e => { idle.push(w); done(e.data); next() }; w.onerror = e => fail(new Error(e.message || 'worker failed')); w.postMessage(m) } }
    const exec = (tool, args, inputs, outputs) => new Promise((ok, no) => { queue.push([{ tool, args, inputs, outputs }, ok, no]); next() })
    return build({ board, app, library: unpack(pack), exec, step })
  }
}
