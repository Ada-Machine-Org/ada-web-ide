// SPDX-License-Identifier: AGPL-3.0-or-later
// A project is a set of packages plus at most one library-level procedure.
// File names, project files and manifests are derived, never edited.
// What is wrong with a project is worked out in Ada (ada/language/projects.ads); this sends the texts and turns the answers into objects.
import { declare, slotOf, analysisOf } from '../ada/model.js'
import { language } from '../ada/syntax.js'
import { unitOfFile } from './names.js'
import { loaded } from './alire.js'
import { target } from './targets.js'

const cache = new Map()
/** Declaration pass, cached by text: most units do not change between two analyses. */
export function unitOf(src, meta) {
  const key = (meta.doc || meta.crate + '/' + meta.file)
  const c = cache.get(key)
  if (c && c.src === src) return c.unit
  const unit = declare(src, meta, true); cache.set(key, { src, unit }); return unit
}

export { fileName } from './names.js'
export const docId = (name, part, board = null) => `${name.toLowerCase()}${board ? '@' + board : ''}#${part}`
export const docInfo = id => { const m = /^([^@#]+)(?:@(\w+))?#(spec|body)$/.exec(id); return { name: m[1], board: m[2] || null, part: m[3] } }

/** Documents that take the place of a unit of a crate, for the crate itself too: [{ doc, crate, fixed }]; fixed: a name that cannot be changed. */
export function clashes(project, crates) {
  const docs = Object.keys(project.docs)
  return language.call('clashes', [project.name, docs, crates.map(c => [c.name, Object.keys(c.files)])]).map(([d, c, fixed]) => ({ doc: docs[d], crate: crates[c].name, fixed }))
}

/** Library entry -> documents: { id: text }. */
export function importProject(p) {
  const docs = {}
  for (const [f, text] of Object.entries(p.src)) docs[docId(unitOfFile(f), f.endsWith('s') ? 'spec' : 'body')] = text
  for (const [b, files] of Object.entries(p.boards)) for (const [f, text] of Object.entries(files)) docs[docId('board', f.endsWith('s') ? 'spec' : 'body', b)] = text
  return docs
}

/** The crates that the module has just now, with their units, which it needs for as long. */
let shelf = { crates: [], units: [] }
function shelve(crates) {
  if (crates.length === shelf.crates.length && crates.every((c, i) => c === shelf.crates[i])) return
  const units = crates.map(c => { const i = shelf.crates.indexOf(c); return i >= 0 ? shelf.units[i] : Object.entries(c.specs).map(([file, src]) => unitOf(src, { crate: c.name, file, part: 'spec', origin: 'crate' })) })
  language.call('library', crates.map((c, i) => [c.name, !!c.index, units[i].map(u => [u.file, slotOf(u)]), Object.keys(c.files || {})]))
  shelf = { crates: [...crates], units }
}

/** A project as the module takes it, and its units. */
export function given(project, library) {
  shelve(library.crates)
  const units = new Map(Object.entries(project.docs).map(([id, src]) => [id, unitOf(src, { doc: id, ...docInfo(id), origin: 'project' })]))
  return { units, args: [project.name, project.targets, project.profile, project.crates, loaded(project, library).map(c => library.crates.indexOf(c)), [...units].map(([id, u]) => [id, slotOf(u)])] }
}

/**
 * Analyse the project for every selected target, or for a refactoring (full): then for every variant of Board as well, and with the largest runtime.
 * project: { name, docs, targets, profile, crates }, library: data/library.json
 * -> { project, units: Map(doc -> unit), worlds: Map(target -> World), problems: Map(doc -> [problem]) }
 */
export function analyse(project, library, full = false) {
  const { units, args } = given(project, library), answer = language.call('analyse', [args, full])
  const an = { project, ...analysisOf(answer, units, answer.targets.map(target), shelf.units) }
  for (const doc of an.stumbled) console.warn(`Analysis of ${doc} failed`)
  return an
}
