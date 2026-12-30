// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// Application state and everything a command can do. Views only read from here.
import { planned, samePlan } from '../platform/alire.js'
import { lex } from '../ada/syntax.js'
import { format } from '../ada/format.js'
import { Breakdown } from '../core/ada.js'
import { SPACE } from '../core/edition.js'
import { signature, whereIs, declare } from '../ada/model.js'
import * as R from '../ada/refactor.js'
import { analyse, docId, docInfo, importProject } from '../platform/project.js'
import { renewed } from '../platform/renewal.js'
import { doubtful } from '../platform/program.js'
import { target, clampProfile, profileLimit, rank, TARGETS } from '../platform/targets.js'
import { Editor, undoDepth } from './editor.js'
import { h, plural, fitted } from './dom.js'
import { lines as costLines } from './costs.js'
import { declared, comment } from './code.js'

export const STORE = `${SPACE}/1`
/** All of a draft that another tab must not lose: everything but its mark and the shown document */
const content = ({ project, wanted, storage, base, settings }) => JSON.stringify({ project, wanted, storage, base, settings })
/** format(), but if the part of the IDE for that has broken down, the text as it is: a draft is saved in any case. */
const laidOut = text => { try { return format(text) } catch (e) { if (e instanceof Breakdown) return text; throw e } }
export const unitCase = n => n.replace(/(^|[._])([a-z])/g, (m, a, b) => a + b.toUpperCase())
export const NAMES = { climate_station: 'Climate_Station', blink: 'Blink', two_tasks: 'Two_Tasks', spike1_pico: 'Spike1_Pico' }
export const DEFAULTS = {
  climate_station: { targets: ['pico', 'uno'], profile: 'light', crates: ['bme280'] },
  blink: { targets: ['pico', 'uno', 'esp32c3'], profile: 'light', crates: [] },
  two_tasks: { targets: ['pico', 'esp32c3'], profile: 'light-tasking', crates: [] },
  spike1_pico: { targets: ['pico'], profile: 'light', crates: ['bme280'] },
}

/** Settings that differ, for people. The versions of crates are only worth a word if the crates are the same. */
export const settingNames = keys => keys.filter(k => k !== 'lock' || !keys.includes('crates')).map(k => ({ ci: 'CI', lock: 'crate versions' })[k] || k)

export class App {
  constructor(library) {
    this.library = library; this.listeners = new Set()
    this.states = new Map(); this.nav = []; this.navAt = -1; this.undoStack = []; this.redoStack = []
    this.session = null                          // while the project is shared: Shared in share.js
    this.stale = false; this.builds = new Map(); this.costs = new Map(); this.reading = new Map(); this.paused = false
  }
  on(f) { this.listeners.add(f) }
  emit(what) { for (const f of this.listeners) f(what) }

  // ---- project ----------------------------------------------------------
  sample(name, title = NAMES[name]) {
    const d = DEFAULTS[name], docs = importProject(this.library.projects.find(p => p.name === name))
    if (title !== NAMES[name]) for (const id of Object.keys(docs)) if (docInfo(id).name === NAMES[name].toLowerCase()) { const text = docs[id]; delete docs[id]; docs[docId('main', 'body')] = text.replace(new RegExp(`\\b${NAMES[name]}\\b`, 'g'), 'Main') }
    return { name: title, docs, targets: [...d.targets], profile: d.profile, crates: [...d.crates] }
  }
  /** True once something changed after the last build. The compiler's findings belong to the text it saw. */
  get stale() { return this.isStale }
  set stale(v) { this.isStale = v; this.compiled = []; this.compiledFor = new Set(); this.checked = new Set() }
  mount(parent) {
    this.editor = new Editor(parent, {
      analysis: () => this.analysis(), onEdit: (id, text, own, undone) => this.edited(id, text, own, undone), onCursor: p => this.cursor(p),
      definition: p => { this.editor.select(p); this.definition() }, describe: p => this.describe(p), kinds: (s, w) => this.kinds(s, w),
      onWidth: () => this.emit('width'), onLayout: ok => { if (this.paused === ok) { this.paused = !ok; this.emit('width') } },
    })
  }
  /** base: what the repository or folder holds; settings likewise, null for a project stored nowhere yet. */
  load(project, storage, base = project.docs, settings = this.settingsOf(project)) {
    if (settings && !settings.lock) settings = { ...settings, lock: planned(project) }        // a draft from before crates had sources
    this.emit('load'); this.stale = false; this.builds.clear(); this.costs.clear(); this.reading.clear(); this.hold = false
    this.project = { ...project, docs: { ...project.docs } }; this.wanted = project.profile
    this.storage = storage; this.base = { ...base }; this.baseSettings = settings
    this.states.clear(); this.nav = []; this.navAt = -1; this.undoStack = []; this.redoStack = []; this.builds.clear(); this.refs = null
    this.board = project.targets[0]; this.doc = null; this.dirty = true
    this.emit('project')
    this.open(this.mainDoc() || Object.keys(project.docs)[0], null, { focus: false }); this.save()
  }
  settingsOf(p = this.project) { return { targets: [...p.targets], runtime: p.profile, crates: [...p.crates], ci: { ...p.ci }, lock: planned(p) } }
  /** The repository or folder now holds what is on screen. */
  stored(docs = this.canonicalProject().docs, settings = this.settingsOf()) { this.base = docs; this.baseSettings = settings; this.save(); this.emit('project') }
  /** Boards this version no longer knows leave a stored draft without taking it along. */
  dropUnknown(s) {
    const known = d => { const b = docInfo(d).board; return !b || target(b) }, only = o => Object.fromEntries(Object.entries(o || {}).filter(([d]) => known(d)))
    if (!s?.project) return
    if (s.storage?.kind !== 'browser' && !s.storage?.v) s.storage = { kind: 'browser' }      // from the time when Git and folders were simulated
    s.project.targets = s.project.targets.filter(target); s.project.docs = only(s.project.docs); s.base = only(s.base)
    if (s.settings) s.settings.targets = s.settings.targets.filter(target)
    if (!s.project.targets.length) s.project.targets = [TARGETS[0].id]
  }
  /** Puts present texts for outdated ones of the sample into a project that was kept. -> what to tell the person, or '' */
  renew(p) {
    const { docs, boards } = renewed(p.docs, this.sample('climate_station').docs); p.docs = docs
    return boards.length ? `The Board for the ${boards.map(b => target(b).short).join(' and the ')} is now the one of today's sample: the runtime has changed, and the old one would not compile.` : ''
  }
  restore() {
    let raw = null, s = null
    try { raw = localStorage.getItem(STORE); s = JSON.parse(raw) } catch { /* blocked or damaged */ }
    if (!raw) return false
    this.mark = s?.mark
    try {
      this.dropUnknown(s); if (!s?.project?.docs || !s.project.targets.length) throw new Error('not a project')
      const boards = this.renew(s.project)
      this.load(s.project, s.storage, s.base, s.settings); this.wanted = s.wanted || s.project.profile
      if (s.doc && s.project.docs[s.doc] !== undefined) this.open(s.doc, null, { focus: false })
      if (boards) this.onToast?.(boards)
      return true
    } catch (e) {                                // never overwrite work because this version cannot show it
      clearTimeout(this.saving); this.saving = null; console.error(e)
      // If this draft is what a part of the IDE broke down at, the next start must not meet it again.
      try { if (e instanceof Breakdown) localStorage.removeItem(STORE); localStorage.setItem(`${STORE}/rescued`, raw) } catch { try { if (e instanceof Breakdown) localStorage.setItem(STORE, raw) } catch { /* storage full */ } }
      this.onToast?.('The draft in this browser could not be opened. A copy of it is kept.', 'error'); return false
    }
  }
  save() {
    if (this.session?.guest) return               // the draft here is the guest's own project
    clearTimeout(this.saving)
    this.saving = setTimeout(() => this.flush(), 400)
  }
  /**
   * Write now; also called when the page is left. All tabs share one draft, and its mark changes with its content.
   * If another tab has written since, nothing is overwritten: 'apart' asks for a decision, takeOther() or keepMine().
   */
  flush() {
    if (!this.saving) return
    clearTimeout(this.saving); this.saving = null
    const now = { project: this.canonicalProject(), wanted: this.wanted, storage: this.storage, base: this.base, settings: this.baseSettings }
    try {
      const other = this.draft(), same = other && content(other) === content(now)
      this.apart = !!other && !same && other.mark !== this.mark
      if (!this.apart) { this.mark = same ? other.mark : `${Date.now()}-${Math.random()}`; localStorage.setItem(STORE, JSON.stringify({ mark: this.mark, ...now, doc: this.doc })) }
      this.saved = !this.apart
    } catch { this.saved = false }
    this.emit('saved'); if (this.apart) this.emit('apart')
  }
  /** The draft as this or another tab wrote it last, or null */
  draft() { const raw = localStorage.getItem(STORE); try { return JSON.parse(raw) } catch { return null } }
  takeOther() { this.apart = false; return this.restore() }
  keepMine() { this.mark = this.draft()?.mark; this.save(); this.flush() }
  /** Width never reaches storage: what is kept is always laid out at 79 columns. */
  canonicalProject() { return { ...this.project, docs: Object.fromEntries(Object.entries(this.project.docs).map(([id, t]) => [id, laidOut(t)])) } }
  mainDoc() { return ['main', this.project.name.toLowerCase()].map(n => docId(n, 'body')).find(d => this.project.docs[d]) || null }
  isMain(id) { return id === this.mainDoc() }
  readOnly(id) { return !!id?.startsWith('crate:') }

  changes() {                                    // against the last commit or save, per package
    const out = [], ids = new Set([...Object.keys(this.base), ...Object.keys(this.project.docs)])
    for (const id of ids) {
      const a = this.base[id], b = this.project.docs[id]
      if (a !== undefined && b !== undefined && (a === b || format(a) === format(b))) continue
      out.push({ id, state: a === undefined ? 'new' : b === undefined ? 'removed' : 'changed', symbols: a && b ? changedSymbols(id, a, b) : [] })
    }
    return out
  }

  /** Which of targets, runtime, crates and CI files differ from what is stored. */
  settingsChanged() { const a = this.baseSettings, b = this.settingsOf(); const same = v => JSON.stringify(Array.isArray(v) ? [...v].sort() : v && typeof v === 'object' ? Object.entries(v).sort() : v ?? {}); return a ? Object.keys(b).filter(k => same(a[k]) !== same(b[k])) : [] }
  /** For people: "2 packages and the targets". */
  changeText() { const n = new Set(this.changes().map(c => docInfo(c.id).name)).size, s = this.settingsChanged(); return [n && plural(n, 'package'), s.length && settingNames(s).join(', ')].filter(Boolean).join(' and ') }

  // ---- analysis ---------------------------------------------------------
  analysis() {
    if (this.dirty || !this.an) { this.an = analyse(this.project, this.library); this.dirty = false }
    return this.an
  }
  edited(id, text, own, undone) {
    if (this.readOnly(id)) return
    this.project.docs[id] = text; this.dirty = true
    if (!own) { if (!undone) this.redoStack = []; this.stale = true; this.save() }
    clearTimeout(this.pending); this.pending = setTimeout(() => this.refresh(), own ? 30 : 160); this.session?.edited(id)
  }
  refresh() {
    clearTimeout(this.pending); const an = this.analysis()
    this.annotate(); this.emit('analysis'); return an
  }
  annotate() {
    const id = this.doc; if (!id) return
    const names = new Map(), text = this.editor.text
    const unit = this.unitFor(id), toks = this.readOnly(id) ? lex(text).toks : unit?.tree.toks
    if (unit) for (const w of this.an.worlds.values()) for (const [k, s] of this.refsIn(w, id, unit) || []) if (toks[k] && !names.has(toks[k].from)) names.set(toks[k].from, s.kind)
    this.editor.annotate(this.problemsOf(id).map(p => ({ ...p, text: this.problemText(p) })), names, [])
    this.markSame()
  }
  /** What the analysis and the compiler found in a document. */
  problemsOf(id, tid) {
    // The compiler has the last word on what it has checked: doubts of the analysis stay only where it sees an error too.
    const an = this.analysis(), toks = an.units.get(id)?.tree.toks || [], l = this.compiled.filter(p => p.doc === id)
    const fine = p => p.severity === 'error' && doubtful(p) && (tid ? [tid] : p.targets.length ? p.targets : this.project.targets).every(t => this.checked.has(t)) && !l.some(q => q.severity === 'error' && toks[q.tok]?.from >= p.from && toks[q.tok].from < Math.max(p.to, p.from + 1))
    const own = (an.problems.get(id) || []).filter(p => !fine(p)); if (!l.length) return own
    const all = [...own]
    for (const p of l) {
      const t = toks[p.tok]; if (!t || own.some(q => q.severity === p.severity && q.from <= t.from && t.from < Math.max(q.to, q.from + 1))) continue
      all.push({ ...p, from: t.from, to: t.to, everywhere: [...this.compiledFor].every(x => p.targets.includes(x)) })
    }
    return all.sort((a, b) => a.from - b.from)
  }
  problemText(p) { return cap(p.msg) + (p.targets.length && !p.everywhere ? ` (${p.targets.map(t => target(t).short).join(', ')} only)` : '') }
  allProblems(tid) {
    const an = this.analysis(), order = [...new Set([...an.problems.keys(), ...this.compiled.map(p => p.doc)])].flatMap(id => this.problemsOf(id, tid))
    return order.sort((a, b) => (a.severity === 'error' ? 0 : 1) - (b.severity === 'error' ? 0 : 1) || a.doc.localeCompare(b.doc) || a.from - b.from)
  }
  errors() { return this.allProblems().filter(p => p.severity === 'error') }

  unitFor(id) {
    const an = this.analysis(); if (!this.readOnly(id)) return an.units.get(id)
    for (const w of an.worlds.values()) { const u = w.units.find(x => crateDoc(x) === id); if (u) return u }
    return null
  }
  refsIn(w, id, unit = this.unitFor(id)) {
    if (!this.readOnly(id)) return w.refs.get(id)?.refs
    if (!w.units.includes(unit)) return null
    if (!w.refs2) w.refs2 = new Map()
    if (!w.refs2.has(id)) w.refs2.set(id, w.resolve(unit).refs)
    return w.refs2.get(id)
  }
  /** What the names in the unit of a symbol stand for: Map of token -> kind of symbol. The unit may be one that is only in the world w. */
  kinds(s, w) {
    const u = s.unit, refs = !w.units.includes(u) ? null : u.doc && w.refs?.get(u.doc) && this.unitFor(u.doc) === u ? w.refs.get(u.doc).refs : u.doc ? w.resolve(u).refs : this.refsIn(w, crateDoc(u), u)
    return new Map([...refs || []].map(([k, x]) => [k, x?.kind]))
  }
  worlds() {                                     // the shown Board variant first
    const l = [...this.analysis().worlds.entries()]; return l.sort(([a], [b]) => (b === this.board) - (a === this.board)).map(x => x[1])
  }
  /** Token index at a position of the shown text. */
  tokAt(pos) { return R.tokenAt(this.editor.text, pos) }
  /** { sym, w } meant at the position. */
  symAt(pos = this.editor.pos) {
    const id = this.doc, k = this.tokAt(pos); if (k < 0 || !id) return null
    for (const w of this.worlds()) { const s = this.refsIn(w, id)?.get(k); if (s) return { sym: s, w, k } }
    return null
  }
  symsAt(pos = this.editor.pos) { return R.symbolsAt(this.analysis(), this.doc, pos) }

  // ---- navigation -------------------------------------------------------
  open(id, tok = null, { focus = true, history = true, pos = null, length = true } = {}) {
    if (!id) return
    if (focus && this.readOnly(id)) this.source?.()                                                                          // the sources of a crate have no instructions to show
    if (focus) this.arrive?.()
    if (history && this.doc) this.remember()
    if (id !== this.doc) {
      if (this.doc && (this.readOnly(this.doc) || this.project.docs[this.doc] !== undefined)) this.states.set(this.doc, this.editor.view.state)
      const board = docInfoSafe(id)?.board; if (board) this.board = board
      this.doc = id
      let st = this.states.get(id)
      if (!st) st = this.editor.make(this.textOf(id), { readOnly: this.readOnly(id) || this.session?.frozen })
      this.editor.show(id, st)
      // Layout may just have moved the text: names are looked up by position, so both have to agree.
      if (!this.readOnly(id) && this.project.docs[id] !== this.editor.text) { this.project.docs[id] = this.editor.text; this.dirty = true }
      this.refresh()
    }
    if (tok !== null) { const t = lex(this.editor.text).toks[tok]; if (t) this.editor.select(t.from, length ? t.to : t.from, focus) } else if (pos !== null) this.editor.select(pos, pos, focus)
    else if (focus) this.editor.view.focus()
    if (history) this.remember()
    this.emit('doc'); this.save(); if (focus) this.center?.()
  }
  textOf(id) { return this.readOnly(id) ? this.unitFor(id)?.src || '' : this.project.docs[id] }
  place() { return { doc: this.doc, tok: Math.max(0, this.tokAt(this.editor.pos)), where: this.where() } }
  remember() {
    const p = this.place(), c = this.nav[this.navAt]
    if (c && c.doc === p.doc && (c.where === p.where)) { this.nav[this.navAt] = p; return }
    this.nav.splice(this.navAt + 1, 1e9, p); this.nav = this.nav.slice(-60); this.navAt = this.nav.length - 1
  }
  go(step) {
    if (this.navAt === this.nav.length - 1 && step < 0) { const at = this.navAt; this.remember(); if (at !== this.navAt) this.navAt = this.nav.length - 1 }
    const gone = d => !this.readOnly(d) && (this.project.docs[d] === undefined || (docInfo(d).board && !this.project.targets.includes(docInfo(d).board)))
    let i = this.navAt + step; while (this.nav[i] && gone(this.nav[i].doc)) i += step
    if (!this.nav[i]) return false
    this.navAt = i; this.open(this.nav[i].doc, this.nav[i].tok, { history: false, length: false }); this.emit('doc'); return true
  }
  where(pos = this.editor.pos) { const u = this.unitFor(this.doc); return u && !this.readOnly(this.doc) ? whereIs(u, pos) : u?.name || '' }
  symDoc(s) { return s.unit.doc || crateDoc(s.unit) }
  goto(s, opt) { if (s) this.open(this.symDoc(s), s.tok, opt) }
  /** Declaration; from the declaration on to the body. */
  definition() {
    const at = this.symAt(); if (!at) return this.toast('No declaration known for this place.')
    const { sym, w, k } = at, spec = w.canonical(sym), here = this.symDoc(spec) === this.doc && spec.tok === k
    if (spec.opaque) return this.toast(`The source of ${spec.name} is not part of this dummy.`)
    if (here) { const b = w.completion.get(spec); if (b) return this.goto(b); if (spec.kind === 'package' && spec.target !== undefined) { const f = w.follow(spec); if (f && f !== spec && !f.opaque) return this.goto(f) } return this.references() }
    this.goto(spec)
  }
  bodyOf(s) { for (const w of this.worlds()) { const b = w.completion.get(w.canonical(s)); if (b) return b } return null }
  otherPart() {
    const i = docInfoSafe(this.doc); if (!i || this.isMain(this.doc)) return
    const id = docId(i.name, i.part === 'spec' ? 'body' : 'spec', i.board)
    if (this.project.docs[id] === undefined) { if (i.part === 'spec') this.apply(R.createBody(this.project, this.library, this.doc)); return }
    const u = this.unitFor(this.doc), pos = this.editor.pos, near = u.symbols.filter(s => s.kind === 'subprogram' && s !== u.main && s.item && u.tree.toks[s.item.a].from <= pos && pos <= u.tree.toks[s.item.b - 1].to).pop()
    if (near) for (const w of this.worlds()) { const o = i.part === 'spec' ? w.completion.get(near) : w.canonical(near); if (o && o !== near && this.symDoc(o) === id) return this.goto(o) }
    this.open(id)
  }
  step(dir) {
    const u = this.unitFor(this.doc); if (!u) return
    const T = lex(this.editor.text).toks, l = u.symbols.filter(s => s === u.main || (/subprogram|task|protected/.test(s.kind) && s.item)).map(s => s.tok).sort((a, b) => a - b), k = this.tokAt(this.editor.pos)
    const pos = this.editor.pos, n = dir > 0 ? l.find(x => T[x].from > pos) : l.filter(x => T[x].from < pos && x !== k).pop()
    if (n !== undefined) this.editor.select(T[n].from, T[n].to)
  }
  references() {
    const syms = this.symsAt(); if (!syms.length) return this.toast('Put the cursor on a name first.')
    const an = R.fullAnalysis(this.project, this.library), full = R.symbolsAt(an, this.doc, this.editor.pos), r = R.occurrences(an, full), kinds = new Map()
    const s = full[0], own = kindsIn(an, s.unit.doc), like = new Map(s.unit.tree.toks.slice(s.item?.a ?? s.tok, s.item?.b ?? s.tok + 1).map((t, i) => [t.v, own.get((s.item?.a ?? s.tok) + i)])), sig = signature(s)
    this.refs = { name: s.name, sig, sigNames: new Map(lex(sig).toks.map(t => [t.from, like.get(t.v)])), list: r.list.map(o => { if (!kinds.has(o.doc)) kinds.set(o.doc, kindsIn(an, o.doc)); const u = an.units.get(o.doc), T = u.tree.toks; return { ...o, tok: T.findIndex(t => t.from === o.from), where: whereIs(u, o.from), ...excerpt(T, o.from, kinds.get(o.doc)) } }) }
    this.emit('refs')
  }
  cursor() { this.session?.cursor(); clearTimeout(this.curT); this.curT = setTimeout(() => { if (!this.dirty) { this.markSame(); this.emit('cursor') } }, 60) }
  markSame() {
    const id = this.doc; if (!id || this.dirty || this.readOnly(id)) return
    const r = this.symsAt(); if (!r.length) return this.editor.marks([])
    this.editor.marks(R.occurrences(this.an, r).list.filter(o => o.doc === id))
  }
  describe(pos) {
    const at = this.symAt(pos); if (!at || at.sym.opaque) return null
    const { w, k } = at, s = w.canonical(at.sym), t = lex(this.editor.text).toks[k], from = s.scope?.owner || s.unit.main, kinds = this.kinds(s, w)
    const others = this.worlds().map(x => this.refsIn(x, this.doc)?.get(k)).filter(Boolean)
    return { from: t.from, to: t.to, dom: h('div.hover', fitted(() => declared(s, kinds, Math.min(innerWidth - 16, 620) - 36)), comment(s, 320), h('p.dim', `${from && from !== s ? `in ${s.unit.main === from ? s.unit.name : from.name}` : 'unit'}${s.unit.crate ? `, crate ${s.unit.crate}` : ''}${others.length < this.project.targets.length && !docInfoSafe(this.doc)?.board ? `, not on every target` : ''}`), costLines(this, k)) }
  }

  // ---- changing the project as a whole -----------------------------------
  snapshot() { this.states.set(this.doc, this.editor.view.state); return { docs: { ...this.project.docs }, states: new Map(this.states), doc: this.doc, tok: Math.max(0, this.tokAt(this.editor.pos)), crates: [...this.project.crates], lock: this.project.lock || null } }
  /**
   * Apply a refactoring plan as one step that Undo takes back everywhere. next: { docs, crates, lock }, the last two only if they change; said: what to tell instead of the number of places.
   * A step that leaves the text alone also leaves the editor alone: crates arrive while somebody types.
   */
  apply(plan) {
    if (!plan) return false
    if (plan.error) { this.toast(plan.error, 'error'); return false }
    if (this.session?.refuses('edit', plan)) return false
    const before = this.snapshot(), old = this.project.docs, pos = this.place(), still = !plan.focus?.doc && sameDocs(old, plan.next.docs)
    if (still) this.setCrates(plan.next.crates, plan.next.lock); else { this.source?.(); this.replaceDocs(plan.next.docs, plan.next.crates, plan.next.lock) }
    const id = plan.focus?.doc && this.project.docs[plan.focus.doc] !== undefined ? plan.focus.doc : this.project.docs[before.doc] !== undefined ? before.doc : this.mainDoc()
    if (still); else if (plan.focus?.find) {
      const T = lex(this.project.docs[id]).toks; let k = T.findIndex((t, i) => t.v === plan.focus.find.toLowerCase() && /^(procedure|function|package|type)$/.test(T[i - 1]?.v)); if (k < 0) k = T.findIndex(t => t.v === plan.focus.find.toLowerCase())
      this.open(id, k < 0 ? null : k, { history: false })
    } else this.open(id, id === (plan.rename?.get(before.doc) || before.doc) ? pos.tok : null, { history: false, length: false })
    const after = this.snapshot(), touched = Object.keys(this.project.docs).filter(d => old[d] !== this.project.docs[d]).length + Object.keys(old).filter(d => this.project.docs[d] === undefined).length
    this.undoStack.push({ title: plan.title, before, after, docs: this.canonicalProject().docs, still }); this.redoStack = []
    this.toast(plan.said || !touched ? plan.said || `${plan.title}.` : `${plan.title}. ${plan.count ? plural(plan.count, 'place') : 'Changes'} in ${plural(new Set([...Object.keys(this.project.docs), ...Object.keys(old)].filter(d => old[d] !== this.project.docs[d]).map(d => docInfo(d).name)).size || touched, 'package')}.`, 'ok', { label: 'Undo', run: () => this.undoProject() })
    this.stale = true; this.save(); this.session?.project(plan.rename); if (cratesOf(before) !== cratesOf(after)) this.emit('project'); return true
  }
  replaceDocs(docs, crates, lock) {
    this.project.docs = { ...docs }; if (crates) this.project.crates = [...crates]; if (lock !== undefined) this.project.lock = lock
    this.states.clear(); this.doc = null; this.editor.doc = null; this.dirty = true
  }
  setCrates(crates = this.project.crates, lock = this.project.lock) {
    const c = docCrate(this.doc), at = () => this.library.crates.some(x => x.name === c && !x.index) ? [] : planned(this.project).filter(r => r.name === c), was = c && at()
    this.project.crates = [...crates]; this.project.lock = lock; this.dirty = true
    for (const d of [...this.states.keys()]) if (docCrate(d)) this.states.delete(d)
    if (c && !samePlan(was, at())) { this.doc = null; this.open(this.mainDoc() || Object.keys(this.project.docs)[0], null, { history: false, focus: false }) } else this.refresh()
  }
  /** A step that left the text alone goes back before what was typed earlier, and after what was typed since. */
  typed(e) { const s = e.before.states.get(this.doc); return undoDepth(this.editor.view.state) - (s ? undoDepth(s) : 0) }
  undo() { if (this.session) return this.session.undo(false); const e = this.undoStack.at(-1); if ((e?.still && this.typed(e) <= 0) || !this.editor.undo()) this.undoProject() }
  redo() { if (this.session) return this.session.undo(true); const e = this.redoStack.at(-1); if ((e?.still && this.typed(e) >= 0) || !this.editor.redo()) this.redoProject() }
  undoProject() { if (this.session) return this.session.undo(false); this.stepProject(this.undoStack, this.redoStack, 'before') }
  redoProject() { if (this.session) return this.session.undo(true); this.stepProject(this.redoStack, this.undoStack, 'after') }
  stepProject(from, to, side) {
    const e = from.at(-1); if (!e) return this.toast(side === 'before' ? 'Nothing to undo.' : 'Nothing to redo.')
    const now = this.canonicalProject().docs, want = side === 'before' ? e.docs : Object.fromEntries(Object.entries(e.before.docs).map(([k, v]) => [k, format(v)]))
    const other = !e.still && [...new Set([...Object.keys(now), ...Object.keys(want)])].find(d => now[d] !== want[d])
    if (other) return this.toast(`${R.label(other)} was edited after "${e.title}". Undo that edit there first.`, 'error')
    from.pop(); to.push(e); const s = e[side], had = this.project.lock?.crates || [], moved = cratesOf(e.before) !== cratesOf(e.after)
    // Crates come back with the versions they were planned with. A checksum that was learned since then stays.
    const lock = moved ? s.lock && { crates: s.lock.crates.map(r => (!r.sum && had.find(x => samePlan([x], [r]))) || r) } : undefined
    if (e.still) this.setCrates(s.crates, lock)
    else {
      this.source?.(); this.replaceDocs(s.docs, moved ? s.crates : null, lock); this.states = new Map(s.states)
      const b = docInfoSafe(s.doc)?.board, doc = b && !this.project.targets.includes(b) ? this.mainDoc() : s.doc; this.open(doc, s.tok, { history: false, length: false })
    }
    this.toast(`${side === 'before' ? 'Undone' : 'Redone'}: ${e.title}.`); this.stale = true; this.save(); if (moved) this.emit('project')
  }

  /** A change that is not a refactoring but undoes like one. */
  change(title, docs, focus = null, crates) { return this.apply({ title, next: { docs, crates: crates || this.project.crates }, focus: focus || {} }) }
  newPackage(name, body = true) {
    const n = name.trim(); if (!n.split('.').every(x => /^[A-Za-z](_?[A-Za-z0-9])*$/.test(x))) return `"${n}" is not a package name.`
    if (lex(n).toks.some(t => t.k === 'kw')) return `"${n}" contains a reserved word.`
    const id = docId(n, 'spec'), low = n.toLowerCase()
    if (['main', this.project.name.toLowerCase()].includes(low)) return `${unitCase(low)} is reserved for the project's one procedure.`
    if (low === 'board') return 'Board already exists, once per target.'
    if (this.project.docs[id] !== undefined || this.library.crates.some(c => Object.keys(c.specs).some(f => f === low.replace(/\./g, '-') + '.ads'))) return `A package named ${n} already exists.`
    const parent = low.split('.').slice(0, -1).join('.'); if (parent && this.project.docs[docId(parent, 'spec')] === undefined) return `There is no package ${unitCase(parent)} to be the parent.`
    this.change(`New package ${n}`, { ...this.project.docs, [id]: format(`pragma Ada_2012;\n\npackage ${n} with SPARK_Mode is\n\nend ${n};\n`) }, { doc: id, find: n.split('.').pop() }); return null
  }
  deletePackage(name) {
    const low = name.toLowerCase(), ids = Object.keys(this.project.docs).filter(d => { const n = docInfo(d).name; return n === low || n.startsWith(low + '.') })
    const users = [...new Set([...this.analysis().units.values()].filter(u => !ids.includes(u.doc) && u.withs.some(w => { const n = w.name.toLowerCase(); return n === low || n.startsWith(low + '.') })).map(u => u.name))]
    if (users.length) return this.toast(`${unitCase(low)} is still used by ${users.join(', ')}.`, 'error')
    const docs = { ...this.project.docs }; ids.forEach(d => delete docs[d]); this.change(`Delete package ${unitCase(low)}`, docs)
  }

  /** A document that came with a target is part of every earlier step too, so it never blocks Undo. */
  adopt(id, text) {
    this.project.docs[id] = text
    for (const e of [...this.undoStack, ...this.redoStack]) { for (const s of [e.before, e.after]) s.docs[id] ??= text; e.docs[id] ??= format(text) }
  }

  // ---- targets, runtime, crates -------------------------------------------
  setTargets(ids) {
    if (this.session?.refuses('settings')) return
    if (!ids.length) return this.toast('At least one target stays selected.', 'error')
    const was = this.project.profile, order = TARGETS.map(t => t.id).filter(t => ids.includes(t)); let made = null
    if (Object.keys(this.project.docs).some(d => d.startsWith('board@'))) for (const t of order) if (this.project.docs[docId('board', 'spec', t)] === undefined) {
      const src = importProject(this.library.projects.find(p => p.name === 'blink')); for (const part of ['spec', 'body']) this.adopt(docId('board', part, t), src[docId('board', part, t)]); made = target(t).short
    }
    this.project.targets = order; this.project.profile = clampProfile(this.wanted, order); this.dirty = true
    if (!order.includes(this.board)) this.board = order[0]
    const i = docInfoSafe(this.doc); if (i?.board && !order.includes(i.board)) this.open(docId('board', i.part, this.board), null, { focus: false })
    const lim = profileLimit(order)
    if (rank(this.project.profile) < rank(was)) this.toast(`Runtime lowered to ${this.project.profile}: ${lim.by.short} supports nothing above it.`)
    else if (rank(this.project.profile) > rank(was)) this.toast(`Runtime back to ${this.project.profile}: every selected target supports it.`)
    else if (made) this.toast(`Package Board now has a starting variant for ${made}.`)
    this.stale = true; this.refresh(); this.emit('project'); this.save()
  }
  setProfile(p) { if (this.session?.refuses('settings')) return; this.wanted = p; this.project.profile = clampProfile(p, this.project.targets); this.dirty = true; this.stale = true; this.refresh(); this.emit('project'); this.save() }

  toast(...a) { this.onToast?.(...a) }
  get hasUndo() { return undoDepth(this.editor.view.state) > 0 || this.undoStack.length > 0 }
}

const sameDocs = (a, b) => Object.keys(a).length === Object.keys(b).length && Object.keys(a).every(d => a[d] === b[d])
const docCrate = id => /^crate:([^/]+)/.exec(id || '')?.[1]
const cratesOf = s => JSON.stringify([s.crates, s.lock])
export const crateDoc = u => `crate:${u.crate}/${u.file}`
export const docInfoSafe = id => !id || id.startsWith('crate:') ? null : docInfo(id)
export const cap = s => s[0].toUpperCase() + s.slice(1)
/** What the names of a document stand for, on the first target that knows: Map of token -> kind of symbol. */
export function kindsIn(an, doc) { const m = new Map(); for (const w of an.worlds.values()) for (const [k, s] of w.refs.get(doc)?.refs || []) if (!m.has(k)) m.set(k, s.kind); return m }
/** The code around the name at a position, for painted(). */
function excerpt(T, from, kinds) {
  const k = T.findIndex(t => t.from === from); let a = k, b = k, text = '', marked; const names = new Map()
  while (a > 0 && !/^(;|is|begin|then|else|loop|record|=>|private)$/.test(T[a - 1].v) && k - a < 12) a--
  while (b < T.length - 1 && !/^(;|then|loop|is)$/.test(T[b + 1].v) && b - k < 12) b++
  for (let i = a; i <= b; i++) {
    if (i > a && !/^([.'(]|\*\*)$/.test(T[i - 1].v) && !/^([.',;)]|\*\*)$/.test(T[i].v)) text += ' '
    names.set(text.length, kinds.get(i)); if (i === k) marked = { from: text.length, to: text.length + T[k].s.length }
    text += T[i].s
  }
  return { text, names, marked }
}
function changedSymbols(id, a, b) {
  const m = src => { const u = declare(format(src), { doc: id, ...docInfo(id) }), T = u.tree.toks, o = new Map(); for (const s of u.main?.members?.all || []) if (s.item) o.set(s.name, (o.get(s.name) || '') + u.src.slice(T[s.item.a].from, T[s.item.b - 1].to)); return o }
  const x = m(a), y = m(b); return [...new Set([...x.keys(), ...y.keys()])].filter(n => x.get(n) !== y.get(n)).map(n => ({ name: n, state: !x.has(n) ? 'new' : !y.has(n) ? 'removed' : 'changed' }))
}
