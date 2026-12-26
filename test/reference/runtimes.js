// SPDX-License-Identifier: AGPL-3.0-or-later
// What the IDE says about the runtimes. The words are here; what works, sizes, packages, versions and restrictions are in
// data/runtimes.json, read from the runtimes in compiler/ by tools/build-runtimes.mjs. Never write such a fact by hand:
// a statement here needs its programs in tools/runtime-programs.mjs, which the compiler accepts or refuses.
import { PROFILES, target, rank } from '../../src/platform/targets.js'
import { analyse, docInfo } from '../../src/platform/project.js'
import { kitFor } from './driver.js'

export const PURPOSE = {
  light: 'For programs that do one thing after another. The smallest runtime, and the only one that every target can run.',
  'light-tasking': 'For programs that do several things at once, or have to do something at fixed times.',
  embedded: 'Meant for programs that handle exceptions in a calling subprogram, or clean up with controlled types.',
}
/** In the order they are shown. yes and no may depend on the facts of the runtime. */
export const STATEMENTS = [
  { id: 'tasks', title: 'Tasks', yes: 'Declared in packages, each with a stack of its own.', no: 'One thing after another: Main and what it calls.' },
  { id: 'protected', title: 'Protected objects', yes: 'Data that one task at a time can use, with entries to wait at.', no: 'Refused together with tasks.' },
  { id: 'delay', title: 'delay', code: true, yes: 'Other tasks run meanwhile.', no: 'Board.Delays.Delay_Ms waits instead and keeps the processor busy.' },
  { id: 'clock', title: 'Ada.Real_Time, delay until', code: true, yes: 'For work that repeats at fixed times.', no: 'This runtime has no clock.' },
  { id: 'interrupts', title: 'Interrupt handlers in protected objects', yes: 'A protected procedure with the aspect Attach_Handler.', no: '' },
  { id: 'rendezvous', title: 'Entries of tasks, select, abort', yes: '', no: 'Where there are tasks, they work together through protected objects.' },
  { id: 'dynamic', title: 'Tasks in subprograms or made with new', yes: '', no: 'Where there are tasks, they are declared in packages.' },
  { id: 'handler', title: 'Exceptions handled where they are raised', yes: 'The raise and its handler have to be in the same subprogram.', no: '' },
  { id: 'propagation', title: 'Exceptions that reach the caller', yes: '', no: 'A handler in a calling subprogram is never entered. The compiler warns about it.' },
  { id: 'checks', title: 'Checks while the program runs', yes: 'A value outside its range ends the program, see below.', no: 'Left out to save flash: a value outside its range goes unnoticed.' },
  { id: 'finalization', title: 'Ada.Finalization', code: true, yes: '', no: 'Nothing is cleaned up on its own when an object goes away.' },
  { id: 'heap', title: 'Memory with new', yes: f => f.frees ? 'Unchecked_Deallocation gives it back.' : 'It is never given back: Unchecked_Deallocation has no effect.', no: '' },
  { id: 'results', title: 'Functions that return a String of any length', yes: f => `On a secondary stack of ${bytes(f.stacks.secondary)}.`, no: '' },
  { id: 'tagged', title: 'Tagged types and interfaces', yes: 'With calls that depend on the type of the object.', no: '' },
  { id: 'image', title: "'Image and 'Value", code: true, yes: 'For numbers and enumerations.', no: 'Neither for numbers nor for enumerations.' },
  { id: 'float', title: 'Float and Long_Float', code: true, yes: 'Worked out in software, which takes time and flash.', no: '' },
  { id: 'maths', title: 'Ada.Numerics.Elementary_Functions', code: true, yes: 'Square root, sine and others, worked out in software.', no: '' },
  { id: 'strings', title: 'Ada.Strings.Fixed, Ada.Strings.Bounded', code: true, yes: '', no: '' },
  { id: 'text', title: 'Ada.Text_IO', code: true, yes: f => REPORT[f.failure.report], no: '' },
  { id: 'containers', title: 'Ada.Containers.Vectors, Bounded_Vectors', code: true, yes: '', no: '' },
  { id: 'wide', title: 'Wide_Character', code: true, yes: '', no: '' },
]
const REPORT = { probe: 'Goes to a debug probe, not to the serial monitor. Without a probe the program stops there.', uart: 'Goes to UART0.' }
export const statement = id => STATEMENTS.find(s => s.id === id)
export const words = (s, f) => { const w = s[works(f, s.id) ? 'yes' : 'no']; return typeof w === 'function' ? w(f) : w }
export const works = (f, id) => f.works[id] === true
/** What is behind a "no", for people: without the names of the runtime's own files. -> { restrictions, missing } */
export const reasons = (f, id) => {
  const all = (f.works[id].why || []).filter(x => !/^s-/.test(x)), named = x => f.restrictions.map(r => r.split(' ')[0]).find(r => r.toLowerCase() === x.toLowerCase())
  return { restrictions: all.map(named).filter(Boolean), missing: all.filter(x => !named(x)) }
}
const bytes = n => `${n.toLocaleString('en')} bytes`

/** What happens when a check fails or nobody handles an exception. Read from the runtime's source, see failure() in the tool. */
export const failure = ({ failure: { report, then }, works: w }) => [
  { probe: 'The runtime reports the place in the source to a debug probe', uart: 'The runtime sends the place in the source to UART0', null: 'Nothing is reported' }[report],
  { restart: 'and restarts the board. Without a probe the report itself stops the processor, until the next reset.', stop: 'and stops, until the next reset.', sleep: 'and the processor sleeps with interrupts off, until the next reset.' }[then],
].join(report ? ' ' : ', ') + (w.checks === true ? '' : ' A value outside its range does not lead here, because checks are left out.')

/** What the runtime takes for itself. */
export const takes = f => [
  f.clock ? `Sets the processor to ${f.clock} MHz before the program starts.` : 'Leaves the clock as it is.',
  f.alarm === null ? 'Uses no timer and no interrupt.' : `Uses ALARM${f.alarm} of the timer with its interrupt TIMER_IRQ_${f.alarm}, and PendSV to change between tasks.`,
  f.cores === 1 ? 'Uses one core.' : `Uses ${f.cores} cores.`]
export const stacks = ({ stacks: s }) => [s.main ? `${bytes(s.main)} for Main` : 'Main has what the variables leave free', s.task && `${bytes(s.task)} for a task that names no size`, s.interrupt && `${bytes(s.interrupt)} for interrupts`].filter(Boolean).join(', ') + '.'

/** The runtime `profile` on one target -> { t, state, facts, kit, why }. state: built, simulated or none (the target cannot have it). */
export function on(facts, tid, profile) {
  const t = target(tid), kit = kitFor(tid, profile)
  if (rank(profile) > rank(t.max)) return { t, state: 'none', facts: null, why: t.why }
  return kit ? { t, state: 'built', kit, facts: facts[kit] } : { t, state: 'simulated', facts: null }
}
/** Targets with facts about this runtime: of the selected ones, or else any the IDE ships it for (`other`). */
export function described(facts, tids, profile) {
  const l = tids.map(id => on(facts, id, profile)); if (l.some(x => x.facts)) return { list: l.filter(x => x.facts), other: false }
  return { list: ['pico', 'uno', 'esp32c3'].map(id => on(facts, id, profile)).filter(x => x.facts).slice(0, 1), other: true }
}
/** Switching from one runtime to another, for each target that has both here: [{ t, gains, loses, packs: { gains, loses }, from, to }] */
export function compare(facts, tids, from, to) {
  return tids.map(id => [on(facts, id, from), on(facts, id, to)]).filter(([a, b]) => a.facts && b.facts).map(([{ t, facts: a }, { facts: b }]) => {
    const more = (x, y) => STATEMENTS.filter(s => works(x, s.id) && !works(y, s.id)).map(s => s.id), extra = (x, y) => x.packages.filter(p => !y.packages.includes(p))
    return { t, gains: more(b, a), loses: more(a, b), packs: { gains: extra(b, a), loses: extra(a, b) }, from: a.size, to: b.size }
  })
}
/** Packages of the project for which this runtime is not enough: Map of name -> ids of statements. */
export function beyond(project, library, profile) {
  const out = new Map()
  for (const [doc, l] of analyse({ ...project, profile }, library).problems) for (const p of l) if (p.code === 'runtime') { const n = docInfo(doc).name; if (!out.has(n)) out.set(n, new Set()); out.get(n).add(p.about) }
  return out
}
/** The entries of a that are not in b, statement by statement. */
const minus = (a, b) => new Map([...a].map(([n, ids]) => [n, new Set([...ids].filter(i => !b.get(n)?.has(i)))]).filter(([, ids]) => ids.size))
/**
 * What switching means for the packages of the project, each a Map as from beyond:
 * needed: only this runtime and higher ones are enough for them; lost: enough now, but no longer; lacking: not enough before and after.
 * instead: a lower runtime that is enough where the current one is not; unread: names of packages with syntax errors, about which nothing is known.
 */
export function needs(project, library, from, to) {
  const up = rank(to) > rank(from), now = beyond(project, library, from), then = beyond(project, library, to), lower = up && PROFILES[rank(to) - 1].id, below = up ? beyond(project, library, lower) : now
  const lost = up ? new Map() : minus(then, now), unread = [...analyse(project, library).problems].filter(([, l]) => l.some(p => p.code === 'syntax')).map(([doc]) => docInfo(doc).name)
  return { needed: up ? minus(below, then) : new Map(), lost, lacking: minus(then, lost), instead: now.size > 0 && !below.size && up ? lower : null, unread: [...new Set(unread)] }
}
/** The first runtime above this one that has what the statement says, on one of these targets. */
export const higher = (facts, tids, profile, id) => PROFILES.slice(rank(profile) + 1).find(p => tids.some(t => { const f = on(facts, t, p.id).facts; return f && works(f, id) }))?.id || null

/** The place in the descriptions that explains a problem: { runtime, id }, or null if no limit of the runtime is behind it. id: a statement, 'packages' or 'restrictions'. */
export function behind(facts, project, p) {
  if (p.code === 'runtime') return { runtime: project.profile, id: p.about }
  if (!p.rule) return null
  for (const tid of p.targets) {
    const runtime = kitFor(tid, project.profile) ? project.profile : 'light', f = on(facts, tid, runtime).facts; if (!f) continue       // the ESP32-C3 without tasks
    const is = x => x.toLowerCase() === p.rule.toLowerCase(), s = STATEMENTS.find(s => f.works[s.id].why?.some(is)); if (s) return { runtime, id: s.id }
    if (/^(ada|gnat|interfaces|system)\b(?!-)/i.test(p.rule)) return { runtime, id: 'packages' }
    if (f.restrictions.some(r => is(r.split(' ')[0]))) return { runtime, id: 'restrictions' }
  }
  return null
}
