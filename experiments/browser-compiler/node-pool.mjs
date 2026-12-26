// SPDX-License-Identifier: AGPL-3.0-or-later
// The tools in worker threads of Node, for packing and for tests without a browser.
import { Worker, isMainThread, parentPort, workerData } from 'node:worker_threads'
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { Tools } from '../../src/compiler/tools.js'

if (!isMainThread) {
  const t = new Tools(); t.modules = workerData.modules
  for (const [p, d] of Object.entries(workerData.files)) t.library.set(p, d)
  parentPort.on('message', m => { let r; try { r = t.exec(m) } catch (e) { r = { code: 135, trap: e.stack, out: '', files: {}, memory: 0 } } parentPort.postMessage(r) })
}

/** The tools, compiled. Several pools that share them save the time to optimise them again. */
export async function load(folder) { const modules = {}; for (const f of ['gnat1', 'gnatbind']) modules[f] = await WebAssembly.compile(gunzipSync(readFileSync(`${folder}/${f}.wasm.gz`))); return modules }
/** files: { path: bytes } every run can read */
export async function pool(folder, files, n = +process.env.JOBS || 4, modules = null) {
  modules ||= await load(folder)
  const all = Array.from({ length: n }, () => new Worker(new URL(import.meta.url), { workerData: { modules, files }, resourceLimits: { stackSizeMb: 16 } })), idle = [...all], queue = []
  const next = () => { while (idle.length && queue.length) { const w = idle.pop(), [m, done] = queue.shift(); w.once('message', r => { idle.push(w); done(r); next() }); w.postMessage(m) } }
  return { exec: (tool, args, inputs, outputs) => new Promise(done => { queue.push([{ tool, args, inputs, outputs }, done]); next() }), close: () => Promise.all(all.map(w => w.terminate())) }
}
