// SPDX-License-Identifier: AGPL-3.0-or-later
// Reads what the IDE says about the runtimes from the runtimes themselves (compiler/*.pack.gz) and writes data/runtimes.json.
// Sizes and what works come from the compiler of the IDE, run here on the programs in runtime-programs.mjs.
// Usage: node tools/build-runtimes.mjs      Run it after a pack or the compiler has changed; test/runtimes.test.mjs fails until then.
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { load, pool } from '../experiments/browser-compiler/node-pool.mjs'
import { build, KITS, CompileError, Misfit } from '../src/compiler/driver.js'
import { unpack } from '../src/compiler/tools.js'
import { EMPTY, TASK, PROGRAMS } from './runtime-programs.mjs'

export const compilerFolder = fileURLToPath(new URL('../compiler', import.meta.url)), dataFile = fileURLToPath(new URL('../data/runtimes.json', import.meta.url))
const latin = b => Buffer.from(b).toString('latin1'), code = s => s.replace(/--.*$/gm, '')
const found = (re, s, what) => { const m = re.exec(s); if (!m) throw new Error(`${what} not found`); return m }

/** A pack without its libraries: { 's-memory.adb': text } of the runtime. */
const sources = library => Object.fromEntries([...library.map].filter(([f]) => /^\/rts\/.*\.(ad[bsc]|ali)$/.test(f)).map(([f, b]) => [f.slice(5), latin(b)]))

/** Restrictions in force: those of System, and those a profile stands for. */
function restrictions(rts) {
  const text = code(rts['system.ads'].split(/^package System/m)[0]), all = [...text.matchAll(/pragma\s+Restrictions\s*\(([^)]+)\)/g)].map(m => m[1].trim().replace(/\s+/g, ' '))
  const profile = /pragma\s+Profile\s*\((\w+)\)/.exec(text)?.[1]
  if (profile) {
    const info = code(rts['s-rident.ads']).split(/Profile_Info\s*:/)[1], [, set, value] = found(new RegExp(`\\b${profile}\\s*(?:\\|\\s*\\w+\\s*)*=>\\s*\\(Set\\s*=>\\s*\\(([^)]*)\\),\\s*Value\\s*=>\\s*\\(([^)]*)\\)`), info, 'profile ' + profile)
    const values = Object.fromEntries([...value.matchAll(/(\w+)\s*=>\s*(\d+)/g)].map(m => [m[1], m[2]]))
    for (const [, name] of set.matchAll(/(\w+)\s*=>\s*True/g)) all.push(/^Max_/.test(name) ? `${name} => ${values[name]}` : name)
  }
  return { profile: profile || null, restrictions: [...new Set(all)].sort() }
}

// Packages the compiler or other packages need, and one whose bodies are not in the library (Ada.Calendar.Delays).
const INTERNAL = /^(gnat|ada\.numerics\.aux.*|ada\.strings\..*(superbounded|\.aux|\.utils)|ada\.strings\.superbounded|ada\.exceptions\.(last_chance_handler|is_null_occurrence)|ada\.calendar\.delays|ada\.containers\.(helpers|prime_numbers|(hash_tables|red_black_trees)(\..*)?)|gnat\.secure_hashes(\..*)?)$/, PUBLIC = /^(ada|interfaces|gnat)\b|^system\.(address_to_access_conversions|machine_code|multiprocessors|storage_elements)$/
/** The packages for programs, as their sources spell them. Left out: those that only hold other packages, and those the runtime was not compiled with. */
function packages(rts) {
  const out = []
  for (const [f, ali] of Object.entries(rts)) {
    const unit = /\.ali$/.test(f) && /^U (\S+)%s\s+(\S+)/m.exec(ali); if (!unit || !PUBLIC.test(unit[1]) || INTERNAL.test(unit[1])) continue
    const text = code(rts[unit[2]] || ''), name = new RegExp(`\\b(package|procedure|function)\\s+(${unit[1].replaceAll('.', '\\.')})\\b`, 'i').exec(text); if (!name) throw new Error(`no name in ${unit[2]}`)
    if (/\bprivate\s+(generic\b[^]*)?$/.test(text.slice(0, name.index))) continue                   // only for the package it belongs to
    if (name[1].toLowerCase() === 'package' && !/\b(type|subtype|function|procedure|constant|exception|package\s+\w+\s+is|is\s+new)\b/i.test(text.slice(name.index + name[0].length))) continue
    out.push(name[2])
  }
  return out.sort()
}

const GPL3 = 'GPL-3.0-or-later WITH GCC-exception-3.1', LICENCES = [
  [GPL3, t => (/version 3/.test(t) && /GCC Runtime Library Exception/.test(t)) || /SPDX-License-Identifier: GPL-3\.0-or-later WITH GCC-exception-3\.1/.test(t)], ['GPL-2.0-or-later with the older GNAT exception', t => /General Public License/.test(t) && /special exception/.test(t)],
  ['from the Ada Reference Manual, free to copy', t => /Ada Reference Manual/.test(t)], ['without a notice', () => true]]
/** What the files say about their licence: { licence: number of files }. */
function licences(rts) {
  const out = {}
  for (const [f, s] of Object.entries(rts)) if (!f.endsWith('.ali')) { const t = s.slice(0, 6000).replace(/\s*--\s*/g, ' ').replace(/\s+/g, ' '), [name] = LICENCES.find(([, is]) => is(t)); out[name] = (out[name] || 0) + 1 }
  return Object.fromEntries(Object.entries(out).sort((a, b) => b[1] - a[1]))
}

/** What happens after an exception nobody handles, as the runtime's sources have it. report: the place in the source, or the name of the exception. */
function failure(rts) {
  const last = code(rts['a-elchha.adb']), report = /" at "[^]*Put \(Msg\)/.test(last) ? 'place' : /Put_Name \(Except\.Id\)[^]*Except\.Msg/.test(last) ? 'name' : null
  if (!report || !/System\.Console\.Put/.test(last) || !/System\.Machine_Reset\.Stop;\s*end/.test(last)) throw new Error('unknown last chance handler')
  if (!/Restart_On_Fault : constant Boolean :=\s+Cfg\.Restart_On_Fault;/.test(rts['rts_config.ads']) || !/if Rts_Config\.Restart_On_Fault then[^]*(wfi|rjmp 1b)/.test(rts['s-macres.adb'])) throw new Error('unknown end of a program')
  return { report, then: setting(rts, 'Restart_On_Fault') === 'True' ? 'restart' : 'stop' }
}

/** A setting of the runtime: the value that its Rts_Config names, else that of the crate's configuration; null if it has none. */
function setting(rts, name) {
  const at = re => re.exec(code(rts['rts_config.ads']))?.[1].trim(), own = Object.keys(rts).find(f => /_config\.ads$/.test(f) && f !== 'rts_config.ads')
  const value = at(new RegExp(`\\b${name} : constant(?: Boolean)? :=([^;]+);`)); if (value === undefined) return null
  return value === `Cfg.${name}` ? found(new RegExp(`\\b${name} : constant(?: \\w+)? := ([^;]+);`), rts[own], name)[1] : value
}

/** The timer behind delays and Ada.Real_Time: number of the alarm of the RP2040, or SYSTIMER of the ESP32-C3. */
function timer(rts) {
  const text = code(rts['s-bbalar.adb']), n = /Alarm_Interrupt : constant := (\d);/.exec(rts['s-bbmcpa.ads'] || '')?.[1]
  if (n && text.includes(`Alarm_${n} := `)) return +n
  if (/Base : constant := 16#6002_3000#;[^]*TARGET0_LO/.test(text)) return 'SYSTIMER'
  throw new Error('unknown timer')
}

/** Everything about one kit. exec: see build in src/compiler/driver.js */
export async function describe(kit, library, exec) {
  const b = KITS[kit], rts = sources(library), conf = rts[Object.keys(rts).find(f => /_config\.ads$/.test(f) && f !== 'rts_config.ads')], text = n => found(new RegExp(`\\b${n} : constant String := "([^"]+)"`), conf, n)[1]
  /** A number of the settings; null if there is none. The runtime for AVR makes some of the size of the RAM. */
  const num = n => {
    const v = setting(rts, n); if (v === null) return null; if (/^\d+$/.test(v)) return +v
    const ram = +found(/RAM_Size\s+: constant := (\d+);/, code(rts['avr_device.ads']), 'the size of the RAM')[1], [, part, most] = found(/^\(if Cfg\.\w+ >= 0 then[^]*else Integer'Min \(AVR_Device\.RAM_Size \/ (\d+), (\d+)\)\)$/, v, n)
    if (ram < 1024 || found(new RegExp(`\\b${n} : constant := ([^;]+);`), conf, n)[1] !== '-1') throw new Error(`${n}: ${v}`); return Math.min(ram / part, most)
  }
  const units = new Map(), run = app => build({ kit, app, library, exec, units })
  const compiled = Symbol(), compileOnly = (tool, ...a) => { if (tool === 'gnatbind') throw compiled; return exec(tool, ...a) }
  /** -> { works, why }: why names the restrictions and missing packages (or files of the runtime) the compiler gives as reasons. */
  const attempt = async (id, app, link) => {
    const why = l => [...new Set(l.map(p => p.rule).filter(Boolean))]
    try {
      const r = await build({ kit, app, library, exec: link ? exec : compileOnly, units }), never = r.problems.filter(p => /this handler can never be entered/.test(p.msg))
      // A check that is there names its source file for the report.
      return id === 'checks' ? { works: latin(r.image).includes('main.adb'), why: [] } : { works: !never.length, why: why(never) }
    } catch (e) { if (e === compiled) return { works: true, why: [] }; if (e instanceof CompileError) return { works: false, why: why(e.problems) }; if (e instanceof Misfit) return { works: false, why: [] }; throw e }
  }
  // Linking takes longest. So what compiles is linked in one go, and program by program only if that fails.
  const list = Object.entries(PROGRAMS).flatMap(([id, l]) => l.map((app, i) => ({ id, i, app }))), judge = (x, link) => attempt(x.id, x.app, link).then(r => Object.assign(x, r))
  await Promise.all(list.map(x => judge(x, /^(checks|propagation)$/.test(x.id))))
  const good = list.filter(x => x.works), all = {}, names = good.map(x => `Try_${x.id}_${x.i}`)
  good.forEach((x, k) => { for (const [f, text] of Object.entries(x.app)) all[f.replace(/^main/, names[k].toLowerCase()).replace(/^w\./, `w_${names[k].toLowerCase()}.`)] = text.replace(/\bMain\b/g, names[k]).replace(/\bW\b/g, 'W_' + names[k]) })
  all['main.adb'] = `${names.map(n => `with ${n};\n`).join('')}procedure Main is\nbegin\n${names.map(n => `   ${n};\n`).join('')}end Main;\n`
  try { await run(all) } catch (e) { if (!(e instanceof Misfit)) throw e; await Promise.all(good.map(x => judge(x, true))) }
  const works = Object.fromEntries(Object.keys(PROGRAMS).map(id => {
    const l = list.filter(x => x.id === id); if (l.some(x => x.works !== l[0].works)) throw new Error(`${kit}: the programs for "${id}" differ: ${JSON.stringify(l.map(x => [x.works, x.why]))}`)
    return [id, l[0].works || { why: [...new Set(l.flatMap(x => x.why))].sort() }]
  }))
  const size = async app => { const { flash, ram } = await run(app); return { flash, ram } }, offered = packages(rts)
  await run({ 'main.adb': `${offered.map(n => `with ${n};\n`).join('')}procedure Main is\nbegin\n   null;\nend Main;\n` })       // all of them can be used
  const tasks = works.tasks === true
  return {
    crate: text('Crate_Name'), version: text('Crate_Version'), licences: licences(rts),
    ...restrictions(rts), works, frees: !/procedure Free \(Ptr : System\.Address\) is\s+pragma Unreferenced \(Ptr\);\s+begin\s+null;/.test(code(rts['s-memory.adb'])), failure: failure(rts), packages: offered,
    // MHz that the start code sets the processor to; null: the runtime leaves the clock alone
    clock: num('CPU_MHz') || num('SYSCLK_MHz') || (setting(rts, 'SYSCLK_MHz') === null ? null : +found(/Default_MHz\s+: constant := (\d+);/, rts['s-bbmcpa.ads'], 'the clock')[1]),
    alarm: tasks ? timer(rts) : null, cores: num('Max_CPUs') || 1, console: num('Console_Size'), probe: kit !== 'uno',       // probe: SEGGER RTT works with this processor
    stacks: { main: b.stack ?? null, secondary: num('Secondary_Stack_Size'), ...(tasks && { task: num('Default_Task_Stack_Size'), interrupt: num('Interrupt_Stack_Size') }) },
    size: { empty: await size(EMPTY), ...(tasks && { task: await size(TASK) }) },
  }
}
let tools = null
export const kits = Object.keys(KITS)
/** The runtime of one kit as shipped, described. */
export async function describeShipped(kit) {
  const library = unpack(gunzipSync(fs.readFileSync(`${compilerFolder}/${kit}.pack.gz`))), { exec, close } = await pool(compilerFolder, Object.fromEntries(library.map), undefined, await (tools ||= load(compilerFolder)))
  try { return await describe(kit, library, exec) } finally { await close() }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const out = Object.fromEntries(kits.map(k => [k])), left = [...kits]      // two at a time, each with a pool of its own
  await Promise.all([1, 2].map(async () => { for (let k; (k = left.shift());) out[k] = await describeShipped(k) }))
  fs.writeFileSync(dataFile, JSON.stringify(out, null, 1) + '\n'); console.log(`runtimes.json: ${kits.length} runtimes, ${(fs.statSync(dataFile).size / 1024).toFixed(0)} KB`)
}
