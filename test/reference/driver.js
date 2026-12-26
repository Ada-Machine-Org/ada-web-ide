// SPDX-License-Identifier: AGPL-3.0-or-later
// From Ada sources to an image for a board: compile what the main procedure needs, bind, link.
// exec(tool, args, inputs, outputs) -> { code, out, files, memory } runs one tool, wherever that is.
// This is glue. In the product, build logic is to be Ada like the rest of the business logic (see PLAN.md).
import { stackFrames, segments, flat, uf2, hex, checkBoot2 } from './image.js'
import { fileName } from '../../src/platform/names.js'
import { load } from '../../src/core/ada.js'

// 32-bit loads and stores are atomic on this core, which LLVM assumes only when told so.
const PICO = {
  board: 'pico', triple: 'thumbv6m-none-eabi', cpu: 'cortex-m0plus', features: ['-matomics-32'], flags: ['-Os'], rtsFlags: ['-O2', '-gnatp', '-gnatn2'],
  stack: 2048,                                     // what common-ROM.ld reserves for the main program
  link: ['-L/ld', '-T/ld/common-ROM.ld', '--defsym=__aeabi_unwind_cpp_pr0=0', '--defsym=__aeabi_unwind_cpp_pr1=0'],   // no exceptions are propagated
  start: ['/ld/start-rom.o', '/ld/boot2-w25qxx.o'], libs: ['/ld/libgnat.a', '/ld/libgcc.a', '/ld/libc.a'],
}
// Tasking: its library comes first, because it replaces a few parts of the plain one.
/** What the browser can build for: a board with one runtime. Each has its own library, <name>.pack.gz in compiler/. */
export const KITS = {
  pico: PICO,
  'pico-tasking': { ...PICO, tasks: true, link: [...PICO.link, '--undefined=first_thread_table', '--undefined=__gnat_running_thread_table'], libs: ['/ld/libgnarl.a', ...PICO.libs] },
  uno: {
    board: 'uno', triple: 'avr', cpu: 'atmega328p', flags: ['-Os', '-gnatp', '-gnatec=/rts/gnat.adc'],
    rtsFlags: ['-Os', '-gnatp', '-gnatVn', '-gnatn2', '-gnateDMCU=atmega328p', '-gnatec=/rts/gnat.adc'],
    link: ['-T/ld/avr5.ld'], start: ['/ld/crtatmega328p.o', '/ld/ada_u32_img.o', '/ld/sei.o'], libs: ['/ld/libgnat.a', '/ld/libgcc.a', '/ld/libc.a', '/ld/libm.a', '/ld/libatmega328p.a'],
  },
  // The boot ROM loads the whole program into RAM (experiments/esp32c3). Its core has no atomic instructions; plain loads and stores are atomic there.
  esp32c3: {
    board: 'esp32c3', triple: 'riscv32-unknown-none-elf', cpu: 'generic-rv32', features: ['-mm', '-mc', '-mforced-atomics'], flags: ['-Os'], rtsFlags: ['-O2', '-gnatp', '-gnatn2'],
    stack: 8192, link: ['-T/ld/esp32c3-ram.ld'], start: ['/ld/start.o'], libs: ['/ld/libgnat.a', '/ld/libgcc.a'],
  },
}
/** The kit for a target of the IDE under a runtime profile, or null: the compiler has no runtime for the others yet. */
export const kitFor = (target, profile) => ({ 'pico/light': 'pico', 'pico/light-tasking': 'pico-tasking', 'uno/light': 'uno', 'esp32c3/light': 'esp32c3' })[`${target}/${profile}`] || null
const dec = new TextDecoder()
export const compileArgs = (b, flags, path, more = []) => [`--target=${b.triple}`, `-mcpu=${b.cpu}`, ...(b.features || []), '-c', '-emit-llvm', ...flags, '-nostdinc', '-I/app', ...more, '-I/lib', '-I/rts', path]
/** Units an .ali file says are used: names of the files to compile for them. */
export const needs = ali => [...dec.decode(ali).matchAll(/^[WZ] \S+\s+(\S+\.ad[sb])\s/gm)].map(m => m[1])

// With -g the ELF file says which line each subprogram comes from, for its costs (src/platform/costs.js). The image is the same without.
// The project's units get GNAT's usual warnings, but not the one on GNAT's own units: boards for the Uno need one.
/** What GNAT printed, as { file, line, col, severity, msg }. A message's further lines carry the same place. */
export function messages(text) {
  const out = []
  for (const l of text.split('\n')) {
    const m = /^(?:.*\/)?([^\/:\s]+\.ad[sb]):(\d+):(\d+): (?:(error|warning|info|low|medium|high|\(style\)): )?(.*)$/.exec(l); if (!m) continue
    const p = { file: m[1], line: +m[2], col: +m[3], severity: !m[4] || m[4] === 'error' ? 'error' : 'warning', rule: rule(m[5]), msg: m[5].replace(/ \[(-gnat[^\]]*|enabled by default|restriction warning|warning-as-error)\]/g, '') }, last = out.at(-1)
    if (last && last.file === p.file && last.line === p.line && last.col === p.col && last.severity === p.severity) { last.msg += ', ' + p.msg; if (!last.rule || (p.rule && /^s-/.test(last.rule))) last.rule = p.rule } else out.push(p)
  }
  // A unit the runtime does not have is reported where the program starts; the chain of units that led to it comes with the message.
  return out.map(p => { const by = /is not a predefined library unit/.test(p.msg) && [...p.msg.matchAll(/"([^"\s]+) \((spec|body)\)" depends on/g)].at(-1); if (!p.rule) delete p.rule; return { ...p, msg: plain(p.msg), ...(by && { by: fileName(by[1], by[2]) }) } })
}
/** What in the runtime a message is about: a restriction, a package it does not have, or a file of its own that is missing. */
const rule = msg => (/violation of (?:implicit )?restriction "?(\w+)/i.exec(msg) || /pragma Restrictions \((\w+)\) in effect/.exec(msg) || /^"([^"]+)" is not a predefined library unit/.exec(msg) || /^file (s-\w+)\.ads not found/.exec(msg))?.[1]
// The IDE shows neither line numbers nor the runtime's files.
const plain = msg => /configurable run-time mode|violation of restriction .* at \S*(gnat\.adc|system\.ads)/i.test(msg) ? 'the runtime of this board does not support this' : msg.replace(/^"([^"]+)" is not a predefined library unit.*$/, 'the runtime of this board has no $1').replace(/( (defined|declared))? at (line \d+|[^\s:]+\.ad[sb]:\d+(:\d+)?)/g, '')
/** The program has errors: `problems` has them all. Anything else that goes wrong is an ordinary Error. */
export class CompileError extends Error { constructor(problems) { super(`${problems.length} compiler errors`); this.problems = problems } }
/** The program cannot work as it is, but no line is to blame. */
export class Misfit extends Error { constructor(msg, title = 'Too large') { super(msg); this.title = title } }
/** What a tool said without a usual place, as problems of the program; null if it is not about the program. */
export function explain(out, app) {
  const at = (file, msg) => ({ file, line: Math.max(1, app[file].split('\n').findIndex(l => /^\s*(private\s+)?(package|procedure|function|generic)\b/i.test(l)) + 1), col: 1, severity: 'error', msg })
  const spec = /cannot generate code for file (\S+) \(package spec\)/.exec(out)?.[1]; if (app[spec] !== undefined) return [at(spec, 'this package needs a body')]
  const bug = /GNAT BUG DETECTED[^]*?Error detected at (?:\S*\/)?([^\/:\s]+):(\d+):(\d+)/.exec(out); if (bug && app[bug[1]] !== undefined) return [{ file: bug[1], line: +bug[2], col: +bug[3], severity: 'error', msg: 'the compiler fails on this with an internal error; that is a fault of the compiler, so try to write it differently' }]
  if (/Elaboration circularity detected/.test(out)) {
    const units = [...new Set([...out.matchAll(/unit "([^"\s]+) \((spec|body)\)"/g)].map(m => fileName(m[1], m[2])))].filter(f => app[f] !== undefined)
    if (units.length) return [at(units[0], `the packages need each other already while the program starts: ${[...new Set(units.map(f => f.slice(0, -4)))].join(', ')}`)]
  }
  return null
}

/**
 * app: { file: text }, library: Files with /lib, /rts and /ld. step(text, done, known) reports progress.
 * Every unit of app is compiled, also those the program does not use; only what it uses is linked.
 * units: a Map kept between builds of the same kit, for crate units, which do not change.
 * crates: [{ name, id, files: { file: bytes }, switches }] from an index; only the units that are needed get compiled.
 */
export async function build({ kit, app, library, exec, step = () => {}, main = 'main', units = new Map(), crates = [] }) {
  const b = KITS[kit], board = b.board, t0 = performance.now(), objects = new Map(), alis = {}, problems = [], times = {}; let memory = 0
  const inputs = Object.fromEntries(Object.entries(app).map(([f, s]) => [`/app/${f}`, s]))
  const extra = new Map(crates.flatMap(c => Object.keys(c.files).map(f => [f, c]))), more = extra.size ? ['-I/crates'] : [], plan = crates.map(c => `${c.name}@${c.id}`).join()
  for (const [f, c] of extra) inputs['/crates/' + f] = c.files[f]
  const where = f => app[f] !== undefined ? '/app/' + f : extra.has(f) ? '/crates/' + f : library.get('/lib/' + f) ? '/lib/' + f : null
  const tool = async (t, args, ins, outs) => {
    const r = await exec(t, args, ins, outs); memory = Math.max(memory, r.memory)
    if (r.code) throw Object.assign(new Error(r.trap || r.out || `${t} ended with ${r.code}`), { out: r.trap ? '' : r.out, tool: t }); return r
  }
  // The closure, as wide as exec allows: every finished unit names the ones to compile next.
  let broken = null
  const seen = new Set(), keep = ![...Object.keys(app), ...extra.keys()].some(f => library.get('/lib/' + f) || library.get('/rts/' + f)) && !Object.keys(app).some(f => extra.has(f))   // unless the project replaces one
  const note = l => { for (const p of l) { const f = p.by || p.file; if (extra.has(f) && app[f] === undefined) p.crate = extra.get(f).name } for (const p of l) if (!problems.some(q => q.file === p.file && q.line === p.line && q.col === p.col && q.msg === p.msg)) problems.push(p) }
  const compile = async f => {
    const base = f.slice(0, -4), own = app[f] !== undefined, crate = !own && extra.get(f), key = crate ? `${plan}/${f}` : f; let r = !own && keep ? units.get(key) : null
    if (!r) try { r = await tool('gnat1', compileArgs(b, [...b.flags, ...(own ? ['-g', '-gnatwI', '-gnatW8', '-gnat2022'] : [...(crate?.switches || []), '-gnatws'])], where(f), more), inputs, [`/${base}.ali`, `/${base}.bc`]) } catch (e) {
      if (!e.tool) throw e
      const l = messages(e.out); note(l); if (!l.some(p => p.severity === 'error')) { const x = explain(e.out, crate ? { [f]: dec.decode(crate.files[f]) } : app); if (x) note(x); else broken ||= e }
      return                              // the other units may have errors too: go on
    }
    if (own) note(messages(r.out)); else if (keep) units.set(key, r)
    alis[`/${base}.ali`] = r.files[`/${base}.ali`]; objects.set(`/${base}.bc`, r.files[`/${base}.bc`]); step(`Compile ${base}`, objects.size, seen.size)
    await Promise.all(needs(alis[`/${base}.ali`]).map(visit))
  }
  const visit = n => { const body = n.slice(0, -1) + 'b', f = where(body) ? body : where(n) ? n : null; if (f && !seen.has(f)) { seen.add(f); return compile(f) } }
  await Promise.all([main + '.adb', ...Object.keys(app)].map(visit)); times.compile = performance.now() - t0

  if (problems.some(p => p.severity === 'error')) throw new CompileError(problems)
  if (broken) throw broken
  const blame = p => p.catch(e => {
    const x = e.tool && explain(e.out, app); if (x) { note(x); throw new CompileError(problems) }
    const over = [...(e.out || '').matchAll(/will not fit in region '(\w+)': overflowed by (\d+) bytes/g)].map(m => [/data|ram/.test(m[1]) ? 'RAM' : 'flash', +m[2]])
    if (over.length) { const [what, n] = over.sort((a, b) => b[1] - a[1])[0]; throw new Misfit(`The program needs ${n.toLocaleString('en')} bytes more ${what} than there are.`) }
    const missing = [...new Set([...(e.out || '').matchAll(/undefined symbol: (\S+)/g)].map(m => m[1]))]
    if (missing.length) throw new Misfit(missing.some(s => /^__(sync|atomic)_/.test(s)) ? 'The program uses Atomic objects in a way this processor cannot do.' : `The library for this board does not contain ${missing.slice(0, 3).map(s => s.replace(/^_ada_/, '').replace(/(?<=\w)__/g, '.')).join(', ')}, which the program uses.`, 'Not available on this board')
    throw e
  })
  step('Bind'); const t1 = performance.now()
  const bind = (...extras) => blame(tool('gnatbind', ['-F', '-nostdlib', '-nostdinc', '-I/', '-I/app', ...more, '-I/lib', '-I/rts', main + '.ali', ...extras, '-o', 'b__main.adb'], { ...inputs, ...alis }, ['/b__main.ads', '/b__main.adb']))
  let bound = await bind(); const has = unit => new RegExp(`^\\s*--\\s+${unit}%`, 'm').test(dec.decode(bound.files['/b__main.ads']))
  // System.Multiprocessors alone needs the kernel but does not start it. System.Tasking.Protected_Objects does.
  if (b.tasks && has('system\\.os_interface') && !has('system\\.tasking')) bound = await bind('s-taprob.ali')
  const tasks = !!b.tasks && has('system\\.tasking')
  const bm = await tool('gnat1', compileArgs(b, ['-g', '-gnatA', '-gnatws', ...b.flags.slice(0, 2)], '/b__main.adb'), { ...inputs, ...bound.files }, ['/b__main.bc'])
  objects.set('/b__main.bc', bm.files['/b__main.bc']); times.bind = performance.now() - t1

  // Without tasks, protected objects or Ada.Real_Time nothing starts the kernel. Its library would still replace the secondary stack by that of a task that does not exist.
  const { link, libs } = b.tasks && !tasks ? PICO : b
  const used = new Set(['/b__main.bc']), use = n => { const base = '/' + n.slice(0, -4); if (used.has(base + '.bc') || !objects.has(base + '.bc')) return; used.add(base + '.bc'); needs(alis[base + '.ali']).forEach(use) }
  use(main + '.adb')
  // Sorted: units finish in any order, and the image must not depend on it.
  step('Link'); const t2 = performance.now()
  // GNAT LLVM numbers the alias tags of a type anew in every unit. Compared across units they say that a store and a load of one object are unrelated, and the store is lost.
  const elf = (await blame(tool('ld.lld', ['--gc-sections', ...link, '--lto-O2', '-mllvm', '-enable-tbaa=false', '-mllvm', '-stack-size-section', `-plugin-opt=mcpu=${b.cpu}`, ...b.start, ...[...used].sort(), '--start-group', ...libs, '--end-group', '-o', '/main.elf'], Object.fromEntries([...objects].filter(([f]) => used.has(f))), ['/main.elf']))).files['/main.elf']
  times.link = performance.now() - t2; times.all = performance.now() - t0
  const segs = segments(elf), done = { elf, frames: stackFrames(elf), stack: b.stack ?? null, tasks, units: used.size, times, memory, problems }
  if (board === 'esp32c3') { const image = (await load('esp')).exchange('image', null, elf).data; return { ...done, image, file: image, name: 'main.bin', flash: image.length, ram: segs.reduce((s, x) => s + x.memsz, 0) } }
  const image = flat(segs)
  if (board === 'pico' && !checkBoot2(image)) throw new Error('boot2 checksum is wrong: the Pico would not start this image')
  const flash = segs.reduce((s, x) => s + x.data.length, 0), ram = segs.filter(x => board === 'pico' ? x.vaddr >= 0x20000000 : x.vaddr >= 0x800000).reduce((s, x) => s + x.memsz, 0)
  return { ...done, image, file: board === 'pico' ? uf2(image) : hex(image), name: board === 'pico' ? 'main.uf2' : 'main.hex', flash, ram }
}
