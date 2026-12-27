// SPDX-License-Identifier: AGPL-3.0-or-later
// An Ada module in a worker of its own, for calls that would hold up the page for too long.
// const costs = aside('costs'); (await costs.exchange('analyse', { … }, bytes)).value
// Only for modules that keep nothing from one call to the next: the worker may end at any time, and the next call starts another one.
import { load } from './ada.js'

class Aside {
  constructor(name) { this.name = name; this.open = new Map(); this.last = 0 }
  /** As in ada.js, but the answer is a promise. The bytes are copied, so the caller keeps them. */
  exchange(call, args = null, data = new Uint8Array(0)) {
    const id = ++this.last
    return new Promise((ok, no) => { this.worker ||= this.start(); this.worker.postMessage({ id, call, args, data }); this.open.set(id, { ok, no }) })
  }
  start() {
    const w = new Worker(new URL('aside-worker.js', import.meta.url), { type: 'module', name: this.name })
    w.onmessage = ({ data: { id, error, ...answer } }) => { const q = this.open.get(id); this.open.delete(id); error ? q.no(Object.assign(new Error(error.message), error)) : q.ok(answer) }
    w.onerror = e => { e.preventDefault(); w.terminate(); if (this.worker !== w) return; this.worker = null; const all = [...this.open.values()]; this.open.clear(); for (const q of all) q.no(new Error(e.message || `The worker for ${this.name} did not start or has ended.`)) }
    return w
  }
}

const all = new Map()
/** One worker per module and page. Where there are none, as in Node, the module runs here. */
export function aside(name) {
  if (!all.has(name)) all.set(name, typeof Worker === 'undefined' ? { exchange: async (...a) => (await load(name)).exchange(...a) } : new Aside(name))
  return all.get(name)
}
