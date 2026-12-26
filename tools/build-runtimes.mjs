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
import { TARGETS } from '../src/platform/targets.js'
import { EMPTY, TASK, PROGRAMS } from './runtime-programs.mjs'

export const compilerFolder = fileURLToPath(new URL('../compiler', import.meta.url)), dataFile = fileURLToPath(new URL('../data/runtimes.json', import.meta.url))
const latin = b => Buffer.from(b).toString('latin1'), code = s => s.replace(/--.*$/gm, '')
const found = (re, s, what) => { const m = re.exec(s); if (!m) throw new Error(`${what} not found`); return m }

/** A pack without its libraries: { 's-memory.adb': text } of the runtime. */
const sources = library => Object.fromEntries([...library.map].filter(([f]) => /^\/rts\/.*\.(ad[bsc]|ali)$/.test(f)).map(([f, b]) => [f.slice(5), latin(b)]))

/** Restrictions in force: those of System and of the configuration file, and those a profile stands for. */
function restrictions(rts, configured) {
  const text = code(rts['system.ads'].split(/^package System/m)[0]) + (configured ? code(rts['gnat.adc']) : ''), all = [...text.matchAll(/pragma\s+Restrictions\s*\(([^)]+)\)/g)].map(m => m[1].trim().replace(/\s+/g, ' '))
  const profile = /pragma\s+Profile\s*\((\w+)\)/.exec(text)?.[1]
  if (profile) {
    const info = code(rts['s-rident.ads']).split(/Profile_Info\s*:/)[1], [, set, value] = found(new RegExp(`\\b${profile}\\s*(?:\\|\\s*\\w+\\s*)*=>\\s*\\(Set\\s*=>\\s*\\(([^)]*)\\),\\s*Value\\s*=>\\s*\\(([^)]*)\\)`), info, 'profile ' + profile)
    const values = Object.fromEntries([...value.matchAll(/(\w+)\s*=>\s*(\d+)/g)].map(m => [m[1], m[2]]))
    for (const [, name] of set.matchAll(/(\w+)\s*=>\s*True/g)) all.push(/^Max_/.test(name) ? `${name} => ${values[name]}` : name)
  }
  return { profile: profile || null, restrictions: [...new Set(all)].sort() }
}

// Packages the compiler or other packages need, and one whose bodies are not in the library (Ada.Calendar.Delays).
const INTERNAL = /^(gnat|ada\.numerics\.aux.*|ada\.strings\.superbounded|ada\.exceptions\.last_chance_handler|ada\.calendar\.delays)$/, PUBLIC = /^(ada|interfaces|gnat)\b|^system\.(address_to_access_conversions|machine_code|multiprocessors|storage_elements)$/
/** The packages for programs, as their sources spell them. Left out: those that only hold other packages, and those the runtime was not compiled with. */
function packages(rts) {
  const out = []
  for (const [f, ali] of Object.entries(rts)) {
    const unit = /\.ali$/.test(f) && /^U (\S+)%s\s+(\S+)/m.exec(ali); if (!unit || !PUBLIC.test(unit[1]) || INTERNAL.test(unit[1])) continue
    const text = code(rts[unit[2]] || ''), name = new RegExp(`\\b(package|procedure|function)\\s+(${unit[1].replaceAll('.', '\\.')})\\b`, 'i').exec(text); if (!name) throw new Error(`no name in ${unit[2]}`)
    if (name[1].toLowerCase() === 'package' && !/\b(type|subtype|function|procedure|constant|exception|package\s+\w+\s+is|is\s+new)\b/i.test(text.slice(name.index + name[0].length))) continue
    out.push(name[2])
  }
  return out.sort()
}

const GPL3 = 'GPL-3.0-or-later WITH GCC-exception-3.1', LICENCES = [
  [GPL3, t => /version 3/.test(t) && /GCC Runtime Library Exception/.test(t)], ['GPL-2.0-or-later with the older GNAT exception', t => /General Public License/.test(t) && /special exception/.test(t)],
  ['from the Ada Reference Manual, free to copy', t => /Ada Reference Manual/.test(t)], ['without a notice', () => true]]
/** What the files say about their licence: { licence: number of files }. */
function licences(rts) {
  const out = {}
  for (const [f, s] of Object.entries(rts)) if (!f.endsWith('.ali')) { const t = s.slice(0, 6000).replace(/\s*--\s*/g, ' ').replace(/\s+/g, ' '), [name] = LICENCES.find(([, is]) => is(t)); out[name] = (out[name] || 0) + 1 }
  return Object.fromEntries(Object.entries(out).sort((a, b) => b[1] - a[1]))
}

/** What happens after an exception nobody handles, as the runtime's sources have it. */
function failure(rts, conf) {
  if (rts['a-elchha.adb']) {
    const text = rts['s-textio.adb'], report = /Text_IO : constant Text_IO_Kind := Semihosting;/.test(conf) && /System\.Semihosting\.Put \(C\)/.test(text) ? 'probe' : /putchar \(Character'Pos \(C\)\)/.test(text) ? 'uart' : null, stop = rts['s-macres.adb']
    if (!report || !/Machine_Reset\.Stop;/.test(rts['a-elchha.adb'])) throw new Error('unknown last chance handler')
    return { report, then: /16#E000_ED0C#[^]*16#05FA_0004#/.test(stop) ? 'restart' : found(/__gnat_exit/, stop, 'how the program stops') && 'stop' }
  }
  if (!/__gnat_last_chance_handler[^]*Console_FIFO\.Put[^]*Park;/.test(rts['a-except.adb']) || !/Console_FIFO_Size : constant :=\s+0;/.test(conf)) throw new Error('unknown last chance handler')
  return { report: null, then: 'sleep' }
}

/** Everything about one kit. exec: see build in src/compiler/driver.js */
export async function describe(kit, library, exec) {
  const b = KITS[kit], rts = sources(library), conf = Object.entries(rts).filter(([f]) => /_config\.ads$/.test(f)).map(([, s]) => s).find(s => /Crate_Version/.test(s)) || '', num = n => +found(new RegExp(`\\b${n} : constant :=\\s+(\\d+);`), conf, n)[1], text = n => /Crate_Version/.test(conf) && found(new RegExp(`\\b${n} : constant String := "([^"]+)"`), conf, n)[1]
  const units = new Map(), run = app => build({ kit, app, library, exec, units }), t = TARGETS.find(x => x.id === b.board)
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
  const kernel = rts['s-bbbosu.adb'], tasks = works.tasks === true, pico = b.board === 'pico', sec = code(rts['s-parame.ads'])
  return {
    crate: (text('Crate_Name') || t.bare.split(' ')[0]).toLowerCase(), version: text('Crate_Version') || t.bare.split(' ')[1], licences: licences(rts),
    ...restrictions(rts, b.flags.some(f => /gnat\.adc/.test(f))), works, frees: !/procedure Free \(Ptr : System\.Address\) is\s+pragma Unreferenced \(Ptr\);\s+begin\s+null;/.test(code(rts['s-memory.adb'])), failure: failure(rts, conf), packages: offered,
    // MHz that Setup_Clocks makes of the crystal, called by the start code; null: the runtime leaves the clock alone
    clock: pico && rts['setup_clocks.adb'] ? num('XOSC_Frequency') / num('PLL_Sys_Reference_Div') * num('PLL_Sys_VCO_Multiple') / num('PLL_Sys_Post_Div_1') / num('PLL_Sys_Post_Div_2') / 1e6 : null,
    alarm: kernel ? +found(/Time_Base : constant Time_Base_Kind := ALARM(\d);/, conf, 'the alarm')[1] : null, cores: conf.includes('Max_CPUs :') ? num('Max_CPUs') : 1,
    stacks: { main: b.stack ?? null, secondary: +found(/Runtime_Default_Sec_Stack_Size : constant Size_Type := (\d+);/, sec, 'the secondary stack')[1], ...(tasks && { task: +found(/Default_Stack_Size : constant Size_Type := (\d+) \* 1024;/, sec, 'the stack of a task')[1] * 1024, interrupt: num('Interrupt_Stack_Size') }) },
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
  const out = {}; for (const k of kits) out[k] = await describeShipped(k)
  fs.writeFileSync(dataFile, JSON.stringify(out, null, 1) + '\n'); console.log(`runtimes.json: ${kits.length} runtimes, ${(fs.statSync(dataFile).size / 1024).toFixed(0)} KB`)
}
