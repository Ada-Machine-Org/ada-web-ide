// SPDX-License-Identifier: AGPL-3.0-or-later
// Refactorings. They are written in Ada (ada/language/refactorings.ads, moves.ads and quick_fixes.ads); this calls them.
//
// Each returns a plan { title, next, after, focus, … } or { error }. next is the project with the change, after its analysis, rename: old -> new id of documents. A plan
// is checked for every target before it is offered, so a refactoring that would break or silently change the program is refused with the reason.
import { language, ask } from './syntax.js'
import { refOf } from './model.js'
import { analyse, docInfo, given } from '../platform/project.js'

/** Refactorings look at every Board variant, selected or not. */
export const fullAnalysis = (project, library) => analyse(project, library, true)

const numbered = (an, doc) => [...an.units.keys()].indexOf(doc)
/** The token at a position of a text, names first; -1 if there is none. */
export const tokenAt = (text, pos) => ask('token', text, [pos]).value
/** Symbols meant at a position: one, or one per target for Board members. */
export function symbolsAt(an, doc, pos) {
  if (!an.units.has(doc)) return []
  const { ints } = ask('symbols', '', [an.kept.id, numbered(an, doc), Math.max(0, pos)]); return symbols(an, ints, 1, ints[0])
}
const symbols = (an, ints, at, n) => Array.from({ length: n }, (_, i) => an.bySlot(ints[at + 2 * i]).symbols[ints[at + 2 * i + 1]])

/** Every occurrence of a symbol group in the project, declaration included. */
export function occurrences(an, syms) {
  const { ints } = ask('occurrences', '', [an.kept.id, ...syms.map(refOf)]), docs = [...an.units], list = []
  for (let p = 2 + 2 * ints[0]; p < ints.length; p += 3) { const [doc, u] = docs[ints[p]], tok = ints[p + 1], t = u.tree.toks[tok]; list.push({ doc, tok, from: t.from, to: t.to, decl: !!(ints[p + 2] & 1), write: !!(ints[p + 2] & 2) }) }
  return { syms: symbols(an, ints, 1, ints[0]), list }
}
export const movable = (an, syms) => language.call('movable', [an.kept.id, ...syms.map(refOf)])

export const label = id => { const i = docInfo(id); return unitCase(i.name) + (i.board ? ` (${i.board})` : '') + (i.part === 'body' ? ' body' : '') }
const unitCase = n => n.replace(/(^|[._])([a-z])/g, (m, a, b) => a + b.toUpperCase())
/** What the project's procedure may be called. */
export const mainNames = p => language.call('main_names', [p.name])
/** Is the first part of this package name in use by a crate or by the language? The reason, or null. */
export const foreign = (library, name) => { given({ name: '', docs: {}, targets: [], profile: '', crates: [] }, library); return language.call('foreign', [name]) || null }

function plan(project, library, kind, doc, ...args) {
  const { units, args: p } = given(project, library), ids = [...units.keys()], { docs, renamed, ...r } = language.call('plan', [p, kind, ids.indexOf(doc), ...args])
  if (r.error) return r
  r.next = { ...project, docs: Object.fromEntries(docs.map(([id, was, text]) => [id, text ?? project.docs[ids[was]]])) }
  r.rename = new Map(renamed); let after; return Object.defineProperty(r, 'after', { get: () => after ||= fullAnalysis(r.next, library), enumerable: true })
}
export const rename = (project, library, doc, pos, newName, { comments = false, overloads = false } = {}) => plan(project, library, 'rename', doc, pos, newName, comments, overloads)
export const extractProcedure = (project, library, doc, from, to, name) => plan(project, library, 'procedure', doc, from, to, name)
export const extractConstant = (project, library, doc, from, to, name, { all = true } = {}) => plan(project, library, 'constant', doc, from, to, name, all)
/** Switch the call at the cursor between positional and named association. */
export const toggleNamed = (project, library, doc, pos) => plan(project, library, 'named', doc, pos)
/** Remove unused context clauses, add missing ones, one sorted clause per line. an: the analysis that says which */
export const organizeWiths = (project, library, an, doc) => plan(project, library, 'withs', doc, an.kept.id)
export const createBody = (project, library, doc) => plan(project, library, 'body', doc)
/** Move a package-level subprogram to another package; callers follow. */
export const moveSubprogram = (project, library, doc, pos, targetName) => plan(project, library, 'move', doc, pos, targetName)
/** Offers for one problem of an analysis: [{ title, run() -> plan }]; none for one that the compiler or somebody else found. */
export function quickFixes(project, library, an, p) {
  const same = an.problems.get(p.doc)?.find(x => x.from === p.from && x.code === p.code && x.msg === p.msg); if (!(same?.n >= 0)) return []
  // run refers to an, so that the module keeps the analysis for as long as an offer may still be chosen.
  const at = () => [an.kept.id, numbered(an, p.doc), same.n]
  return language.call('fixes', at()).map((title, i) => ({ title, run: () => plan(project, library, 'fix', p.doc, ...at(), i) }))
}
