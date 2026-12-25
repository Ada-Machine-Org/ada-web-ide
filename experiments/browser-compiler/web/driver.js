// SPDX-License-Identifier: AGPL-3.0-or-later
// From Ada sources to an image for a board: compile what the main procedure needs, bind, link.
// exec(tool, args, inputs, outputs) -> { code, out, files, memory } runs one tool, wherever that is.
// This is glue for an experiment. In the product, build logic is to be Ada like the rest of the business logic (see PLAN.md).
import { segments, flat, uf2, hex, checkBoot2 } from './image.js'

export const BOARDS = {
  pico: {
    triple: 'thumbv6m-none-eabi', cpu: 'cortex-m0plus', flags: ['-Os'], rtsFlags: ['-O2', '-gnatp', '-gnatn2'],
    link: ['-L/ld', '-T/ld/common-ROM.ld', '--defsym=__aeabi_unwind_cpp_pr0=0', '--defsym=__aeabi_unwind_cpp_pr1=0'],   // no exceptions are propagated
    start: ['/ld/start-rom.o', '/ld/boot2-w25qxx.o'], libs: ['/ld/libgcc.a', '/ld/libc.a'],
  },
  uno: {
    triple: 'avr', cpu: 'atmega328p', flags: ['-Os', '-gnatp', '-gnatec=/rts/gnat.adc'],
    rtsFlags: ['-Os', '-gnatp', '-gnatVn', '-gnatn2', '-gnateDMCU=atmega328p', '-gnatec=/rts/gnat.adc'],
    link: ['-T/ld/avr5.ld'], start: ['/ld/crtatmega328p.o', '/ld/ada_u32_img.o', '/ld/sei.o'], libs: ['/ld/libgcc.a', '/ld/libc.a', '/ld/libm.a', '/ld/libatmega328p.a'],
  },
}
const dec = new TextDecoder()
export const compileArgs = (b, flags, path) => [`--target=${b.triple}`, `-mcpu=${b.cpu}`, '-c', '-emit-llvm', ...flags, '-nostdinc', '-I/app', '-I/lib', '-I/rts', path]
/** Units an .ali file says are used: names of the files to compile for them. */
export const needs = ali => [...dec.decode(ali).matchAll(/^[WZ] \S+\s+(\S+\.ad[sb])\s/gm)].map(m => m[1])

/** app: { file: text }, library: Files with /lib, /rts and /ld. step(text, done, known) reports progress. */
export async function build({ board, app, library, exec, step = () => {}, main = 'main' }) {
  const b = BOARDS[board], t0 = performance.now(), objects = new Map(), alis = {}, log = [], times = {}; let memory = 0
  const inputs = Object.fromEntries(Object.entries(app).map(([f, s]) => [`/app/${f}`, s]))
  const where = f => app[f] !== undefined ? '/app/' + f : library.get('/lib/' + f) ? '/lib/' + f : null
  const tool = async (t, args, ins, outs) => {
    const r = await exec(t, args, ins, outs); memory = Math.max(memory, r.memory)
    if (r.code) throw Object.assign(new Error(r.trap || r.out || `${t} ended with ${r.code}`), { out: r.out, tool: t }); if (r.out.trim()) log.push(r.out.trim()); return r
  }
  // The closure, as wide as exec allows: every finished unit names the ones to compile next.
  const seen = new Set()
  const compile = async f => {
    const base = f.slice(0, -4), r = await tool('gnat1', compileArgs(b, [...b.flags, '-gnatws'], where(f)), inputs, [`/${base}.ali`, `/${base}.bc`])
    alis[`/${base}.ali`] = r.files[`/${base}.ali`]; objects.set(`/${base}.bc`, r.files[`/${base}.bc`]); step(`Compile ${base}`, objects.size, seen.size)
    await Promise.all(needs(alis[`/${base}.ali`]).map(visit))
  }
  const visit = n => { const body = n.slice(0, -1) + 'b', f = where(body) ? body : where(n) ? n : null; if (f && !seen.has(f)) { seen.add(f); return compile(f) } }
  seen.add(main + '.adb'); await compile(main + '.adb'); times.compile = performance.now() - t0

  step('Bind'); const t1 = performance.now()
  const bound = await tool('gnatbind', ['-F', '-nostdlib', '-nostdinc', '-I/', '-I/app', '-I/lib', '-I/rts', main + '.ali', '-o', 'b__main.adb'], { ...inputs, ...alis }, ['/b__main.ads', '/b__main.adb'])
  const bm = await tool('gnat1', compileArgs(b, ['-gnatA', '-gnatws', ...b.flags.slice(0, 2)], '/b__main.adb'), { ...inputs, ...bound.files }, ['/b__main.bc'])
  objects.set('/b__main.bc', bm.files['/b__main.bc']); times.bind = performance.now() - t1

  // Sorted: units finish in any order, and the image must not depend on it.
  step('Link'); const t2 = performance.now()
  const elf = (await tool('ld.lld', ['--gc-sections', ...b.link, '--lto-O2', `-plugin-opt=mcpu=${b.cpu}`, ...b.start, ...[...objects.keys()].sort(), '--start-group', '/ld/libgnat.a', ...b.libs, '--end-group', '-o', '/main.elf'], Object.fromEntries(objects), ['/main.elf'])).files['/main.elf']
  times.link = performance.now() - t2; times.all = performance.now() - t0
  const segs = segments(elf), image = flat(segs)
  if (board === 'pico' && !checkBoot2(image)) throw new Error('boot2 checksum is wrong: the Pico would not start this image')
  const flash = segs.reduce((s, x) => s + x.data.length, 0), ram = segs.filter(x => board === 'pico' ? x.vaddr >= 0x20000000 : x.vaddr >= 0x800000).reduce((s, x) => s + x.memsz, 0)
  return { elf, image, file: board === 'pico' ? uf2(image) : hex(image), name: board === 'pico' ? 'main.uf2' : 'main.hex', flash, ram, units: objects.size, times, memory, log }
}
