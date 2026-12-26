// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// Refactorings over the symbol model.
//
// Each returns a plan { title, edits: Map(doc -> [{from, to, insert}]), create, rename, focus, summary }
// or { error }. verify() re-analyses the outcome for every target before the
// plan is offered, so a refactoring that would break or silently change the
// program is refused with the reason.
import { applyEdits, format } from '../../src/ada/format.js'
import { isIdentifier, KEYWORDS } from '../../src/ada/syntax.js'
import { signature, num, whereIs, argsAt, PREDEFINED, STANDARD } from './pieces.js'
import { analyse, docId, docInfo, unitOf, needsBody } from './project.js'

const T = u => u.tree.toks
/** Refactorings look at every Board variant, selected or not. */
export function fullAnalysis(project, library) {
  const boards = [...new Set(Object.keys(project.docs).map(d => docInfo(d).board).filter(Boolean))]
  return analyse({ ...project, targets: [...new Set([...project.targets, ...boards])], profile: 'embedded' }, library)
}

export function tokenAt(u, pos) {
  const t = T(u); let k = t.findIndex(x => x.from <= pos && pos <= x.to && x.k === 'id')
  if (k < 0) k = t.findIndex(x => x.from <= pos && pos <= x.to && /^(num|str|char)$/.test(x.k))
  if (k < 0) k = t.findIndex(x => x.from <= pos && pos <= x.to)
  return k
}
/** Symbols meant at a position: one, or one per target for Board members. */
export function symbolsAt(an, doc, pos) {
  const u = an.units.get(doc); if (!u) return []
  const k = tokenAt(u, pos); return k < 0 ? [] : symbolsOf(an, doc, k)
}
function symbolsOf(an, doc, k) {
  const out = new Set()
  for (const w of an.worlds.values()) { const s = w.refs.get(doc)?.refs.get(k); if (s) out.add(w.canonical(s)) }
  return [...out]
}

/** Every occurrence of a symbol group in the project, declaration included. */
export function occurrences(an, syms) {
  const group = new Set(syms), hits = new Map()
  let grew = true
  while (grew) {
    grew = false; hits.clear()
    for (const w of an.worlds.values()) for (const [doc, r] of w.refs) for (const [k, s] of r.refs) {
      if (!group.has(w.canonical(s))) continue
      const m = hits.get(doc) || hits.set(doc, new Map()).get(doc)
      m.set(k, s)
      for (const x of symbolsOf(an, doc, k)) if (!group.has(x)) { group.add(x); grew = true }
    }
  }
  const list = []
  for (const [doc, m] of hits) { const u = an.units.get(doc); for (const [k, s] of [...m].sort((a, b) => a[0] - b[0])) list.push({ doc, tok: k, from: T(u)[k].from, to: T(u)[k].to, decl: u.declAt.get(k) === s, write: isWrite(an, doc, k) }) }
  return { syms: [...group], list }
}
/** Is the occurrence at token k assigned, or passed as an out parameter? */
export function isWrite(an, doc, k) {
  const u = an.units.get(doc), t = T(u); let a = k; while (t[a - 1]?.v === '.') a -= 2
  let e = k; for (;;) { if (t[e + 1]?.v === '.') e += 2; else if (t[e + 1]?.v === '(') e = close(t, e + 1); else break }
  if (t[e + 1]?.v === ':=' && /^(;|then|else|loop|begin|=>|is|do)$/.test(t[a - 1]?.v || ';')) return true
  return !!outParam(an, doc, a, e)
}
const close = (t, k) => { let d = 0; for (; k < t.length; k++) { if (t[k].v === '(') d++; else if (t[k].v === ')' && --d === 0) return k } return t.length - 1 }
const open = (t, k) => { let d = 0; for (; k >= 0; k--) { if (t[k].v === ')') d++; else if (t[k].v === '(' && d-- === 0) return k } return -1 }
/** Formal parameter that the tokens a..e are the whole actual of. */
function actualOf(an, doc, a, e) {
  const u = an.units.get(doc), t = T(u)
  let s = a, name = null; if (t[a - 1]?.v === '=>') { name = t[a - 2].v; s = a - 2 }
  if (!/^[(,]$/.test(t[s - 1]?.v) || !/^[),]$/.test(t[e + 1]?.v)) return null
  const op = t[s - 1].v === '(' ? s - 1 : open(t, s - 2)
  if (op <= 0 || t[op - 1].k !== 'id') return null
  for (const w of an.worlds.values()) {
    const c = w.refs.get(doc)?.refs.get(op - 1); if (!c?.params) continue
    const i = argsAt(t, op).findIndex(x => x.a === s)
    const p = name ? c.params.find(q => q.lower === name) : c.params[i]
    if (p) return { p, w, callee: c }
  }
  return null
}
const outParam = (an, doc, a, e) => { const r = actualOf(an, doc, a, e); return r && /out/.test(r.p.mode) ? r.p : null }

// ---- applying and checking -------------------------------------------------
export function applyPlan(project, plan) {
  const docs = {}
  for (const [id, text] of Object.entries(project.docs)) {
    const e = plan.edits?.get(id); docs[plan.rename?.get(id) || id] = e ? format(applyEdits(text, merge(e))) : text
  }
  for (const [id, text] of Object.entries(plan.create || {})) docs[id] = format(text)
  for (const id of plan.remove || []) delete docs[id]
  return { ...project, docs }
}
const merge = e => [...e].sort((x, y) => x.from - y.from || x.to - y.to)

// Creating one body turns "needs a body" into "has no matching body" for the others: same problem.
const textOf = p => p.code === 'no-body' ? `no body ${p.sym.lower}` : p.msg
const errorsOf = an => { const m = new Map(); for (const [doc, l] of an.problems) for (const p of l) if (p.severity === 'error') for (const t of p.targets.length ? p.targets : ['*']) { const k = doc + t + textOf(p); m.set(k, { p, doc, n: (m.get(k)?.n || 0) + 1 }) } return m }
function verify(project, library, an, plan, sameTokens = false) {
  if (plan.error) return plan
  const next = applyPlan(project, plan), after = fullAnalysis(next, library)
  const old = errorsOf(an), names = new Map([...(plan.rename || [])].map(([a, b]) => [b, a]))
  for (const [, { p, doc, n }] of errorsOf(after)) {
    const was = [...old.values()].filter(x => textOf(x.p) === textOf(p) && x.doc === (names.get(doc) || doc)).reduce((s, x) => Math.max(s, x.n), 0)
    if (n > was && !(plan.renamed && [...old.values()].some(x => x.doc === (names.get(doc) || doc) && x.p.code === p.code && x.n >= n))) return { error: `This would break ${whereIs(after.units.get(doc), p.from)}: ${p.msg}.` }
  }
  if (sameTokens) {
    // Nothing may refer to something else than before.
    const key = (w, s, ren) => { const c = w.canonical(s); return (c.unit.doc ? ren(c.unit.doc) : c.unit.crate + c.unit.file) + ':' + c.tok }
    for (const [tid, w] of an.worlds) {
      const w2 = after.worlds.get(tid)
      for (const [doc, r] of w.refs) {
        const id = plan.rename?.get(doc) || doc, r2 = w2.refs.get(id)
        for (const k of new Set([...r.refs.keys(), ...r2.refs.keys()])) {
          const x = r.refs.get(k), y = r2.refs.get(k)
          if (x && y && key(w, x, d => plan.rename?.get(d) || d) === key(w2, y, d => d)) continue
          if (!x && !y) continue
          return { error: `"${plan.newName}" already means something else in ${whereIs(after.units.get(id), T(after.units.get(id))[k].from)}.` }
        }
      }
    }
  }
  plan.next = next; plan.after = after
  return plan
}
export const label = id => { const i = docInfo(id); return unitCase(i.name) + (i.board ? ` (${i.board})` : '') + (i.part === 'body' ? ' body' : '') }
const unitCase = n => n.replace(/(^|[._])([a-z])/g, (m, a, b) => a + b.toUpperCase())

// ---- rename ----------------------------------------------------------------
export function rename(project, library, doc, pos, newName, { comments = false } = {}) {
  const an = fullAnalysis(project, library), syms = symbolsAt(an, doc, pos)
  if (!syms.length) return { error: 'There is no name here to rename.' }
  const s = syms[0], crate = syms.find(x => x.unit.origin === 'crate')
  if (crate) return { error: `"${s.name}" is declared in crate ${crate.unit.crate}, which is read-only.` }
  if (!isIdentifier(newName)) return { error: KEYWORDS.has(newName.toLowerCase()) ? `"${newName}" is a reserved word.` : `"${newName}" is not an Ada identifier.` }
  if (newName === s.name) return { error: 'Type a new name.' }
  const isUnit = s === s.unit.main && s.scope === undefined
  if (isUnit && s.unit.board) return { error: 'Board is the fixed name of the package that holds each target\'s wiring.' }
  if (isUnit && s.kind === 'subprogram' && !mainNames(project).some(n => n.toLowerCase() === newName.toLowerCase())) return { error: `The project's procedure is called ${mainNames(project).join(' or ')}. Put other subprograms into packages.` }
  const occ = occurrences(an, syms), edits = new Map(), lost = unclear(an, syms, occ)
  if (lost) return { error: lost }
  for (const o of occ.list) add(edits, o.doc, o.from, o.to, newName)
  let inComments = 0
  const word = new RegExp(`(?<![\\w])${s.name}(?![\\w])`, 'g')
  for (const id of new Set(occ.list.map(o => o.doc))) {
    const u = an.units.get(id)
    for (const c of [...T(u).flatMap(t => [...t.lead, ...t.trail]), ...u.tree.tail]) for (const m of c.text.matchAll(word)) { inComments++; if (comments) add(edits, id, c.from + m.index, c.from + m.index + s.name.length, newName) }
  }
  const ren = new Map()
  if (isUnit) {
    const from = s.unit.name.toLowerCase(), to = (from.includes('.') ? from.slice(0, from.lastIndexOf('.') + 1) : '') + newName.toLowerCase()
    const no = from !== to && foreign(library, to); if (no) return { error: no }
    if (from !== to) for (const id of Object.keys(project.docs)) {
      const i = docInfo(id); if (i.name !== from && !i.name.startsWith(from + '.')) continue
      const n = docId(to + i.name.slice(from.length), i.part, i.board)
      if (project.docs[n]) return { error: `A package named ${unitCase(to)} already exists.` }
      ren.set(id, n)
    }
  }
  const plan = { title: `Rename ${s.name} to ${newName}`, edits, rename: ren, newName, renamed: true, inComments, count: occ.list.length, docs: new Set(occ.list.map(o => o.doc)).size, occ: occ.list, focus: { doc: ren.get(doc) || doc } }
  return verify(project, library, an, plan, true)
}
/** A place that may mean the renamed symbol, but where the analysis cannot tell. */
function unclear(an, syms, occ) {
  const s = syms[0], worlds = [...an.worlds.values()]
  if (s.kind === 'subprogram') for (const o of occ.list) { const u = an.units.get(o.doc); if (worlds.some(w => w.unsure.has(T(u)[o.tok]))) return `${s.name} is overloaded, and it is not clear which one ${whereIs(u, o.from)} means.` }
  if (s.kind === 'subprogram') for (const u of an.units.values()) for (const t of T(u)) if (t.v === s.lower && worlds.some(w => w.unsure.has(t))) return `${s.name} is overloaded, and it is not clear which one ${whereIs(u, t.from)} means.`
  const home = s.unit.name?.toLowerCase(), local = /subprogram|task/.test(s.scope?.owner?.kind) && s.scope.owner.unit === s.unit && s.kind !== 'param'
  for (const u of an.units.values()) {
    if (local && u !== s.unit) continue
    const t = T(u); let sees = null
    for (let k = 0; k < t.length; k++) {
      if (t[k].v !== s.lower || t[k].k !== 'id' || t[k - 1]?.v === "'") continue
      if (worlds.some(w => { const r = w.refs.get(u.doc); return r && (r.refs.has(k) || r.known.has(k)) })) continue
      sees ??= u.name?.toLowerCase() === home || worlds.some(w => w.refs.has(u.doc) && [...w.withed(u)].some(n => n === home || n.startsWith(home + '.')))
      if (sees) return `"${s.name}" also occurs in ${whereIs(u, t[k].from)}, where its meaning is not clear.`
    }
  }
  return null
}
/** Would a new declaration of this name inside S hide or repeat something? */
function taken(an, u, S, name) {
  for (const w of an.worlds.values()) {
    if (!w.refs.has(u.doc)) continue
    const r = w.lookup(name, S.body || u.root, u)?.[0]
    if (r?.guessed && T(u).slice(S.item.a, S.item.b).some(t => t.v === name.toLowerCase())) return `"${name}" is already used in ${S.name}.`
    if (r && !r.standard && !r.guessed) return `"${name}" already means something else in ${whereIs(u, T(u)[S.item.beginAt].from)}.`
    for (const s of u.symbols) if (s.lower === name.toLowerCase() && s.tok >= S.item.a && s.tok < S.item.b) return `"${name}" is already declared in ${S.name}.`
  }
  return null
}
/** Is the first part of this package name in use by a crate or by the language? */
export function foreign(library, name) {
  const root = name.split('.')[0].toLowerCase()
  if (STANDARD.has(name.toLowerCase())) return `${name} is predefined in every Ada program.`
  if (PREDEFINED.has(root)) return `Names starting with ${name.split('.')[0]} belong to the Ada standard library or the compiler.`
  const c = library.crates.find(x => Object.keys(x.specs).some(f => f.replace(/(\.ads|-.*)$/, '') === root))
  return c ? `Names starting with ${name.split('.')[0]} belong to crate ${c.name}.` : null
}
export const mainNames = p => /^main$/i.test(p.name) ? ['Main'] : ['Main', p.name]
function add(edits, doc, from, to, insert) { (edits.get(doc) || edits.set(doc, []).get(doc)).push({ from, to, insert }) }

// ---- finding statements ----------------------------------------------------
/** Innermost subprogram body around token k, with its symbol. */
function enclosing(u, k) {
  let best = null
  for (const s of u.symbols) if (s.item && /^(subprogramBody|entryBody|taskBody)$/.test(s.item.kind) && s.item.a <= k && k < s.item.b && s.item.beginAt <= k && (!best || s.item.a >= best.item.a)) best = s
  return best
}
function statementRun(body, a, b) {              // smallest run of whole statements covering tokens a..b
  const visit = list => {
    const i = list.findIndex(x => x.b > a), j = list.findLastIndex(x => x.a < b)
    if (i < 0 || j < i) return null
    if (i === j) for (const s of list[i].segs) if (s.items && s.items !== list[i].decls && s.items.length && s.items[0].a <= a && s.items[s.items.length - 1].b >= b) { const r = visit(s.items); if (r) return r }
    return { list, i, j, a: list[i].a, b: list[j].b }
  }
  return visit(body.stmts)
}
const selection = (u, from, to) => { const t = T(u); let a = t.findIndex(x => x.to > from), b = t.findLastIndex(x => x.from < to); if (from === to) { a = tokenAt(u, from); b = a } return a < 0 || b < a ? null : [a, b + 1] }
const slice = (u, a, b) => u.src.slice(T(u)[a].from, T(u)[b - 1].to)
const startOf = (u, it) => { const t = T(u)[it.a0 ?? it.a]; const l = t.lead; let i = l.length; while (i > 0 && !(i < l.length && l[i].blank)) i--; return l.length ? l[i].from : t.from }
const markText = (u, range) => { const t = T(u); let k = range[0]; while (t[k].k === 'kw') k++; let e = k + 1; while (t[e]?.v === '.' ) e += 2; if (t[e]?.v === "'") e += 2; return slice(u, k, e) }

// ---- extract subprogram ----------------------------------------------------
export function extractProcedure(project, library, doc, from, to, name) {
  const an = fullAnalysis(project, library), u = an.units.get(doc), sel = selection(u, from, to)
  if (u.tree.errors.length) return { error: 'Fix the syntax errors first.' }
  if (!sel) return { error: 'Select one or more statements.' }
  const S = enclosing(u, sel[0])
  if (!S || sel[1] > S.item.endAt) return { error: 'Select statements inside one subprogram.' }
  const run = statementRun(S.item, sel[0], sel[1]); if (!run) return { error: 'Select one or more statements.' }
  if (!isIdentifier(name)) return { error: `"${name}" is not an Ada identifier.` }
  const used = taken(an, u, S, name); if (used) return { error: used }
  const t = T(u)
  let loops = 0
  for (let k = run.a; k < run.b; k++) {
    if (t[k].k !== 'kw') continue
    if (t[k].v === 'loop') loops += t[k - 1].v === 'end' ? -1 : 1
    if (t[k].v === 'return' ) return { error: `The selection contains "return", which would then only leave ${name}.` }
    if (t[k].v === 'exit' && t[k + 1].k === 'id' && !t.slice(run.a, run.b).some((x, i) => x.v === t[k + 1].v && t[run.a + i + 1].v === ':')) return { error: `The selection contains an "exit" from loop ${t[k + 1].s} outside it.` }
    if (t[k].v === 'exit' && loops === 0) return { error: 'The selection contains an "exit" from a loop outside it.' }
    if (t[k].v === 'goto' || t[k].v === 'accept' || t[k].v === 'requeue') return { error: `Statements with "${t[k].v}" cannot be extracted.` }
  }
  const w = [...an.worlds.values()].find(x => x.refs.has(doc)), refs = w.refs.get(doc).refs
  const vars = new Map(); let calls = false; let nested = S.scope === undefined || !u.main.members || S.scope.owner?.kind === 'protected'
  for (let k = run.a; k < run.b; k++) {
    const s = refs.get(k); if (!s || s.unit !== u || s.kind === 'label') continue
    const c = w.canonical(s) === s ? s : s
    if (c.tok >= run.a && c.tok < run.b) continue                             // declared inside the selection
    if (!(c.tok >= S.item.a && c.tok < S.item.b) || c === S) continue         // visible from outside anyway
    if (c.kind === 'component') continue
    if (c.kind === 'param' && c.of !== S && t[k + 1].v === '=>') continue      // formal name of a nested subprogram
    if (c.kind !== 'object' && c.kind !== 'param') { nested = true; if (c.kind === 'subprogram') calls = true; continue }
    if (t[k - 1]?.v === '.' ) continue
    const v = vars.get(c) || vars.set(c, { s: c, read: false, write: false, first: null }).get(c)
    const wr = isWrite(an, doc, k), op = actualOf(an, doc, k, k), partial = wr && (t[k + 1].v === '.' || t[k + 1].v === '(')
    const top = run.list.slice(run.i, run.j + 1).some(it => it.kind === 'plain' && it.a <= k && k < it.b)
    if (!v.first) v.first = wr && !partial && top && !(op && op.p.mode === 'in out') && !readsIn(k) ? 'out' : 'in out'
    v.write ||= wr; v.read ||= !wr
  }
  // `for Item of Data`: writing Item writes Data.
  for (let k = run.a; k < run.b; k++) {
    const s = refs.get(k); if (!s?.loop || !isWrite(an, doc, k)) continue
    let e = s.tok; while (t[e].v !== 'loop' && t[e].v !== 'of') e++
    const v = t[e].v === 'of' && vars.get(refs.get(e + 1)); if (v) { v.write = true; v.first = 'in out' }
  }
  // Nested subprograms may change variables of S behind the back of a copied parameter.
  if (calls) for (const c of [...vars.keys()]) if (c.tok < S.item.beginAt) vars.delete(c)
  function readsIn(k) {                          // X := X + 1 reads X first
    let e = k; while (t[e].v !== ';') e++
    for (let i = k + 1; i < e; i++) if (refs.get(i) === refs.get(k)) return true
    return false
  }
  const formals = [], actuals = []
  for (const v of vars.values()) {
    const s = v.s; let type = s.type ? markText(u, s.type) : null
    if (s.loop && !s.type) type = loopType(u, s, refs, w)
    if (!type) {
      if (s.constant && s.init) { nested = true; continue }                   // named number: reachable when nested
      return { error: `The type of "${s.name}" is not known here, so it cannot become a parameter.` }
    }
    if (t[s.type?.[0]]?.k === 'kw') return { error: `"${s.name}" has an anonymous type and cannot become a parameter.` }
    formals.push(`${s.name} : ${v.write ? v.first + ' ' : ''}${type}`); actuals.push(s.name)
  }
  const list = formals.length ? ` (${formals.join('; ')})` : ''
  const text = `procedure ${name}${list} is\nbegin\n${comments0(u, run)}${slice(u, run.a, run.b)}${trailing(u, run.b)}\nend ${name};\n\n`
  const edits = new Map()
  const at = nested ? (u.src.lastIndexOf('\n', T(u)[S.item.beginAt].from) + 1) : startOf(u, S.item)
  add(edits, doc, at, at, (nested ? '\n' : '') + text)
  const cut = t[run.a].lead.length ? t[run.a].lead[0].from : t[run.a].from
  const end = t[run.b - 1].trail.length ? t[run.b - 1].trail.at(-1).to : t[run.b - 1].to
  add(edits, doc, cut, end, `${name}${actuals.length ? ` (${actuals.join(', ')})` : ''};`)
  return verify(project, library, an, { title: `Extract procedure ${name}`, edits, focus: { doc, find: name }, summary: `procedure ${name}${list}`, where: nested ? `inside ${S.name}` : `before ${S.name}` })
}
const comments0 = (u, run) => { const l = T(u)[run.a].lead; return l.length ? u.src.slice(l[0].from, l.at(-1).to) + '\n' : '' }
const trailing = (u, b) => { const l = T(u)[b - 1].trail; return l.length ? '  ' + u.src.slice(l[0].from, l.at(-1).to) : '' }
function loopType(u, s, refs, w) {
  if (s.handler) return null
  const t = T(u); let k = s.tok + 2; if (t[k]?.v === 'reverse') k++
  if (t[s.tok + 1].v !== 'in') return null
  let e = k; while (t[e].v !== 'loop') { if (t[e].v === "'") return null; e++ }
  let plain = true
  for (let i = k; i < e; i++) {
    const r = refs.get(i); if (r?.kind === 'type') return slice(u, k, i + 1)
    if (t[i].k !== 'id' || t[i + 1].v === '.') continue
    if (!r?.type) { if (!(r?.kind === 'object' && r.constant)) plain = false; continue }
    const ts = w.typeOf(r); if (ts) return nameOfType(ts, u)
    const m = markText(r.unit, r.type); if (!/^(Integer|Natural|Positive)$/i.test(m)) return STANDARD.has(m.toLowerCase()) ? m : null
  }
  return plain || [...Array(e - k).keys()].every(i => t[k + i].k !== 'id' || refs.get(k + i)?.type || t[k + i + 1].v === '.') ? 'Integer' : null
}

/** How a unit can write a type: directly, with its package, or not at all. */
const nameOfType = (ts, u) => ts.unit === u ? ts.name : ts.scope === ts.unit.main.members && !ts.private && !ts.unit.main.generic ? `${ts.unit.name}.${ts.name}` : null

// ---- extract constant ------------------------------------------------------
export function constantAt(an, doc, from, to) {
  const u = an.units.get(doc), sel = u && selection(u, from, to); if (!sel) return null
  const [a, b] = sel, t = T(u)
  if (b - a === 1 && !/^(num|str|char)$/.test(t[a].k)) return null
  return { u, a, b, t }
}
export function extractConstant(project, library, doc, from, to, name, { all = true } = {}) {
  const an = fullAnalysis(project, library), c = constantAt(an, doc, from, to)
  if (!c) return { error: 'Put the cursor on a literal, or select an expression.' }
  if (!isIdentifier(name)) return { error: `"${name}" is not an Ada identifier.` }
  const { u, a, b, t } = c, S = enclosing(u, a)
  if (!S) return { error: 'Only expressions inside a subprogram can become a constant.' }
  const used = taken(an, u, S, name); if (used) return { error: used }
  const single = b - a === 1; let type = ''
  if (single && t[a].k === 'str') type = 'String'
  else if (!(single && t[a].k === 'num')) {
    const act = actualOf(an, doc, a, b - 1)
    if (act) {
      const ts = act.w.typeOf(act.p)
      type = ts ? (ts.unit === u ? ts.name : ts.unit.main.members?.decls.has(ts.lower) ? `${ts.unit.name}.${ts.name}` : '') : markText(act.p.unit, act.p.type)
    } else if (t[a - 1].v === ':=' && t[b].v === ';') {
      let k = a - 2; while (t[k - 1].v === '.' ) k -= 2
      const w = [...an.worlds.values()].find(x => x.refs.has(doc)), s = w.refs.get(doc).refs.get(a - 2)
      if (s?.type && s.unit === u) type = markText(u, s.type)
    }
    if (!type) return { error: 'Select a literal, a whole argument or the whole right-hand side of an assignment.' }
  }
  const w = [...an.worlds.values()].find(x => x.refs.has(doc)), refs = w.refs.get(doc).refs
  for (let k = a; k < b; k++) { const s = refs.get(k); if (s && s.unit === u && s.tok >= S.item.beginAt && s.tok < S.item.b) return { error: `"${s.name}" exists only inside the statements, so this cannot be a constant.` }; if (s && ((s.kind === 'object' && (!s.constant || s.loop)) || (s.kind === 'param' && /out/.test(s.mode)))) return { error: `"${s.name}" is a variable, so its value here is not constant.` }
    if (s?.kind === 'subprogram') return { error: `"${s.name}" is called again each time, so its result here is not constant.` }
    if (!s && t[k].k === 'id' && t[k - 1].v !== "'" && t[k + 1].v !== '=>' && !STANDARD.has(t[k].v) && !(PREDEFINED.has(t[k].v) && t[k + 1].v === '.')) return { error: `It is not known here whether "${t[k].s}" always has the same value.` } }
  const value = slice(u, a, b), edits = new Map(), spots = []
  if (single && t[a].k !== 'char') for (let k = S.item.beginAt; k < S.item.endAt; k++) if (k !== a && t[k].k === t[a].k && (t[a].k === 'num' ? num(t[k].s) === num(t[a].s) && !Number.isNaN(num(t[a].s)) : t[k].s === t[a].s)) spots.push(k)
  for (const k of all ? [a, ...spots] : [a]) add(edits, doc, t[k].from, k === a ? t[b - 1].to : t[k].to, name)
  const usesLocal = [...Array(b - a).keys()].some(i => { const s = refs.get(a + i); return s && s.unit === u && s.tok >= S.item.isAt && s.tok < S.item.beginAt })
  const at = usesLocal ? u.src.lastIndexOf('\n', t[S.item.beginAt].from) : t[S.item.isAt].trail.length ? t[S.item.isAt].trail.at(-1).to : t[S.item.isAt].to
  const text = `${name} : constant ${type ? type + ' ' : ''}:= ${value};`
  add(edits, doc, at, at, `\n${text}`)
  return verify(project, library, an, { title: `Extract constant ${name}`, edits, focus: { doc, find: name }, summary: text, others: spots.length })
}

// ---- calls -----------------------------------------------------------------
/** Switch the call at the cursor between positional and named association. */
export function toggleNamed(project, library, doc, pos) {
  const an = fullAnalysis(project, library), u = an.units.get(doc), t = T(u)
  let k = tokenAt(u, pos); if (k < 0) k = t.findIndex(x => x.from >= pos)
  let o = t[k + 1]?.v === '(' && t[k].k === 'id' ? k + 1 : open(t, t[k]?.v === '(' ? k : k - 1)
  for (; o > 0; o = open(t, o - 1)) {
    for (const w of an.worlds.values()) {
      const s = w.refs.get(doc)?.refs.get(o - 1); if (!s?.params?.length || u.declAt.has(o - 1)) continue
      const args = argsAt(t, o); if (!args.length) continue
      const edits = new Map(), named = args.every(x => x.name)
      if (named) {
        if (!args.every((x, i) => s.params[i]?.lower === x.name)) return { error: 'The arguments are not in declaration order, so their names have to stay.' }
        for (const x of args) add(edits, doc, t[x.a].from, t[x.a + 2].from, '')
      } else args.forEach((x, i) => { if (!x.name && s.params[i]) add(edits, doc, t[x.a].from, t[x.a].from, s.params[i].name + ' => ') })
      return verify(project, library, an, { title: `${named ? 'Remove' : 'Add'} parameter names in ${s.name}`, edits, focus: { doc, pos: t[o].from } })
    }
  }
  return { error: 'Put the cursor inside a call with arguments.' }
}

// ---- context clauses -------------------------------------------------------
export function withEdits(u, add_, remove = []) {
  const t = T(u), edits = [], items = [...new Set(u.withs.map(w => w.item))]
  const gone = new Set(remove.map(n => n.toLowerCase())), have = new Set(u.withs.map(w => w.name.toLowerCase()))
  for (const it of items) {
    const all = u.withs.filter(w => w.item === it), keep = all.filter(w => !gone.has(w.name.toLowerCase()))
    if (keep.length === all.length) continue
    if (!keep.length) { let e = t[it.b - 1].trail.length ? t[it.b - 1].trail.at(-1).to : t[it.b - 1].to; if (u.src[e] === '\n') e++; edits.push({ from: t[it.a].from, to: e, insert: '' }) }
    else edits.push({ from: t[all[0].a].from, to: t[all.at(-1).b - 1].to, insert: keep.map(w => w.name).join(', ') })
  }
  const fresh = [...new Set(add_)].filter(n => !have.has(n.toLowerCase()))
  if (fresh.length) {
    const txt = fresh.sort().map(n => `with ${n};`).join('\n'), last = items.at(-1)
    if (last) { const tk = t[last.b - 1], at = tk.trail.length ? tk.trail.at(-1).to : tk.to; edits.push({ from: at, to: at, insert: '\n' + txt }) }
    else { const at = t[u.item.a0 ?? u.item.a].from; edits.push({ from: at, to: at, insert: txt + '\n\n' }) }
  }
  return edits
}
/** Remove unused context clauses, add missing ones, one sorted clause per line. */
export function organizeWiths(project, library, an, doc) {
  const u = an.units.get(doc); if (u.tree.errors.length) return { error: 'Fix the syntax errors first.' }
  const ps = an.problems.get(doc) || [], unused = ps.filter(p => p.code === 'unused-with').map(p => p.name.toLowerCase()), missing = ps.filter(p => p.code === 'missing-with').map(p => p.name)
  const names = [...new Map([...u.withs.map(w => w.name).filter(n => !unused.includes(n.toLowerCase())), ...missing].map(n => [n.toLowerCase(), n])).values()].sort((x, y) => x.localeCompare(y))
  const t = T(u), items = [...new Set(u.withs.map(w => w.item))]
  const plain = items.every((it, i) => (!i || (items[i - 1].b === it.a && !t[it.a].lead.length)) && !t[it.b - 1].trail.length && t[it.a].v === 'with')
  const edits = new Map()
  if (items.length && plain) {
    const text = names.map(n => `with ${n};`).join('\n'), from = t[items[0].a].from, to = t[items.at(-1).b - 1].to
    if (u.src.slice(from, to).replace(/\s+/g, ' ') !== text.replace(/\s+/g, ' ')) edits.set(doc, [{ from, to, insert: text }])
  } else { const e = withEdits(u, missing, unused); if (e.length) edits.set(doc, e) }
  if (!edits.size) return { error: 'The with clauses are already in order.' }
  return verify(project, library, fullAnalysis(project, library), { title: 'Organize with clauses', edits, focus: { doc } })
}

// ---- bodies and new subprograms -------------------------------------------
const stub = s => s.kind === 'task' ? `task body ${s.name} is\nbegin\n   null;  --  TODO: implement\nend ${s.name};` : s.function ? `${signature(s)} is\n  (raise Program_Error);  --  TODO: implement` : `${signature(s)} is\nbegin\n   null;  --  TODO: implement\nend ${s.name};`
function insertBeforeEnd(u, text) {              // before `begin`/`private`/`end` of a package
  const line = u.item.segs.find((s, i) => i > 1 && s.line)?.line[0] ?? u.item.segs.at(-1).line[0], t = T(u)[line]
  const at = t.lead.length ? t.lead[0].from : t.from
  return { from: at, to: at, insert: `\n${text}\n` }
}
export function createBody(project, library, doc, syms = null) {
  const an = fullAnalysis(project, library), u = an.units.get(doc), i = docInfo(doc)
  if (u.main?.kind !== 'package') return { error: 'Only packages have a separate body.' }
  const w = [...an.worlds.values()].find(x => x.refs.has(doc)), need = u.main.members.all.filter(s => /^(subprogram|task)$/.test(s.kind) && s.part === 'spec' && !s.complete && !s.abstract && !s.instance && !w.completion.has(s) && !s.item.renames && (!syms || syms.includes(s.lower)))
  if (!need.length) return { error: 'Nothing here is waiting for a body.' }
  const bodyId = docId(i.name, 'body', i.board), text = need.map(stub).join('\n\n'), plan = { title: `Create ${need.length === 1 ? `body of ${need[0].name}` : `${need.length} bodies`}`, edits: new Map(), create: {}, focus: { doc: bodyId, find: need[0].name } }
  const b = an.units.get(bodyId)
  if (b) add(plan.edits, bodyId, ...Object.values(insertBeforeEnd(b, text))); else plan.create[bodyId] = `package body ${u.name} is\n\n${text}\n\nend ${u.name};\n`
  return verify(project, library, an, plan)
}
/** Declare a subprogram that a call uses but nothing defines yet. */
export function createSubprogram(project, library, doc, p) {
  const an = fullAnalysis(project, library), u = an.units.get(doc), t = T(u), k = t.findIndex(x => x.from === p.from), name = t[k].s
  const w = [...an.worlds.values()].find(x => x.refs.has(doc)), refs = w.refs.get(doc).refs
  let a = k; while (t[a - 1].v === '.') a -= 2
  const isStmt = /^(;|then|else|loop|begin|=>|is|do)$/.test(t[a - 1].v) && /^[(;]$/.test(t[k + 1].v)
  if (!isStmt) return { error: 'Only a procedure can be created from a call.' }
  const used = new Set(), formals = t[k + 1].v !== '(' ? [] : argsAt(t, k + 1).map((x, i) => {
    const s0 = x.name ? x.a + 2 : x.a, s = refs.get(x.b - 1), solo = s && x.b - s0 <= 3
    let type = 'Integer', nm = x.name ? t[x.a].s : solo && s.kind !== 'literal' ? s.name : null
    if (/^(true|false)$/.test(t[s0].v)) { type = 'Boolean'; nm ||= 'Enable' } else if (t[s0].k === 'str') { type = 'String'; nm ||= 'Text' }
    else if (solo) { const ts = w.typeOf(s); type = ts && ts.unit !== u && ts.unit.main.members?.decls.has(ts.lower) ? `${ts.unit.name}.${ts.name}` : s.type ? markText(s.unit, s.type) : 'Integer' }
    nm ||= t[s0].k === 'num' ? 'Value' : 'Item'; while (used.has(nm.toLowerCase())) nm += `_${i + 1}`; used.add(nm.toLowerCase())
    return `${nm} : ${type}`
  })
  const head = `procedure ${name}${formals.length ? ` (${formals.join('; ')})` : ''}`, bodyText = `${head} is\nbegin\n   null;  --  TODO: implement\nend ${name};`
  const plan = { title: `Create ${head}`, edits: new Map(), create: {}, focus: { doc, find: name } }
  if (p.code === 'no-member') {
    const own = [...an.units.values()].filter(x => x.part === 'spec' && x.name?.toLowerCase() === p.owner.full?.toLowerCase())
    if (!own.length) return { error: `"${p.owner.name}" is not a package of this project.` }
    for (const s of own) {
      add(plan.edits, s.doc, ...Object.values(insertBeforeEnd(s, head + ';')))
      const bid = docId(s.name, 'body', s.board), b = an.units.get(bid)
      if (b) add(plan.edits, bid, ...Object.values(insertBeforeEnd(b, bodyText))); else plan.create[bid] = `package body ${s.name} is\n\n${bodyText}\n\nend ${s.name};\n`
    }
    plan.focus = { doc: docId(own[0].name, 'body', own[0].board), find: name }
  } else {
    const S = enclosing(u, k); if (!S) return { error: 'No enclosing subprogram.' }
    const nested = S.scope === undefined, at = nested ? u.src.lastIndexOf('\n', t[S.item.beginAt].from) + 1 : startOf(u, S.item)
    add(plan.edits, doc, at, at, (nested ? '\n' : '') + bodyText + '\n\n')
  }
  return verify(project, library, an, plan)
}

// ---- move ------------------------------------------------------------------
export function movable(an, syms) {
  const s = syms[0]
  return syms.length === 1 && s.kind === 'subprogram' && s.unit.origin === 'project' && !s.unit.board && s.scope === s.unit.main.members && s.unit.main.kind === 'package' && !s.instance
}
/** Move a package-level subprogram to another package; callers follow. */
export function moveSubprogram(project, library, doc, pos, targetName) {
  const an = fullAnalysis(project, library), syms = symbolsAt(an, doc, pos)
  if (!syms.length || !movable(an, syms)) return { error: 'Put the cursor on a subprogram declared in one of your packages.' }
  const s = syms[0], from = s.unit, w = [...an.worlds.values()].find(x => x.refs.has(from.doc)), body = w.completion.get(s) || (s.item.kind !== 'subprogram' || s.complete ? s : null)
  const to = targetName.toLowerCase(); if (to === from.name.toLowerCase()) return { error: `${s.name} is already in ${from.name}.` }
  if (!targetName.split('.').every(isIdentifier)) return { error: `"${targetName}" is not a package name.` }
  const no = foreign(library, targetName); if (no) return { error: no }
  if (mainNames(project).some(n => n.toLowerCase() === to)) return { error: `${targetName} is the project's procedure, not a package.` }
  const spec = an.units.get(docId(to, 'spec')), tgtBody = an.units.get(docId(to, 'body')), target = spec?.name || targetName
  if (spec && (spec.main?.kind !== 'package' || !spec.main.members)) return { error: `${targetName} is not a package.` }
  if (!spec && an.units.has(docId(to, 'body'))) return { error: `${targetName} is not a package.` }
  if (to === 'board') return { error: 'Board exists once per target. Portable code belongs in another package.' }
  const old = from.name.toLowerCase(), needSpec = new Set(), needBody = new Set(), group = new Set([s, body].filter(Boolean))
  const text = (sym, need) => {                  // declaration text with names re-qualified for its new home
    const u = sym.unit, r = w.refs.get(u.doc).refs, it = sym.item, t = T(u), edits = [], base = startOf(u, it)
    const end = t[it.b - 1].trail.length ? t[it.b - 1].trail.at(-1).to : t[it.b - 1].to
    for (let k = it.a; k < it.b; k++) {
      const x = r.get(k); if (!x || t[k].k !== 'id') continue
      const c = w.canonical(x)
      if (c === s || (x.tok >= it.a && x.tok < it.b && x.unit === u)) continue
      if (t[k - 1]?.v === '.') continue
      if (c.kind === 'component' || (c.kind === 'param' && c.of !== s)) continue
      const main = c.unit.main
      if (c === main) { need.add(longest(w, u, r, k)); continue }
      const publicMember = c.scope === main.members && !c.private && !(c.unit.part === 'body')
      if (!publicMember) { if (c.unit.name.toLowerCase() === old || c.unit.origin === 'project') return { error: `${s.name} uses "${c.name}", which only the body of ${c.unit.name} can see.` }; continue }
      if (c.unit.name.toLowerCase() === to) continue
      const near = to.startsWith(c.unit.name.toLowerCase() + '.')
      if (!near) { edits.push({ from: t[k].from - base, to: t[k].from - base, insert: c.unit.name + '.' }); need.add(c.unit.name) }
    }
    // The target package itself needs no prefix inside its own text.
    const raw = u.src.slice(base, end); return { text: applyEdits(raw, edits) }
  }
  const declText = s === body ? null : text(s, needSpec), bodyText = body ? text(body, needBody) : null
  for (const x of [declText, bodyText]) if (x?.error) return x
  const plan = { title: `Move ${s.name} to ${target}`, edits: new Map(), create: {}, focus: { doc: docId(to, body ? 'body' : 'spec'), find: s.name }, summary: `${from.name}.${s.name} → ${target}.${s.name}` }
  const occ = occurrences(an, [s]).list.filter(o => ![s, body].some(x => x && x.unit.doc === o.doc && o.tok >= x.item.a && o.tok < x.item.b))
  // Callers.
  const callers = new Set()
  if (body && body !== s && !needsBody(w, from, s)) {
    const rest = body.unit.item.decls.filter(it => it !== body.item && !/^(use|pragma)$/.test(it.kind))
    if (rest.length || body.unit.item.stmts?.length) return { error: `${from.name} would keep a body although nothing in it is declared to the outside any more. Move or remove the rest first.` }
    plan.remove = [body.unit.doc]
  }
  for (const o of occ) {
    const u = an.units.get(o.doc), t = T(u); let a = o.tok; while (t[a - 1]?.v === '.') a -= 2
    const home = u.name.toLowerCase() === to
    add(plan.edits, o.doc, t[a].from, t[o.tok].to, home ? s.name : `${target}.${s.name}`); if (!home) callers.add(o.doc)
  }
  // Remove from the old package.
  for (const x of group) {
    const u = x.unit, t = T(u), last = t[x.item.b - 1]; let e = last.trail.length ? last.trail.at(-1).to : last.to; while (/[ \t\n]/.test(u.src[e] || '')) e++
    add(plan.edits, u.doc, startOf(u, x.item), e, '')
  }
  // A private helper gets a declaration in its new package.
  const ops = operatorTypes(an, w, s, body || s, to); if (ops.error) return ops
  ops.need.forEach(n => needBody.add(n)); const useType = ops.marks.map(m => `use type ${m};\n`).join('')
  const newDecl = declText?.text || signature(s) + ';', isExprOnly = s === body && s.complete
  const withs = (set, own) => [...set].filter(n => n.toLowerCase() !== own && !own.startsWith(n.toLowerCase() + '.'))
  const sigNeeds = new Set(needSpec); if (!declText) needBody.forEach(n => sigNeeds.add(n))
  if (spec) { add(plan.edits, spec.doc, ...Object.values(insertBeforeEnd(spec, isExprOnly ? useType + bodyText.text : newDecl))); withEdits(spec, withs(sigNeeds, to).filter(n => !ownWiths(spec).has(n.toLowerCase()))).forEach(e => add(plan.edits, spec.doc, e.from, e.to, e.insert)) }
  else plan.create[docId(to, 'spec')] = `${withs(sigNeeds, to).map(n => `with ${n};\n`).join('')}\npackage ${target} is\n\n${isExprOnly ? useType + bodyText.text : newDecl}\n\nend ${target};\n`
  if (bodyText && !isExprOnly) {
    if (tgtBody) { add(plan.edits, tgtBody.doc, ...Object.values(insertBeforeEnd(tgtBody, useType + bodyText.text))); withEdits(tgtBody, withs(needBody, to).filter(n => !w.withed(tgtBody).has(n.toLowerCase()))).forEach(e => add(plan.edits, tgtBody.doc, e.from, e.to, e.insert)) }
    else plan.create[docId(to, 'body')] = `${withs(needBody, to).map(n => `with ${n};\n`).join('')}\npackage body ${target} is\n\n${useType}${bodyText.text}\n\nend ${target};\n`
  }
  for (const id of callers) { const u = an.units.get(id); if (u.name.toLowerCase().startsWith(to + '.') || w.withed(u).has(to)) continue; withEdits(u, [target]).forEach(e => add(plan.edits, id, e.from, e.to, e.insert)) }
  const done = verify(project, library, an, plan); if (done.error) return done
  const loop = specCycle(fullAnalysis(done.next, library)); if (loop) return { error: `This would make ${loop.join(' and ')} depend on each other.` }
  // Drop with clauses the move left behind.
  return tidy(project, library, done, an)
}
const ownWiths = u => new Set(u.withs.map(x => x.name.toLowerCase()))
/** Types whose operators the moved text uses; its new home needs a use type clause for them. */
function operatorTypes(an, w, s, body, to) {
  const u = body.unit, t = T(u), r = w.refs.get(u.doc).refs, marks = new Set(), need = new Set(), OP = /^([-+*\/&=<>]|\/=|<=|>=|\*\*|mod|rem|and|or|xor|not|abs)$/
  for (let k = body.item.a; k < body.item.b; k++) {
    const x = r.get(k); if (!x || t[k + 1]?.v === '.' || t[k + 1]?.v === '=>') continue
    const owner = x.kind === 'component' && x.scope?.owner, home = owner && x.unit.name?.toLowerCase()
    if (owner && (x.private || owner.private || x.unit.part === 'body') && x.unit !== u.item && to !== home && !to.startsWith(home + '.') && !(x.unit.part === 'body' && owner.scope?.owner?.kind === 'subprogram')) return { error: `${s.name} uses "${x.name}", which only package ${x.unit.name} can see.` }
    let a = k; while (t[a - 1]?.v === '.') a -= 2
    let e = k; while (t[e + 1]?.v === '(') e = close(t, e + 1)
    if (!OP.test(t[a - 1]?.v) && !(OP.test(t[e + 1]?.v) && !(t[e + 1].v === 'and' && t[e + 2].v === 'then') && !(t[e + 1].v === 'or' && t[e + 2].v === 'else'))) continue
    const c = w.canonical(x), ts = c.kind === 'type' ? null : w.typeOf(c); if (!ts || !c.type) continue
    if (ts.unit.name?.toLowerCase() === to) continue
    const cu = c.unit, m = markText(cu, c.type); let i = c.type[0]; while (T(cu)[i].k === 'kw') i++
    const root = [...an.worlds.values()].map(z => z.refs.get(cu.doc)?.refs.get(i)).find(Boolean)
    if (!root) continue
    if (root === root.unit.main) { marks.add(m); need.add(root.unit.name) }
    else if (root.scope === root.unit.main.members && !root.private && root.unit.part === 'spec' && root.unit.origin === 'project') { marks.add(`${root.unit.name}.${m}`); need.add(root.unit.name) }
    else return { error: `${s.name} uses operators of "${m}", which is not visible outside ${cu.name}.` }
  }
  return { marks: [...marks], need }
}
function longest(w, u, r, k) { let e = k, n = r.get(k).unit.name; while (T(u)[e + 1]?.v === '.' && r.get(e + 2) && r.get(e + 2) === r.get(e + 2).unit.main) { e += 2; n = r.get(e).unit.name } return n }
function tidy(project, library, plan, before) {
  const an = fullAnalysis(plan.next, library)
  for (const [id, l] of an.problems) {
    const u = an.units.get(id), was = (before.problems.get(id) || []).filter(p => p.code === 'unused-with').map(p => p.name), gone = l.filter(p => p.code === 'unused-with' && !was.includes(p.name)).map(p => p.name)
    if (gone.length) plan.next.docs[id] = format(applyEdits(u.src, merge(withEdits(u, [], gone))))
  }
  plan.after = fullAnalysis(plan.next, library)
  const now = errorsOf(plan.after), was = errorsOf(before)
  for (const { p, doc } of now.values()) if (![...was.values()].some(x => textOf(x.p) === textOf(p))) return { error: `This would break ${whereIs(an.units.get(doc), p.from)}: ${p.msg}.` }
  return plan
}
export function specCycle(an) {
  for (const w of an.worlds.values()) {
    const g = new Map(); for (const u of w.specs.values()) if (u.origin === 'project') g.set(u.name.toLowerCase(), u.withs.map(x => x.name.toLowerCase()).flatMap(n => n.split('.').map((_, i, a) => a.slice(0, i + 1).join('.'))))
    const state = new Map(), path = []
    const visit = n => { if (state.get(n) === 2 || !g.has(n)) return null; if (state.get(n) === 1) return path.slice(path.indexOf(n)); state.set(n, 1); path.push(n); for (const m of g.get(n)) { const r = visit(m); if (r) return r } path.pop(); state.set(n, 2); return null }
    for (const n of g.keys()) { const r = visit(n); if (r) return r.map(x => w.specs.get(x).name) }
  }
  return null
}

// ---- quick fixes -----------------------------------------------------------
export function nearest(name, names) {
  const dist = (a, b) => { const d = [...Array(b.length + 1).keys()]; for (let i = 1; i <= a.length; i++) { let p = d[0]; d[0] = i; for (let j = 1; j <= b.length; j++) { const q = d[j]; d[j] = Math.min(d[j] + 1, d[j - 1] + 1, p + (a[i - 1] === b[j - 1] ? 0 : 1)); p = q } } return d[b.length] }
  const n = name.toLowerCase(), r = [...new Set(names)].map(x => [dist(n, x.toLowerCase()), x]).sort((a, b) => a[0] - b[0])[0]
  return r && r[0] > 0 && r[0] <= Math.max(1, Math.floor(name.length / 3)) ? r[1] : null
}
/** Offers for one problem: [{ title, run() -> plan }]. */
export function quickFixes(project, library, an, p) {
  const doc = p.doc, u = an.units.get(doc), out = [], edit = (title, e) => out.push({ title, run: () => verify(project, library, fullAnalysis(project, library), { title, edits: new Map([[doc, e]]), focus: { doc, pos: p.from } }) })
  const here = u?.src.slice(p.from, p.to)
  if (p.code === 'missing-with') edit(`Add "with ${p.name};"`, withEdits(u, [p.name]))
  if (p.code === 'unused-with') edit(`Remove "with ${p.name};"`, withEdits(u, [], [p.name]))
  if (p.near) { const n = nearest(here, p.near); if (n) edit(`Change to "${n}"`, [{ from: p.from, to: p.to, insert: n }]) }
  if (p.code === 'undefined' || p.code === 'no-member') {
    const k = T(u).findIndex(x => x.from === p.from), t = T(u); let a = k; while (t[a - 1]?.v === '.') a -= 2
    if (/^(;|then|else|loop|begin|=>)$/.test(t[a - 1]?.v) && /^[(;]$/.test(t[k + 1]?.v) && (p.code === 'undefined' || p.owner?.unit.origin === 'project')) out.push({ title: `Create procedure "${here}"${p.owner ? ` in ${p.owner.name}` : ''}`, run: () => createSubprogram(project, library, doc, p) })
  }
  if (p.code === 'no-body' && p.sym.kind !== 'protected') out.push({ title: `Create the body of "${p.sym.name}"`, run: () => createBody(project, library, doc, [p.sym.lower]) })
  if (p.code === 'unused' && p.sym?.item && p.sym.kind !== 'type') {
    const it = p.sym.item, t = T(u), names = t[it.a + 1]?.v === ','
    if (!names) { const l = t[it.b - 1]; let e = l.trail.length ? l.trail.at(-1).to : l.to; if (u.src[e] === '\n') e++; edit(`Remove "${p.sym.name}"`, [{ from: startOf(u, it), to: e, insert: '' }]) }
  }
  return out
}
export { unitOf }
