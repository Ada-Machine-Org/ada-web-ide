// SPDX-License-Identifier: AGPL-3.0-or-later
// What the compiler gets for one target, and where its messages belong in the project. Decided in Ada (ada/build/programs.ads).
// A place is kept as a token: the view lays the source out anew for every width, the tokens stay.
import { planner, withTexts } from '../compiler/planner.js'
import { format } from '../ada/format.js'
import { loaded } from './alire.js'

/** -> { app: { file: text }, main, docs: { file: document }, crates, absent }; the text is the stored one, not the one on screen. library: for crates from Alire; absent: those known by name only. */
export function program(project, tid, library = { crates: [] }) {
  const crates = loaded(project, library), names = l => l.map(c => c.name), app = {}, docs = {}
  const { files, main, absent } = planner.call('files', { name: project.name, target: tid, docs: Object.keys(project.docs), wanted: project.crates, here: names(crates), known: names(library.crates) })
  for (const [id, f] of files) { app[f] = format(project.docs[id]); docs[f] = id }
  return { app, main, docs, crates, absent }
}
/** Messages of the compiler -> for each a problem of the IDE, or null for a warning about something outside the project. */
export function places(prog, messages, tid) {
  const crates = (prog.crates || []).map(c => ({ name: c.name, requires: c.requires, specs: Object.keys(c.specs) }))
  const l = withTexts('places', { messages, target: tid, main: prog.main, absent: prog.absent, crates }, prog.app).value
  return l.map(p => { if (!p) return null; const { file, ...rest } = p; return { ...rest, doc: prog.docs[file] } })
}
export const place = (prog, message, tid) => places(prog, [message], tid)[0]
/** Does the program need a runtime with tasks? Known before anything is compiled. */
export const tasking = prog => withTexts('tasking', {}, prog.app).value
/** Adds problems to a list. The same finding for several targets is one problem. */
export function merge(list, ...more) {
  const plain = l => l.map(({ doc, tok, msg, severity, targets }) => ({ doc, tok, msg, severity, targets }))
  planner.call('merge', { list: plain(list), more: plain(more) }).forEach(([at, targets], i) => { if (at < 0) list.push(more[i]); else list[at].targets.push(...targets) })
}
const DOUBTFUL = new Set(planner.call('doubtful'))
/** Is it an error of the analysis that does not keep the compiler from having the last word? */
export const doubtful = p => DOUBTFUL.has(p.code)
/** Why an image cannot work on the board although it was linked, or null. */
export const misfit = ({ flash, ram, stack, tasks, frames }, { short, flash: most, ram: room }) => planner.call('misfit', { made: { flash, ram, stack, tasks, frames }, target: { short, flash: most, ram: room } })
