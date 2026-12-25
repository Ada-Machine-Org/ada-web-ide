// SPDX-License-Identifier: AGPL-3.0-or-later
// Size, times and memory of lal.wasm on the sample projects.
//   node measure.mjs lal.wasm                 in Node
//   node measure.mjs lal.wasm --browser       in a worker of Chromium (Playwright; port 8390)
//   node measure.mjs lal.wasm --typing        how it copes with sources that end after any token (--gap: that lack any one token)
import { createServer } from 'node:http'
import { createRequire } from 'node:module'
import { readFileSync } from 'node:fs'
import { gzipSync } from 'node:zlib'
import { lex } from '../../src/ada/syntax.js'
import { measure, typing } from './work.mjs'
import { worlds, crates } from './worlds.mjs'

const wasm = readFileSync(process.argv[2]), has = o => process.argv.includes(o)
const place = (text, word) => { const at = lex(text).toks.find(t => t.k === 'id' && t.s === word).from, l = text.slice(0, at).split('\n'); return { line: l.length, column: l.at(-1).length + 1 } }
const pick = (w, edit, ask) => ({ name: w.name, files: w.files, own: w.own, edit, ask: ask.map(([name, word]) => ({ name, ...place(w.files[name], word) })) })
const cases = [
  ...worlds().map(w => w.name.startsWith('climate') ? pick(w, ['climate.ads', 'climate.adb', 'main.adb', 'board.ads'], [['climate.ads', 'Reading'], ['climate.adb', 'Measure'], ['main.adb', 'Healthy'], ['board.ads', 'Set_LED']])
    : w.name.startsWith('spike') ? pick(w, ['main.adb'], [['main.adb', 'Blink']]) : pick(w, ['main.adb', 'board.ads'], [['board.ads', 'Set_LED'], ['main.adb', 'Board']])),
  ...['pico-tasking', 'uno'].map(k => { const w = crates(k); return pick(w, ['machine-i2c.ads', 'machine-blocking-i2c.adb', 'bme280.adb'], [['machine-i2c.ads', 'Transaction_Status'], ['machine-blocking-i2c.adb', 'Ticks_For_Ms'], ['bme280.adb', 'Fail']]) }),
]
const show = r => {
  console.log(`\n${r.name}: ${r.sources} sources, ${r.own} own with ${r.lines} lines, ${r.names} names (${r.resolved} resolved, ${r.failed} without declaration, ${r.errors} errors), references found ${r.found}, ${r.memory} MB, ${r.later} MB after the edits`)
  console.log(`  after renaming a declaration in its own unit only: ${r.changed} names resolve differently, ${r.stale} not as in a new context`)
  for (const [k, [m, x]] of Object.entries(r.times)) console.log(`  ${k.padEnd(32)}${String(m).padStart(8)} ms   longest ${x}`)
}

if (has('--typing')) {
  const module = await WebAssembly.compile(wasm), sum = { cuts: 0, failed: 0, names: 0, resolved: 0, wrong: 0, errors: 0 }
  for (const [i, name] of [[3, 'climate.ads'], [3, 'climate.adb'], [3, 'board.ads'], [3, 'climate-alarm.adb'], [5, 'main.adb'], [6, 'heartbeat.adb'], [7, 'main.adb'], [9, 'bme280.adb'], [9, 'machine-blocking-i2c.adb']]) {
    const r = typing(module, cases[i], name, lex(cases[i].files[name]).toks, has('--gap')); console.log(JSON.stringify(r)); for (const k in sum) sum[k] += r[k]
  }
  console.log('all', JSON.stringify(sum))
} else if (has('--browser')) {
  const root = new URL('./', import.meta.url), type = { mjs: 'text/javascript', wasm: 'application/wasm', html: 'text/html', json: 'application/json' }
  const own = { '/': '<!doctype html><title>Libadalang</title>', '/lal.wasm': wasm, '/cases.json': JSON.stringify(cases), '/worker.mjs': `import { measure } from './work.mjs'
    const t0 = performance.now(), bytes = await (await fetch('lal.wasm')).arrayBuffer(), t1 = performance.now(), module = await WebAssembly.compile(bytes), t2 = performance.now()
    postMessage({ fetched: t1 - t0, compiled: t2 - t1 }); for (const c of await (await fetch('cases.json')).json()) postMessage(measure(module, c)); postMessage(null)` }
  const server = createServer((q, a) => { const p = new URL(q.url, 'http://x').pathname, file = /^\/(work|lal)\.mjs$/.test(p) ? readFileSync(new URL('.' + p, root)) : own[p]; a.writeHead(file ? 200 : 404, { 'content-type': type[p.split('.')[1] || 'html'] }); a.end(file) }).listen(8390, '127.0.0.1')
  const browser = await createRequire(import.meta.url)('playwright').chromium.launch()
  try {
    const page = await browser.newPage(); await page.goto('http://127.0.0.1:8390/')
    await page.exposeFunction('got', r => { if (r.fetched) console.log(`Chromium ${browser.version()}: compiled in ${Math.round(r.compiled)} ms`); else show(r) })
    await page.evaluate(() => new Promise((done, bad) => { const w = new Worker('/worker.mjs', { type: 'module' }); w.onerror = e => bad(new Error(e.message)); w.onmessage = async e => { if (e.data) await window.got(e.data); else done() } }))
  } finally { await browser.close(); server.close() }
} else {
  console.log(`${wasm.length} bytes, ${gzipSync(wasm, { level: 9 }).length} compressed`)
  const t = performance.now(), module = await WebAssembly.compile(wasm); console.log(`Node ${process.version}: compiled in ${Math.round(performance.now() - t)} ms`)
  for (const c of cases) show(measure(module, c))
}
