// SPDX-License-Identifier: AGPL-3.0-or-later
// One place where tools run: a worker of the browser or of Node. Holds the compiled modules and the library.
import { Files, run } from './wasi.js'

export const FILES = { gnat1: 'gnat1', 'ld.lld': 'gnat1', gnatbind: 'gnatbind' }          // tool -> .wasm it is in
export function unpack(bytes) {
  const n = new DataView(bytes.buffer, bytes.byteOffset).getUint32(0, true), files = new Files(); let o = 4 + n
  for (const [name, size] of JSON.parse(new TextDecoder().decode(bytes.subarray(4, 4 + n)))) { files.set(name, bytes.subarray(o, o + size)); o += size }
  return files
}
export class Tools {
  modules = {}; library = new Files()
  exec({ tool, args, inputs, outputs }) {
    const files = new Files(this.library); files.set('/bin/' + tool, new Uint8Array(1))
    for (const [p, d] of Object.entries(inputs)) files.set(p, d)
    const r = run(this.modules[FILES[tool]], ['/bin/' + tool, ...args], files, { PATH: '/bin', PWD: '/' })
    return { code: r.code, trap: r.trap && String(r.trap.stack || r.trap).slice(0, 3000), out: r.out, memory: r.memory, files: Object.fromEntries(outputs.map(p => [p, files.get(p)]).filter(x => x[1])) }
  }
}
