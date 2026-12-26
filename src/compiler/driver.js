// SPDX-License-Identifier: AGPL-3.0-or-later
// From Ada sources to an image for a board: compile what the main procedure needs, bind, link.
// What runs when and with which options, and what the messages mean, is decided in Ada (ada/build/plans.ads); this runs the tools.
import { load } from '../core/ada.js'
import { planner, withTexts } from './planner.js'

/** What the browser can build for: { name: kit }, a board with one runtime. Each has its own library, <name>.pack.gz in compiler/. See ada/build/kits.ads. */
export const KITS = planner.call('kits')
/** The kit for a target of the IDE under a runtime profile, or null: the compiler has no runtime for the others yet. */
export const kitFor = (target, profile) => planner.call('kit_for', { target, profile })
export const compileArgs = (kit, flags, path, more = []) => planner.call('arguments', { kit, flags, path, more })
/** What GNAT printed, as { file, line, col, severity, msg, rule, by }; see ada/build/reports.ads. */
export const messages = text => planner.call('messages', text)
/** The program has errors: `problems` has them all. Anything else that goes wrong is an ordinary Error. */
export class CompileError extends Error { constructor(problems) { super(`${problems.length} compiler errors`); this.problems = problems } }
/** The program cannot work as it is, but no line is to blame. */
export class Misfit extends Error { constructor(msg, title = 'Too large') { super(msg); this.title = title } }

/**
 * app: { file: text }, library: Files with /lib, /rts and /ld. step(text, done, known) reports progress.
 * exec(tool, args, inputs, outputs) -> { code, out, files, memory } runs one tool, wherever that is.
 * Every unit of app is compiled, also those the program does not use; only what it uses is linked.
 * units: a Map kept between builds of the same kit, for crate units, which do not change.
 * crates: [{ name, id, files: { file: bytes }, switches }] from an index; only the units that are needed get compiled.
 */
export async function build({ kit, app, library, exec, step = () => {}, main = 'main', units = new Map(), crates = [] }) {
  const t0 = performance.now(), times = {}, made = {}, failed = new Map(), sources = Object.fromEntries(Object.entries(app).map(([f, s]) => [`/app/${f}`, s]))
  for (const c of crates) for (const [f, b] of Object.entries(c.files)) sources['/crates/' + f] = b
  let memory = 0, phase = 'compile', since = t0, end = null, bytes = null, over = false
  const clock = next => { const t = performance.now(); times[phase] = t - since; phase = next; since = t }
  const run = async (plan, job) => {
    let r = job.key ? units.get(job.key) : null
    if (!r) {
      r = await exec(job.tool, job.args, { ...(job.sources && sources), ...Object.fromEntries(job.files.map(f => [f, made[f]])) }, job.outputs); if (over) return
      memory = Math.max(memory, r.memory)
      if (r.code) failed.set(job.id, Object.assign(new Error(r.trap || r.out || `${job.tool} ended with ${r.code}`), { out: r.trap ? '' : r.out, tool: job.tool })); else if (job.key) units.set(job.key, r)
    }
    Object.assign(made, r.files)
    const seen = r.code ? sources[job.source] : r.files[job.read], { value, data } = planner.exchange('next', { plan, job: job.id, code: r.code, out: r.out, trapped: !!r.trap }, seen)
    bytes = data; await follow(plan, value)
  }
  // As wide as exec allows: every finished job names the ones to start next.
  const follow = async (plan, s) => { if (s.phase) clock(s.phase); for (const x of s.say) step(...x); if (s.end) end = s.end; await Promise.all(s.run.map(job => run(plan, job))) }

  const names = dir => library.list(dir).map(x => x[0])
  const first = withTexts('start', { kit, main, lib: names('/lib'), rts: names('/rts'), crates: crates.map(({ name, id, files, switches }) => ({ name, id, files: Object.keys(files), switches })) }, app).value
  try { await follow(first.plan, first) } finally { over = true; planner.call('forget', first.plan) }
  clock(); times.all = performance.now() - t0

  if (end.errors) throw new CompileError(end.errors)
  if (end.misfit) throw new Misfit(end.misfit.text, end.misfit.title)
  if (end.failed) throw failed.get(end.failed)
  if (end.wrong) throw new Error(end.wrong)
  // For the disassembly: the text of any file the compiler read, and the chip's register packages.
  const source = path => { const s = sources[path] ?? library.get(path); return s == null ? null : typeof s === 'string' ? s : new TextDecoder().decode(s) }
  const registers = [...library.map.keys(), ...Object.keys(sources)].filter(f => /^\/(lib|crates)\/[^/]*_pac-[^/]*\.ads$/.test(f)).map(source)
  const { image: length, ...result } = end.made, elf = made['/main.elf'], done = { ...result, elf, source, registers, times, memory }
  if (length === undefined) { const image = (await load('esp')).exchange('image', null, elf).data; return { ...done, image, file: image, flash: image.length } }
  return { ...done, image: bytes.slice(0, length), file: bytes.slice(length) }
}
