// SPDX-License-Identifier: AGPL-3.0-or-later
// Calls lal.wasm like src/core/ada.js calls the IDE's Ada modules. Works in Node and in a worker.
// The one difference: this module asks for environment variables when it starts, and src/core/ada.js would have to answer "none".
import { decode, encode } from '../../src/core/cbor.js'

const enc = new TextEncoder(), dec = new TextDecoder(), NOSYS = 52

export class Lal {
  constructor(module, raised) {
    let x; this.said = ''; this.raised = raised; const view = () => new DataView(x.memory.buffer)
    const wasi = {
      environ_sizes_get: (n, size) => { view().setUint32(n, 0, true); view().setUint32(size, 0, true); return 0 }, environ_get: () => 0,
      fd_write: (fd, iov, n, out) => { let len = 0; for (let i = 0; i < n; i++) { const p = view().getUint32(iov + 8 * i, true), l = view().getUint32(iov + 8 * i + 4, true); this.said += dec.decode(new Uint8Array(x.memory.buffer, p, l)); len += l } view().setUint32(out, len, true); return 0 },
      proc_exit: code => { throw new Error(`ended (${code}): ${this.said}`) },
      fd_prestat_get: () => 8, clock_time_get: (_, __, p) => { view().setBigUint64(p, BigInt(Date.now()) * 1000000n, true); return 0 },
      random_get: (p, n) => { crypto.getRandomValues(new Uint8Array(x.memory.buffer, p, n)); return 0 },
    }
    x = new WebAssembly.Instance(module, { wasi_snapshot_preview1: new Proxy(wasi, { get: (t, k) => t[k] ?? (() => NOSYS) }), debug: { raised: p => { const m = new Uint8Array(x.memory.buffer, p, 200); this.raised?.(dec.decode(m.slice(0, m.indexOf(0)))) } } }).exports
    this.x = x; x._initialize?.(); x.adainit()
  }
  get memory() { return this.x.memory.buffer.byteLength / 2 ** 20 }
  call(name, args = null, data = new Uint8Array(0)) {
    const x = this.x, n = enc.encode(name), a = encode(args), at = x.room(n.length + a.length + data.length), into = new Uint8Array(x.memory.buffer, at)
    into.set(n); into.set(a, n.length); into.set(data, n.length + a.length)
    const failed = x.call(n.length, a.length, data.length), value = decode(new Uint8Array(x.memory.buffer, x.value_at(), x.value_length()))
    if (failed) throw new Error(`${name}: ${value}`)
    return value
  }
  /** files: { name: text }, everything the program can see */
  open(files) { const l = Object.entries(files).map(([f, t]) => [f, enc.encode(t)]), all = new Uint8Array(l.reduce((s, [, b]) => s + b.length, 0)); let at = 0; for (const [, b] of l) { all.set(b, at); at += b.length } this.call('open', { files: l.flatMap(([f, b]) => [f, b.length]) }, all) }
  set(name, text) { return this.call('set', { name }, enc.encode(text)).errors }
}
