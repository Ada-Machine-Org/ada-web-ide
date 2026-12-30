// SPDX-License-Identifier: AGPL-3.0-or-later
// What the IDE says about the runtimes. The words are here; what works, sizes, packages, versions and restrictions are in
// data/runtimes.json, read from the runtimes in compiler/ by tools/build-runtimes.mjs. Never write such a fact by hand:
// a statement here needs its programs in tools/runtime-programs.mjs, which the compiler accepts or refuses.
// What follows from the facts is worked out in Ada (ada/build/runtimes.ads).
import { PROFILES, TARGETS, target } from './targets.js'
import { analyse } from './project.js'
import { planner } from '../compiler/planner.js'

export const PURPOSE = {
  light: 'For programs that do one thing after another. The smallest runtime, and the only one that every target can run.',
  'light-tasking': 'For programs that do several things at once, or have to do something at fixed times.',
  embedded: 'For programs that handle exceptions in a calling subprogram, clean up with controlled types, or use Ada.Containers. By far the largest runtime.',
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
  { id: 'handler', title: 'Exceptions handled where they are raised', yes: f => f.works.propagation === true ? '' : 'The raise and its handler have to be in the same subprogram.', no: '' },
  { id: 'propagation', title: 'Exceptions that reach the caller', yes: 'A handler can be in any calling subprogram.', no: 'A handler in a calling subprogram is never entered. The compiler warns about it.' },
  { id: 'checks', title: 'Checks while the program runs', yes: 'A value outside its range ends the program, see below.', no: 'A value outside its range goes unnoticed.' },
  { id: 'finalization', title: 'Ada.Finalization', code: true, yes: 'Controlled types clean up when an object goes away.', no: 'Nothing is cleaned up on its own when an object goes away.' },
  { id: 'heap', title: 'Memory with new', yes: f => f.frees ? 'Unchecked_Deallocation gives it back.' : 'It is never given back: Unchecked_Deallocation has no effect.', no: '' },
  { id: 'results', title: 'Functions that return a String of any length', yes: f => `On a secondary stack of ${bytes(f.stacks.secondary)}.`, no: '' },
  { id: 'tagged', title: 'Tagged types and interfaces', yes: 'With calls that depend on the type of the object.', no: '' },
  { id: 'image', title: "'Image and 'Value", code: true, yes: 'For numbers and enumerations.', no: '' },
  { id: 'float', title: 'Float and Long_Float', code: true, yes: 'Worked out in software, which takes time and flash.', no: '' },
  { id: 'maths', title: 'Ada.Numerics.Elementary_Functions', code: true, yes: 'Square root, sine and others, worked out in software.', no: '' },
  { id: 'strings', title: 'Ada.Strings.Fixed, Ada.Strings.Bounded', code: true, yes: '', no: '' },
  { id: 'text', title: 'Ada.Text_IO', code: true, yes: f => `Goes into ${bytes(f.console)} of memory, not to the serial monitor. ${f.probe ? 'A debug probe can read it there (SEGGER RTT), or the program' : 'The program can read it there'} with the package Console_FIFO. What does not fit is dropped.`, no: '' },
  { id: 'containers', title: 'Ada.Containers.Vectors, Bounded_Vectors', code: true, yes: '', no: '' },
  { id: 'wide', title: 'Wide_Character', code: true, yes: '', no: '' },
]
export const statement = id => STATEMENTS.find(s => s.id === id)
export const words = (s, f) => { const w = s[works(f, s.id) ? 'yes' : 'no']; return typeof w === 'function' ? w(f) : w }
export const works = (f, id) => f.works[id] === true
/** What is behind a "no", for people: without the names of the runtime's own files. -> { restrictions, missing } */
export const reasons = (f, id) => planner.call('reasons', { why: f.works[id].why || [], restrictions: f.restrictions })
const bytes = n => `${n.toLocaleString('en')} bytes`

/** What happens when a check fails or nobody handles an exception. Read from the runtime's source, see failure() in the tool. */
export const failure = ({ console, probe, failure: { report, then } }) => `The runtime writes ${{ place: 'the place in the source', name: 'the name of the exception and its message' }[report]} into the ${bytes(console)} where the output of Ada.Text_IO goes, ${
  { restart: 'and restarts the board.', stop: 'and stops with interrupts off, until the next reset.' }[then]} ${probe ? 'You can see it only with a debug probe.' : 'No tool shows it for this board.'}`

/** What the runtime takes for itself. */
export const takes = f => [
  f.clock ? `Sets the processor to ${f.clock} MHz before the program starts.` : 'Leaves the clock as it is.',
  f.alarm === null ? 'Uses no timer and no interrupt.' : f.alarm === 'SYSTIMER' ? 'Uses target 0 of the timer SYSTIMER with its interrupt.' : `Uses ALARM${f.alarm} of the timer with its interrupt TIMER_IRQ_${f.alarm}.`,
  f.cores === 1 ? 'Uses one core.' : `Uses ${f.cores} cores.`]
export const stacks = ({ stacks: s }) => [s.main ? `${bytes(s.main)} for Main` : 'Main has what the variables leave free', s.task && `${bytes(s.task)} for a task that names no size`, s.interrupt && `${bytes(s.interrupt)} for interrupts`].filter(Boolean).join(', ') + '.'

let known = null
/** Asks the Ada module, which keeps the facts it was given last. */
function ask(facts, name, args) {
  if (known !== facts) { planner.call('runtimes', { profiles: PROFILES.map(p => p.id), targets: TARGETS.map(({ id, max }) => ({ id, max })), statements: STATEMENTS.map(s => s.id), facts }); known = facts }
  return planner.call(name, args)
}
/** The runtime `profile` on one target -> { t, state, facts, kit, why }. state: built, or none if the target cannot have it. */
export function on(facts, tid, profile) {
  const t = target(tid), { state, kit } = ask(facts, 'state', { target: tid, profile })
  return { t, state, facts: facts[kit] || null, ...(kit && { kit }), ...(state === 'none' && { why: t.why }) }
}
/** Targets with facts about this runtime: of the selected ones, or else any the IDE ships it for (`other`). */
export function described(facts, targets, profile) {
  const { list, other } = ask(facts, 'described', { targets, profile }); return { list: list.map(id => on(facts, id, profile)), other }
}
/** Switching from one runtime to another, for each target that has both here: [{ t, gains, loses, packs: { gains, loses }, from, to }] */
export const compare = (facts, targets, from, to) => ask(facts, 'compared', { targets, from, to }).map(({ target: id, ...c }) => ({ ...c, t: target(id), from: facts[c.from].size, to: facts[c.to].size }))

const problems = (project, library) => [...analyse(project, library).problems].flatMap(([doc, l]) => l.map(p => [doc, p.code, p.about ?? null])), findings = l => new Map(l.map(([n, ids]) => [n, new Set(ids)]))
/** Packages of the project for which this runtime is not enough: Map of name -> ids of statements. */
export const beyond = (project, library, profile) => findings(planner.call('beyond', problems({ ...project, profile }, library)))
/**
 * What switching means for the packages of the project, each a Map as from beyond:
 * needed: only this runtime and higher ones are enough for them; lost: enough now, but no longer; lacking: not enough before and after.
 * instead: a lower runtime that is enough where the current one is not; unread: names of packages with syntax errors, about which nothing is known.
 */
export function needs(project, library, from, to, facts = known || {}) {
  const found = ask(facts, 'switched', { from, to }).analyse.map(profile => problems({ ...project, profile }, library))
  const { needed, lost, lacking, instead, unread } = ask(facts, 'switched', { from, to, found, current: problems(project, library) })
  return { needed: findings(needed), lost: findings(lost), lacking: findings(lacking), instead, unread }
}
/** The first runtime above this one that has what the statement says, on one of these targets. */
export const higher = (facts, targets, profile, statement) => ask(facts, 'higher', { targets, profile, statement })

/** The place in the descriptions that explains a problem: { runtime, id }, or null if no limit of the runtime is behind it. id: a statement, 'packages' or 'restrictions'. */
export const behind = (facts, project, { code, about, rule, targets }) => ask(facts, 'behind', { profile: project.profile, code, about, rule, targets })
