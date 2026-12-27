// SPDX-License-Identifier: AGPL-3.0-or-later
// The tab "Disassembly": the instructions of the subprogram at the cursor, from the last build of each target. src/platform/disassembly.js has the data.
import { h, plural } from './dom.js'
import { target } from '../platform/targets.js'
import { path } from '../platform/costs.js'
import { around, declaration, hex, short } from '../platform/disassembly.js'
import { inline } from './code.js'
import { toast, closeAll } from './overlays.js'
import { old, pending } from './costs.js'

const num = n => n.toLocaleString('en'), SLICE = 250                     // lines put on the page at once
const EMPTY = 'Press Check. The instructions are taken from the compiled program, so there are none for simulated builds.'

/** A subprogram remembered as { name, address }: the next build may put it elsewhere, and names of the compiler's own may occur twice. */
const same = (c, { name, address }) => c.all.find(s => s.name === name && s.address === address) || c.all.find(s => s.name === name)

export class Disassembly {
  constructor(app, panel) { this.app = app; this.panel = panel; this.tid = null; this.pin = null; this.back = []; this.on = new Set(); this.places = []; this.shown = this.drawn = this.waits = this.failed = null }
  reset() { this.pin = null; this.back = []; this.shown = this.drawn = this.waits = this.failed = null }

  // ---- what is shown ----------------------------------------------------
  ids() { return this.app.project.targets.filter(t => this.app.costs.get(t)?.image) }
  get target() { const l = this.ids(); return l.includes(this.tid) ? this.tid : l[0] }
  at(tid = this.target) { const { app } = this; return app.doc && !app.readOnly(app.doc) ? around(app.analysis().worlds.get(tid), app.doc, app.editor.pos) : null }
  /** What the cursor stands for on a target, and which subprogram is shown. A choice holds until the cursor gets into another subprogram. */
  state() {
    const tid = this.target, c = this.app.costs.get(tid), here = this.at(tid), d = here && c.of.get(here.key), of = d ? (d.own.length ? d.own : d.into) : []
    if (this.pin && (this.pin.tid !== tid || this.pin.key !== here?.key)) this.pin = null
    return { tid, c, here, d, of, s: this.pin && same(c, this.pin) || of[0] || null }
  }
  hold({ name, address }, tid = this.target) { this.tid = tid; this.pin = { tid, name, address, key: this.at(tid)?.key } }
  /** Opens the tab. key: for this declaration instead of the one at the cursor. */
  show(key) {
    const ids = this.ids(); if (key && ids.length) {
      const has = t => { const d = this.app.costs.get(t).of.get(key); return d && (d.own[0] || d.into[0]) }, tid = has(this.target) ? this.target : ids.find(has); if (tid) this.hold(has(tid), tid)
    }
    closeAll(); this.panel.show('disassembly'); this.follow(); if (!this.after(() => { this.follow(); this.focus(this.places[0] ?? this.shown.now) })) document.getElementById('tab-disassembly')?.focus()
  }
  /** f() once the listing is there: now, or when the worker has answered. The person may have gone elsewhere by then, so f must be about the focus only. false: there will be none. */
  after(f) { if (this.shown) { f(); return true } if (!this.waits) return false; this.waits.f = f; document.getElementById('asm-wait').focus({ preventScroll: true }); return true }
  /** Has the listing of a subprogram read, and shows it if it is still the one wanted. */
  async read(c, s) {
    const w = this.waits = { s }
    try { await c.image.listing(s) } catch (e) { console.warn('disassembly', e); if (this.waits === w) this.failed = { s, why: e.message } }
    if (this.waits !== w) return
    this.waits = null; if (this.panel.tab !== 'disassembly') return
    const a = document.activeElement, here = !a || a === document.body || a.id === 'asm-wait'
    this.panel.render(); if (here && w.f && this.shown) w.f()
  }
  draw() {
    const ids = this.ids(), late = pending(this.app); if (!ids.length) { this.shown = this.waits = null; return late.length ? late : h('p.empty', EMPTY) }
    const { app } = this, { tid, c, here, d, of, s } = this.state(), others = d?.own.length ? [] : of, was = this.shown
    this.drawn = { s, key: here?.key }; if (this.waits?.s !== s) this.waits = null
    if (this.failed?.s !== s) this.failed = null
    const pick = h('select', { id: 'asm-pick', 'aria-label': 'Subprogram', onchange: e => { this.leave(); if (e.target.value) this.hold(c.all.find(x => x.address === +e.target.value)); else this.pin = null; this.panel.render(); document.getElementById('asm-pick')?.focus() } }, this.options(c, of, s))
    const bar = h('div.monbar.asmbar', ids.length > 1 && h('div.seg', { role: 'group', 'aria-label': 'Board' }, ids.map(id => h('button', { 'aria-pressed': String(id === tid), onclick: () => this.board(id) }, target(id).short))), pick,
      h('button', { disabled: !this.back.length, onclick: () => this.goBack() }, 'Back'), s && h('button', { onclick: () => this.copy(c, s, tid) }, 'Copy'), h('button.link.dim.fine', { id: 'asm-marked', title: 'Go to the next of them', onclick: () => this.next() }))
    const notes = [late, old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new instructions.'),
      others.length > 0 && s && others.includes(s) && h('p.dim.fine', `${path(here.sym)} has no code of its own here. It is inlined into ${others.length > 1 ? `${others.length} subprograms; this is ${s.title}` : s.title}.`)]
    if (!s) { this.shown = null; return [bar, notes, h('p.empty', here ? `${path(here.sym)} is not in the program: ${here.sym.generic ? 'there is no instance of it' : 'it is not used, or it was optimised away'}.` : 'Put the cursor into a subprogram, or choose one above.')] }
    const list = c.image.have(s)
    if (!list) {
      this.shown = null; if (this.failed) return [bar, notes, h('p.empty', { role: 'status' }, `The instructions of this subprogram could not be read. (${this.failed.why}) `, h('button.link.under', { id: 'asm-again', onclick: () => { this.failed = null; this.panel.render() } }, 'Try again'))]
      if (!this.waits) this.read(c, s); return [bar, notes, h('p.empty', { id: 'asm-wait', tabindex: '-1', role: 'status' }, 'The instructions are being read.')]
    }
    if (this.shown?.list !== list) this.build(list, c, s, tid)
    // A new listing starts at its top or at what belongs to the cursor's line, the present one stays where it is.
    queueMicrotask(() => { const v = this.shown, fresh = v && v !== was; if (fresh && !v.el.contains(document.activeElement)) document.getElementById('panel-body').scrollTop = 0; this.follow(fresh) })
    return [bar, notes, h('p.dim.fine', `${plural(s.instructions, 'instruction')}, ${num(s.size)} ${s.size === 1 ? 'byte' : 'bytes'}${list.groups.some(g => g.chain.length) ? '' : '. The build has no source lines for it: only your own packages have them.'}${list.rows.some(r => r.cycles) ? '. Cycles: where the AVR manual gives one number.' : ''}`), this.shown.el]
  }
  /** Subprograms to choose from: those of the cursor, of the project, and all else in the program. */
  options(c, of, s) {
    const own = new Set([...c.of.values()].flatMap(d => d.own)), all = c.all.filter(x => x.size && !/\+\d+$/.test(x.name)).sort((a, b) => a.title.localeCompare(b.title)), n = new Map(); for (const x of all) n.set(x.title, (n.get(x.title) || 0) + 1)
    const option = x => h('option', { value: String(x.address), selected: x === s }, n.get(x.title) > 1 ? `${x.title} (${x.name})` : x.title), group = (label, l) => l.length > 0 && h('optgroup', { label }, l.map(option))
    return [!s && h('option', { value: '', selected: true }, 'Choose a subprogram'), group('At the cursor', of), group('Your program', all.filter(x => own.has(x) && !of.includes(x))), group('Start code, runtime and crates', all.filter(x => !own.has(x) && !of.includes(x)))]
  }
  board(id) {
    const here = this.at()?.key; this.tid = id; this.pin = null; this.back = []; this.panel.render(); if (here && !this.shown && !this.waits) toast(`Not in the program for the ${target(id).short}.`)
  }

  // ---- the listing ------------------------------------------------------
  build(list, c, s, tid) {
    const items = []; for (const g of list.groups) { items.push({ g }); for (let i = g.first; i <= g.last; i++) items.push({ g, r: list.rows[i] }) }
    const cycles = list.rows.some(r => r.cycles), el = h('div.asm' + (cycles ? '.cyc' : ''), { role: 'grid', 'aria-label': `Instructions of ${s.title} on the ${target(tid).short}`, 'aria-multiselectable': 'true', 'aria-rowcount': items.length + 1 },
      h('div.head', { role: 'row', 'aria-rowindex': 1 }, ['Address', 'Bytes', 'Instruction', cycles && 'Cycles', 'Refers to'].filter(Boolean).map(x => h('span', { role: 'columnheader' }, x))))
    el.onclick = e => { const x = e.target.closest('[data-i]'); if (!x || e.target.closest('button') || getSelection().toString()) return; this.focus(+x.dataset.i); this.source(+x.dataset.i) }
    el.onkeydown = e => this.key(e)
    el.addEventListener('focusin', e => { const x = e.target.closest('[data-i]'); if (x) this.current(+x.dataset.i) })
    this.on = new Set(); this.places = []; this.shown = { list, items, el, c, s, tid, row: new Map(items.flatMap((x, i) => x.r ? [[x.r.at, i]] : [])), jumps: new Set(list.rows.filter(r => r.to !== undefined && !r.sub).map(r => r.to)), rows: [], done: 0, now: 0, wanted: null, cycles }
    this.more(this.shown)
  }
  /** Puts more lines on the page; the rest follows bit by bit, so that a large subprogram does not block it. */
  more(v) {
    const part = document.createDocumentFragment()
    for (const end = Math.min(v.items.length, v.done + SLICE); v.done < end; v.done++) {
      const x = v.items[v.done]; if (!x.r) part.append(v.group = h('div', { role: 'rowgroup' })); v.group.append(v.rows[v.done] = this.item(v, x, v.done)); if (this.on.has(v.done)) this.paint(v.done, true)
    }
    v.el.append(part); if (v.done < v.items.length) v.timer = setTimeout(() => { if (this.shown === v) this.more(v) }, 0)
    // A line that was asked for before it was there; not if the person has gone elsewhere in the meantime
    const w = v.wanted, inside = v.el.contains(document.activeElement); if (w && w.i < v.done) { v.wanted = null; if (w.focus ? inside : !inside) this[w.focus ? 'focus' : 'reveal'](w.i) }
  }
  item(v, { g, r }, i) {
    const attrs = { role: 'row', 'data-i': i, tabindex: i === v.now ? '0' : '-1', 'aria-rowindex': i + 2, 'aria-selected': 'false' }
    if (!r) {
      const p = g.chain[0], text = p?.line && v.c.image.line(p), by = g.through, doc = p && v.c.image.doc(p.file)
      return h('div.src', { ...attrs, id: 'g-' + i }, h('span', { role: 'gridcell', 'aria-colspan': v.cycles ? 5 : 4 }, text ? inline(text) : h('span.dim', g.data ? 'Data' : p?.line ? `${short(p.file)}, line ${p.line}` : g.chain.length ? 'From no single line' : 'No source line'), by && h('span.dim.fine', `inlined: ${by}`), text && !doc && h('span.dim.fine', `${short(p.file)}, line ${p.line}`)))
    }
    const inside = v.row.has(r.to), link = (text, run) => h('button.link', { tabindex: '-1', onclick: run }, text), m = /^(.*?)(\[pc, [^\]]*\]|[^,\s]+)$/.exec(r.operands)
    const goes = r.to !== undefined && m && (inside ? () => this.jump(r.to) : r.sub !== undefined ? () => this.open(r.sub) : null), decl = v.c.image.doc(r.file) ? v.c.image.token(r.file, r.line) : -1
    return h('div.ins', { ...attrs, id: 'i-' + hex(r.at), class: r.data ? 'data' : '' }, h('span.a', { role: 'gridcell', title: v.jumps.has(r.at) ? 'Something in this subprogram refers to it' : null }, v.jumps.has(r.at) && h('i', { 'aria-hidden': 'true' }, '›'), hex(r.at)), h('span.b', { role: 'gridcell' }, r.bytes),
      h('span.c', { role: 'gridcell' }, h('b', r.name), ' ', goes ? [m[1], link(m[2], goes)] : r.operands), v.cycles && h('span.n', { role: 'gridcell' }, r.cycles || ''),
      h('span.r', { role: 'gridcell' }, !r.note ? null : r.sub !== undefined ? link(r.note, () => this.open(r.sub)) : decl >= 0 ? link(r.note, () => this.place(r)) : r.note))
  }
  /** The one line that is reached with Tab, and its links */
  current(i) {
    const v = this.shown, set = (n, t) => { const x = v.rows[n]; x.tabIndex = t; for (const b of x.querySelectorAll('button')) b.tabIndex = t }
    if (i !== v.now) set(v.now, -1); set(i, 0); v.now = i
  }
  /** A line that is not on the page yet gets the focus when it is; until then the last one there has it. */
  focus(i) { const v = this.shown; v.wanted = i < v.done ? null : { i, focus: true }; this.current(i = Math.min(i, v.done - 1)); const x = v.rows[i]; x.focus({ preventScroll: true }); x.scrollIntoView({ block: 'nearest' }) }
  key(e) {
    const v = this.shown, last = v.items.length - 1, to = { ArrowDown: v.now + 1, ArrowUp: v.now - 1, PageDown: v.now + 15, PageUp: v.now - 15, Home: 0, End: last }[e.key]
    if (e.ctrlKey || e.metaKey || e.altKey || e.shiftKey) return
    if (to !== undefined) { e.preventDefault(); this.focus(Math.max(0, Math.min(last, to))) } else if (e.key === 'Enter' && !e.target.closest('button')) { e.preventDefault(); this.source(v.now) }
  }

  // ---- ways through the program -----------------------------------------
  /** Remembers the place in the listing and in the source. */
  leave() { const v = this.shown, { app } = this; if (v) { this.back.push({ tid: v.tid, name: v.s.name, address: v.s.address, now: v.now, doc: app.doc, tok: app.place().tok, key: this.at(v.tid)?.key }); this.back = this.back.slice(-50) } }
  goBack() {
    const b = this.back.pop(), { app } = this; if (!b) return
    const c = app.costs.get(b.tid), s = c?.image && same(c, b); if (!s) return this.panel.render()
    if (app.readOnly(b.doc) || app.project.docs[b.doc] !== undefined) {
      // An edit may have moved the text: then to the subprogram the cursor was in.
      app.open(b.doc, b.tok, { focus: false, length: false }); if (b.key && this.at(b.tid)?.key !== b.key) this.declared(b.tid, b.key)
    }
    this.hold(s, b.tid); this.panel.render(); this.after(() => this.focus(Math.min(b.now, this.shown.items.length - 1)))
  }
  /** Puts the cursor to a subprogram of the project, if it is still there. */
  declared(tid, key) { const w = this.app.analysis().worlds.get(tid), sym = declaration(w, key); if (sym) this.app.goto(w.completion.get(sym) || sym, { focus: false }) }
  jump(address) { this.leave(); this.focus(this.shown.row.get(address)); this.panel.render() }
  /** Follows a call. The source goes along if the subprogram is in the project. */
  open(sub) {
    const v = this.shown, s = v.c.all[sub]; this.leave()
    const key = [...v.c.of].find(([, d]) => d.own.includes(s))?.[0]; if (key) this.declared(v.tid, key)
    this.hold(s, v.tid); this.panel.render(); this.after(() => this.focus(0))
  }
  /** Shows a place of the program in the source; the listing stays. */
  place(p) {
    const { app } = this, v = this.shown, doc = v.c.image.doc(p.file), tok = v.c.image.token(p.file, p.line)
    if (app.project.docs[doc] === undefined) return false
    if (!v.c.image.same(doc, app.project.docs[doc])) { toast('This package has changed since the build, so the line is not known any more.'); return true }
    app.open(doc, tok < 0 ? null : tok, { focus: false, length: false }); this.hold(v.s, v.tid); this.follow(false); return true
  }
  source(i) { const p = this.shown.items[i].g.chain.find(p => p.line && this.shown.c.image.doc(p.file)); if (p) this.place(p) }

  // ---- in step with the source ------------------------------------------
  /** The cursor has moved: marks what comes from its line. scroll: bring it into view */
  follow(scroll = true) {
    const { app } = this, v = this.shown; if (this.panel.tab !== 'disassembly' || !app.doc) return
    if (this.ids().length) { const { s, here } = this.state(); if (s !== this.drawn?.s || here?.key !== this.drawn.key) return this.panel.render() }
    if (!v) return
    const doc = app.editor.view.state.doc, line = doc.lineAt(app.editor.pos), im = v.c.image, was = this.on, on = new Set()
    if (!app.readOnly(app.doc) && im.same(app.doc, app.project.docs[app.doc])) {
      const T = im.toks?.text === app.editor.text ? im.toks.list : (im.toks = { text: app.editor.text, list: app.unitFor(app.doc)?.tree.toks || [] }).list, k = []; T.forEach((t, i) => { if (t.from >= line.from && t.from < line.to) k.push(i) })
      const lines = im.lines(app.doc, k); let g, hit; if (lines.size) v.items.forEach((x, i) => { if (x.g !== g) { g = x.g; hit = g.chain.some(p => lines.has(`${p.file}:${p.line}`)) } if (hit) on.add(i) })
    }
    for (const i of was) if (!on.has(i)) this.paint(i, false)
    for (const i of on) if (!was.has(i)) this.paint(i, true)
    this.on = on
    const rows = [...on].filter(i => v.items[i].r).length, places = [...on].filter(i => !on.has(i - 1)), b = document.getElementById('asm-marked'); this.places = places
    if (b) { b.hidden = !rows; b.textContent = `This line: ${plural(rows, 'instruction')}${places.length > 1 ? ` in ${places.length} places` : ''}` }
    if (scroll && places.length && !v.el.contains(document.activeElement)) { const box = v.el.parentElement?.getBoundingClientRect(), seen = i => { if (i >= v.done) return false; const r = v.rows[i].getBoundingClientRect(); return r.bottom > box.top + 50 && r.top < box.bottom - 10 }; if (box && !places.some(seen)) this.reveal(places[0]) }
  }
  paint(i, on) { const x = this.shown.rows[i]; if (!x) return; x.classList.toggle('on', on); x.setAttribute('aria-selected', String(on)) }
  reveal(i) { const v = this.shown, x = v.rows[i]; if (!x) { v.wanted = { i, focus: false }; return } const b = x.closest('#panel-body'); if (b) b.scrollTop += x.getBoundingClientRect().top - b.getBoundingClientRect().top - 52 }
  next() { const l = this.places, v = this.shown; if (l.length) { this.focus(l.find(i => i > v.now) ?? l[0]); this.reveal(v.now) } }
  async copy(c, s, tid) { try { const text = await c.image.text(s, target(tid).name).catch(e => { console.warn('disassembly', e); return null }); if (text === null) return toast('The listing could not be written.', 'error'); await navigator.clipboard.writeText(text); toast('The listing is copied.') } catch { toast('The browser did not allow copying. Select the text and press Ctrl+C.', 'error') } }
}
