// SPDX-License-Identifier: AGPL-3.0-or-later
// Builds ada-machine's tests of its runtimes with the compiler and the packs of the IDE, and runs them in emulators.
//   WORK=... QEMU=... node check.mjs [COMPILER_FOLDER] [KIT-TEST ...]      WORK: as for pack.mjs. QEMU: see ../esp32c3/setup.sh
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdirSync } from 'node:fs'
import { execFile } from 'node:child_process'
import { gunzipSync } from 'node:zlib'
import { dirname, delimiter } from 'node:path'
import { build, KITS } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { pool } from '../browser-compiler/node-pool.mjs'

const here = import.meta.dirname, [dist = here + '/../../compiler', ...only] = process.argv.slice(2), W = process.env.WORK, R = W + '/runtimes/runtimes', T = R + '/tests'
const has = d => existsSync(d), env = { ...process.env, RTS_RP2JS: W + '/rp/node_modules', PATH: [W + '/browser/gnat/bin', dirname(process.env.QEMU || ''), process.env.PATH].join(delimiter) }
// What the IDE has no way to say: C sources, options for binder and linker, other settings of the runtime
const spec = t => { const s = readFileSync(`${T}/${t}/test.toml`, 'utf8'), list = k => { const m = new RegExp(`^${k} = (\\[[^\\]]*\\])`, 'm').exec(s); return m && JSON.parse(m[1].replaceAll("'", '"').replace(/,\s*\]/, ']')) }
  return { main: /^main = "(.*)"/m.exec(s)[1], common: !/^common = false/m.test(s), profiles: list('profiles'), families: list('families'), not: list('not_for'), fits: !/^(languages|linker|binder|settings|\[settings)\b/m.test(s) } }
// Made for another chip; one that needs a timer, which the simulator has only for chips with tasking (it passes in simavr); and those too large for 2 KB of RAM, which ada-machine leaves out too (families/avr.toml)
const OTHER = ['own_fault_handler_tca', 'own_fault_handler_avr', 'bit_arrays', 'contracts_interfaces', 'contracts_numerics', 'contracts_strings'].map(t => 'uno-' + t)
let bad = 0
const one = async (kit, test, library, exec) => {
  const s = spec(test), leaf = KITS[kit].runtime, [, profile, family] = /^(light_tasking|light|embedded)_(.*)$/.exec(leaf), tasks = profile !== 'light' ? 'tasking' : 'no_tasking', core = { rp2040: 'cortexm', avr: 'avr', esp32c3: 'riscv' }[family]
  const dirs = [`${T}/${test}`, ...[family, core, profile, tasks].map(d => `${T}/${test}/${d}`), ...(s.common ? [T + '/common', T + '/signal_none'] : [])].filter(has), app = {}
  for (const d of dirs) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] ??= readFileSync(`${d}/${f}`)
  if (Object.values(app).some(t => /^\s*with Nowhere;/im.test(t))) app['nowhere.ads'] = readFileSync(T + '/nowhere/default/nowhere.ads')   // an address without memory
  app['main.adb'] = Buffer.from(`with ${s.main};\nprocedure Main is\nbegin\n   ${s.main};\nend Main;\n`)
  const o = `${W}/out/${kit}-${test}`; mkdirSync(o, { recursive: true }); let r
  try { r = await build({ kit, app, library, exec }) } catch (e) { bad++; return console.log(`FAIL  ${kit}-${test}: ${e.tool}: ${(e.problems ? JSON.stringify(e.problems) : e.message).slice(0, 1200)}`) }
  writeFileSync(o + '/main.elf', r.elf)
  const x = await new Promise(go => execFile('python3', [here + '/simulate.py', R, leaf, test, o + '/main.elf'], { env, timeout: 100000 }, (e, out, err) => go({ e, out, err }))), none = /not simulated: (.*)/.exec(x.err)
  if (x.e && !none) bad++
  console.log(none ? `-     ${kit}-${test}: ${none[0]}` : `${x.e ? 'FAIL ' : 'ok   '} ${kit}-${test}: ${x.out.trim().split('\n').at(-1)} checks; flash ${r.flash}, RAM ${r.ram}${x.e ? '\n' + x.err.slice(0, 1500) : ''}`)
}
for (const kit of Object.keys(KITS)) {
  const [, profile, family] = /^(light_tasking|light|embedded)_(.*)$/.exec(KITS[kit].runtime)
  const mine = readdirSync(T).filter(t => { if (!has(`${T}/${t}/test.toml`)) return false; const s = spec(t); return s.fits && !OTHER.includes(`${kit}-${t}`) && !s.not?.some(n => n === family || n === profile) && (s.profiles ?? [profile]).includes(profile) && (s.families ?? [family]).includes(family) && (!only.length || only.includes(kit) || only.includes(`${kit}-${t}`)) })
  if (!mine.length) continue
  const library = unpack(gunzipSync(readFileSync(`${dist}/${kit}.pack.gz`))), { exec, close } = await pool(dist, Object.fromEntries(library.map), 2), next = async () => { for (let t; (t = mine.shift());) await one(kit, t, library, exec) }
  await Promise.all([next(), next()]); await close()
}
process.exitCode = bad ? 1 : 0
