// SPDX-License-Identifier: AGPL-3.0-or-later
// Calls Ada modules compiled to WebAssembly (ada/, built by tools/build-ada.sh into wasm/). Works in the page, in workers and in Node.
// const project = await load('project'); project.call('solve', { … }) -> value; project.exchange('image', { … }, bytes) -> { value, data }

import { decode, encode } from './cbor.js'
import { at, get } from './files.js'

const enc = new TextEncoder(), dec = new TextDecoder(), loaded = new Map(), NOSYS = 52

async function binary(name) {
  const path = `wasm/${name}.wasm`, url = at(path)
  if (url.protocol === 'file:') return (await import('node:fs/promises')).readFile(url)
  const r = await get(path); if (!r.ok) throw new Error(`${name}.wasm could not be loaded (${r.status})`)
  return r.arrayBuffer()
}

/** Modules that keep nothing from one call to the next; the headers of their main packages say so. */
const FORGET = new Set(['costs', 'delivery', 'selftest', 'storage'])
/** A module has stopped in the middle of a call, for example because its stack was full. What it had in memory is lost. again: it was started anew and can be used. */
export class Breakdown extends Error {
  constructor(module, cause) { const again = FORGET.has(module); super(`A part of the IDE (${module}) broke down.${again ? ' It was started anew.' : ' Load the page again.'}`, { cause }); this.name = 'Breakdown'; this.module = module; this.again = again }
}
let tell = () => {}
/** f(breakdown) is called once for each. */
export const onBreakdown = f => { tell = f }

class Module {
  constructor(name, wasm) { this.name = name; this.wasm = wasm; this.start() }
  start() {
    const { name, wasm } = this
    // The runtime is linked with a C library that could use files. It gets none; only its last words are kept.
    let x; const said = [], view = () => new DataView(x.memory.buffer)
    const wasi = {
      fd_write: (fd, iov, n, out) => { let len = 0; for (let i = 0; i < n; i++) { const v = view(), p = v.getUint32(iov + 8 * i, true), l = v.getUint32(iov + 8 * i + 4, true); said.push(dec.decode(new Uint8Array(x.memory.buffer, p, l))); len += l } view().setUint32(out, len, true); return 0 },
      proc_exit: code => { throw new Error(`${name}.wasm ended (${code}): ${said.splice(0).join('')}`) },
      fd_prestat_get: () => 8, clock_time_get: (_, __, p) => { view().setBigUint64(p, BigInt(Date.now()) * 1000000n, true); return 0 },
      random_get: (p, n) => { crypto.getRandomValues(new Uint8Array(x.memory.buffer, p, n)); return 0 },
    }
    x = new WebAssembly.Instance(wasm, { wasi_snapshot_preview1: new Proxy(wasi, { get: (t, k) => t[k] ?? (() => NOSYS) }) }).exports
    this.x = x; x._initialize?.(); x.adainit()
  }
  exchange(name, args = null, data = new Uint8Array(0)) {
    if (this.broken) throw this.broken
    const n = enc.encode(name), a = encode(args); let failed, value, bytes
    try {
      const x = this.x, at = x.room(n.length + a.length + data.length), into = new Uint8Array(x.memory.buffer, at)
      into.set(n); into.set(a, n.length); into.set(data, n.length + a.length)
      failed = x.call(n.length, a.length, data.length); value = decode(new Uint8Array(x.memory.buffer, x.value_at(), x.value_length()))
      if (!failed) bytes = new Uint8Array(x.memory.buffer, x.data_at(), x.data_length()).slice()
    } catch (e) {
      // An error of the Ada code comes as an answer. What is thrown here is a trap, and the instance cannot be trusted any more.
      const b = new Breakdown(this.name, e); if (b.again) this.start(); else this.broken = b
      console.warn(`${this.name}.wasm, ${name}:`, e); tell(b); throw b
    }
    if (failed) { const [, kind, message] = value.match(/^([^:]*): ([^]*)$/); throw Object.assign(new Error(message || kind), { name: kind, module: this.name, call: name }) }
    return { value, data: bytes }
  }
  call(name, args) { return this.exchange(name, args).value }
}

/** One instance per module and page. A download that failed is tried again by the next call. */
export function load(name) {
  if (!loaded.has(name)) loaded.set(name, binary(name).then(b => WebAssembly.compile(b)).then(m => new Module(name, m)).catch(e => { loaded.delete(name); throw e }))
  return loaded.get(name)
}
