// SPDX-License-Identifier: AGPL-3.0-or-later
// Compares the analysis of projects and the refactorings in Ada with the JavaScript ones they replaced (project.js and refactor.js in this folder).
import * as OldProject from './project.js'
import * as Old from './refactor.js'
import { analyse } from '../../src/platform/project.js'
import * as New from '../../src/ada/refactor.js'

const place = s => s && !s.opaque ? `${s.unit.doc || `${s.unit.crate}/${s.unit.file}`}:${s.tok}` : null
const problem = p => ({ severity: p.severity, from: p.from, to: p.to, msg: p.msg, code: p.code, doc: p.doc, targets: p.targets, everywhere: !!p.everywhere, tok: p.tok, name: p.name, about: p.about, crate: p.crate, owner: place(p.owner), sym: place(p.sym) })
const units = m => [...m].map(([n, u]) => [n, place({ unit: u, tok: 0 })])
const refs = w => [...w.refs].map(([doc, r]) => [doc, [...r.refs].map(([k, s]) => [k, place(s)]), [...r.known].sort((a, b) => a - b)])
/** All that the page can see of an analysis, as plain values. */
export const shown = (an, names = true) => ({ problems: [...an.problems].map(([doc, l]) => [doc, l.map(problem)]), docs: [...an.units.keys()], worlds: [...an.worlds].map(([t, w]) => [t, w.target.id, units(w.units.map((u, i) => [i, u])), units(w.specs), units(w.bodies), [...w.completion].map(l => l.map(place)), [...w.canon].map(l => l.map(place)), names && refs(w)]) })
const plan = p => p.error ? { error: p.error } : { title: p.title, summary: p.summary, where: p.where, count: p.count, inComments: p.inComments, others: p.others, packages: p.packages ?? (p.occ && new Set(p.occ.map(o => o.doc.replace(/[@#].*/, ''))).size), focus: { doc: p.focus.doc, find: p.focus.find, pos: p.focus.pos }, rename: [...p.rename || []], docs: p.next.docs }

const same = (a, b) => JSON.stringify(a) === JSON.stringify(b)
/** The same without the version of Ada in texts that a refactoring writes anew: it comes from the text they are taken from, and the JavaScript knew no versions. */
const unversioned = r => { if (r.was.docs && r.now.docs) for (const [id, t] of Object.entries(r.now.docs)) { const bare = t.replace(/^pragma Ada_\d+;\n\n/, ''); if (r.was.docs[id] === bare) r.now.docs[id] = bare } return r }
/** The first place where two values differ, for people. */
export function difference(a, b, path = '') {
  if (same(a, b)) return null
  if (a && b && typeof a === 'object' && typeof b === 'object') for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) { const d = difference(a[k], b[k], `${path}/${k}`); if (d) return d }
  return `${path}\n  was: ${JSON.stringify(a)?.slice(0, 1500)}\n  now: ${JSON.stringify(b)?.slice(0, 1500)}`
}
const attempt = f => { try { return f() } catch (e) { if (!(e instanceof TypeError || e instanceof RangeError || e instanceof SyntaxError) || e.call) throw e; return { crash: `${e.message} ${e.stack.split('\n')[1]}` } } }

/** null, or how the analyses of a project differ. */
export const analyses = (p, library, full = false) => { const was = attempt(() => shown(full ? Old.fullAnalysis(p, library) : OldProject.analyse(p, library))); return was.crash ? { crash: was.crash, now: shown(analyse(p, library, full)) } : difference(was, shown(analyse(p, library, full))) }

/** The refactorings as functions of a project and what they need: name -> (library of functions R, analysis of the project) -> plan */
export const actions = {
  rename: (R, p, l, an, a) => R.rename(p, l, a.doc, a.pos, a.name, { comments: a.flag }),
  procedure: (R, p, l, an, a) => R.extractProcedure(p, l, a.doc, a.pos, a.to, a.name),
  constant: (R, p, l, an, a) => R.extractConstant(p, l, a.doc, a.pos, a.flag ? a.to : a.pos, a.name, { all: a.flag }),
  named: (R, p, l, an, a) => R.toggleNamed(p, l, a.doc, a.pos),
  withs: (R, p, l, an, a) => R.organizeWiths(p, l, an, a.doc),
  body: (R, p, l, an, a) => R.createBody(p, l, a.doc),
  move: (R, p, l, an, a) => R.moveSubprogram(p, l, a.doc, a.pos, a.target),
}
/** One refactoring both ways: { was, now }, each a plan as plain values, was perhaps { crash }. */
export function both(kind, p, library, a) {
  const an = [kind === 'withs' && OldProject.analyse(p, library), kind === 'withs' && analyse(p, library)]
  return unversioned({ was: attempt(() => plan(actions[kind](Old, p, library, an[0], a))), now: plan(actions[kind](New, p, library, an[1], a)) })
}
/** All quick fixes of a project: [{ was, now }] */
export function fixes(p, library) {
  const a = OldProject.analyse(p, library), b = analyse(p, library), out = []
  const old = [...a.problems.values()].flat(), now = [...b.problems.values()].flat()
  for (const [i, x] of old.entries()) {
    const f = attempt(() => Old.quickFixes(p, library, a, x)), g = New.quickFixes(p, library, b, now[i])
    if (f.crash) { out.push({ was: f, now: g.map(o => o.title), of: x.msg }); continue }
    out.push({ was: f.map(o => o.title), now: g.map(o => o.title), of: x.msg })
    if (f.length === g.length) f.forEach((o, k) => out.push(unversioned({ was: attempt(() => plan(o.run())), now: plan(g[k].run()), of: x.msg })))
  }
  return out
}
/** What the cursor finds: the symbols, whether they can be moved, and where else they are. */
export function found(a, b, doc, pos) {
  const view = (R, an) => { const l = R.symbolsAt(an, doc, pos); return { syms: l.map(place), movable: l.length ? !!R.movable(an, l) : false, list: R.occurrences(an, l).list, all: R.occurrences(an, l).syms.map(place) } }
  return { was: attempt(() => view(Old, a)), now: view(New, b) }
}

/**
 * Where the Ada version is right and the JavaScript one was not: the reason, or null. doc: the text that was changed; each has a test of its own in test/projects.test.mjs.
 */
export function corrected(kind, doc, { was, now }, name = '') {
  if (was.crash) return 'the reference stopped with an exception'
  if (/^Select a target first/.test(now.error)) return 'without a target nothing can be checked'
  if (/^(procedure|constant|fix)$/.test(kind) && /^[^\n]*\S[^\n]*\bbegin\b/im.test(doc)) return 'the word begin is not alone on its line'
  if (/^(withs|move|fix)$/.test(kind) && /\bwith\s*([\w.]+\s*,\s*)*([\w.]+\s*)?--/i.test(doc)) return 'a comment inside a with clause stays'
  if (kind === 'named' && /=>\s*--|\w[ \t]*--[^\n]*\s*=>/.test(doc)) return 'a comment next to the name of an argument stays'
  if (kind === 'move' && / is not a package\.$/.test(now.error)) return 'the body of the target has to be a package too'
  if (/holds no package\.$/.test(now.error)) return 'a body without a package gets nothing'
  if (/^(body|fix)$/.test(kind) && /\bimport\b/i.test(doc)) return 'what is imported needs no body'
  if (/\r/.test(doc)) return 'a line can end with a carriage return and a line feed'
  if (/[^\0-\x7f]/.test(name + (kind === 'rename' ? doc : ''))) return 'letters beyond ASCII'
  return null
}
