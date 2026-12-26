// SPDX-License-Identifier: AGPL-3.0-or-later
// The tab "Disassembly": the instructions of the subprogram at the cursor, from the last build of each target. src/platform/disassembly.js has the data.
import { h, plural } from './dom.js'
import { target } from '../platform/targets.js'
import { path } from '../platform/costs.js'
import { around, declaration, hex, short, through } from '../platform/disassembly.js'
import { inline } from './code.js'
import { toast, closeAll } from './overlays.js'
import { old } from './costs.js'

const num = n => n.toLocaleString('en'), SLICE = 250                     // lines put on the page at once
const EMPTY = 'Press Check. The instructions are taken from the compiled program, so there are none for simulated builds.'

export class Disassembly {
  constructor(app, panel) { this.app = app; this.panel = panel; this.tid = null; this.pin = null; this.back = []; this.on = this.places = [] }
  reset() { this.pin = null; this.back = []; this.shown = this.drawn = null }

  // ---- what is shown ----------------------------------------------------
  ids() { return this.app.project.targets.filter(t => this.app.costs.get(t)?.image) }
  get target() { const l = this.ids(); return l.includes(this.tid) ? this.tid : l[0] }
  at(tid = this.target) { const { app } = this; return app.doc && !app.readOnly(app.doc) ? around(app.analysis().worlds.get(tid), app.doc, app.editor.pos) : null }
  /** What the cursor stands for on a target, and which subprogram is shown. A choice holds until the cursor gets into another subprogram. */
  state() {
    const tid = this.target, c = this.app.costs.get(tid), here = this.at(tid), d = here && c.of.get(here.key), of = d ? (d.own.length ? d.own : d.into) : []
    if (this.pin && (this.pin.tid !== tid || this.pin.key !== here?.key)) this.pin = null
    return { tid, c, here, d, of, s: c.all.find(x => x.address === this.pin?.address) || of[0] || null }
  }
  hold(address, tid = this.target) { this.tid = tid; this.pin = { tid, address, key: this.at(tid)?.key } }
  /** Opens the tab. key: for this declaration instead of the one at the cursor. */
  show(key) {
    const ids = this.ids(); if (key && ids.length) {
      const has = t => { const d = this.app.costs.get(t).of.get(key); return d && (d.own[0] || d.into[0]) }, tid = has(this.target) ? this.target : ids.find(has); if (tid) this.hold(has(tid).address, tid)
    }
    closeAll(); this.panel.show('disassembly'); this.follow(); this.shown ? this.focus(this.places[0] ?? this.shown.now) : document.getElementById('tab-disassembly')?.focus()
  }
  draw() {
    const ids = this.ids(); if (!ids.length) { this.shown = null; return h('p.empty', EMPTY) }
    const { app } = this, { tid, c, here, d, of, s } = this.state(), others = d?.own.length ? [] : of, was = this.shown
    this.drawn = { s, key: here?.key }
    const pick = h('select', { id: 'asm-pick', 'aria-label': 'Subprogram', onchange: e => { this.leave(); if (e.target.value) this.hold(+e.target.value); else this.pin = null; this.panel.render(); document.getElementById('asm-pick')?.focus() } }, this.options(c, of, s))
    const bar = h('div.monbar.asmbar', ids.length > 1 && h('div.seg', { role: 'group', 'aria-label': 'Board' }, ids.map(id => h('button', { 'aria-pressed': String(id === tid), onclick: () => this.board(id) }, target(id).short))), pick,
      h('button', { disabled: !this.back.length, onclick: () => this.goBack() }, 'Back'), s && h('button', { onclick: () => this.copy(c, s, tid) }, 'Copy'), h('button.link.dim.fine', { id: 'asm-marked', title: 'Go to the next of them', onclick: () => this.next() }))
    const notes = [old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new instructions.'),
      others.length > 0 && s && others.includes(s) && h('p.dim.fine', `${path(here.sym)} has no code of its own here. It is inlined into ${others.length > 1 ? `${others.length} subprograms; this is ${s.title}` : s.title}.`)]
    if (!s) { this.shown = null; return [bar, notes, h('p.empty', here ? `${path(here.sym)} is not in the program: ${here.sym.generic ? 'there is no instance of it' : 'it is not used, or it was optimised away'}.` : 'Put the cursor into a subprogram, or choose one above.')] }
    let list; try { list = c.image.listing(s) } catch (e) { console.warn('disassembly', e); this.shown = null; return [bar, notes, h('p.empty', 'The instructions of this subprogram could not be read.')] }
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
    const here = this.at()?.key; this.tid = id; this.pin = null; this.back = []; this.panel.render(); if (here && !this.shown) toast(`Not in the program for the ${target(id).short}.`)
  }

  // ---- the listing ------------------------------------------------------
  build(list, c, s, tid) {
    const items = []; for (const g of list.groups) { items.push({ g }); for (let i = g.first; i <= g.last; i++) items.push({ g, r: list.rows[i] }) }
    const cycles = list.rows.some(r => r.cycles), el = h('div.asm' + (cycles ? '.cyc' : ''), { role: 'grid', 'aria-label': `Instructions of ${s.title} on the ${target(tid).short}`, 'aria-multiselectable': 'true', 'aria-rowcount': items.length + 1 },
      h('div.head', { role: 'row', 'aria-rowindex': 1 }, ['Address', 'Bytes', 'Instruction', cycles && 'Cycles', 'Refers to'].filter(Boolean).map(x => h('span', { role: 'columnheader' }, x))))
    el.onclick = e => { const x = e.target.closest('[data-i]'); if (!x || e.target.closest('button') || getSelection().toString()) return; this.focus(+x.dataset.i); this.source(+x.dataset.i) }
    el.onkeydown = e => this.key(e)
    el.addEventListener('focusin', e => { const x = e.target.closest('[data-i]'); if (x) this.current(+x.dataset.i) })
    this.on = this.places = []; this.shown = { list, items, el, c, s, tid, row: new Map(items.flatMap((x, i) => x.r ? [[x.r.at, i]] : [])), jumps: new Set(list.rows.filter(r => r.to !== undefined && !r.sub).map(r => r.to)), done: 0, now: 0, cycles }
    this.more(this.shown)
  }
  /** Puts more lines on the page, up to and with item `to`; the rest follows bit by bit, so that a large subprogram does not block it. */
  more(v, to = -1) {
    const part = document.createDocumentFragment(); let group = v.group
    do for (const end = Math.min(v.items.length, v.done + SLICE); v.done < end; v.done++) {
      const x = v.items[v.done]; if (!x.r) part.append(group = h('div', { role: 'rowgroup' })); group.append(this.item(v, x, v.done))
    } while (v.done <= to && v.done < v.items.length)
    v.group = group; v.el.append(part); clearTimeout(v.timer)
    if (v.done < v.items.length) v.timer = setTimeout(() => { if (this.shown === v) { this.more(v); this.follow(false) } }, 0)
  }
  item(v, { g, r }, i) {
    const attrs = { role: 'row', 'data-i': i, tabindex: i === v.now ? '0' : '-1', 'aria-rowindex': i + 2, 'aria-selected': 'false' }
    if (!r) {
      const p = g.chain[0], text = p?.line && v.c.image.line(p), by = through(v.s, g.chain), doc = p && v.c.image.doc(p.file)
      return h('div.src', { ...attrs, id: 'g-' + i }, h('span', { role: 'gridcell', 'aria-colspan': v.cycles ? 5 : 4 }, text ? inline(text) : h('span.dim', g.data ? 'Data' : p?.line ? `${short(p.file)}, line ${p.line}` : g.chain.length ? 'From no single line' : 'No source line'), by && h('span.dim.fine', `inlined: ${by}`), text && !doc && h('span.dim.fine', `${short(p.file)}, line ${p.line}`)))
    }
    const inside = v.row.has(r.to), link = (text, run) => h('button.link', { tabindex: '-1', onclick: run }, text), m = /^(.*?)(\[pc, [^\]]*\]|[^,\s]+)$/.exec(r.operands)
    const goes = r.to !== undefined && m && (inside ? () => this.jump(r.to) : r.sub !== undefined ? () => this.open(r.sub) : null), decl = v.c.image.doc(r.file) ? v.c.image.token(r.file, r.line) : -1
    return h('div.ins', { ...attrs, id: 'i-' + hex(r.at), class: r.data ? 'data' : '' }, h('span.a', { role: 'gridcell', title: v.jumps.has(r.at) ? 'Something in this subprogram refers to it' : null }, v.jumps.has(r.at) && h('i', { 'aria-hidden': 'true' }, '›'), hex(r.at)), h('span.b', { role: 'gridcell' }, r.bytes),
      h('span.c', { role: 'gridcell' }, h('b', r.name), ' ', goes ? [m[1], link(m[2], goes)] : r.operands), v.cycles && h('span.n', { role: 'gridcell' }, r.cycles || ''),
      h('span.r', { role: 'gridcell' }, !r.note ? null : r.sub !== undefined ? link(r.note, () => this.open(r.sub)) : decl >= 0 ? link(r.note, () => this.place(r)) : r.note))
  }
  element(i) { const v = this.shown; if (i >= v.done) this.more(v, i); return v.el.querySelector(`[data-i="${i}"]`) }
  /** The one line that is reached with Tab, and its links */
  current(i) {
    const v = this.shown, set = (n, t) => { const x = this.element(n); x.tabIndex = t; for (const b of x.querySelectorAll('button')) b.tabIndex = t }
    if (i !== v.now) set(v.now, -1); set(i, 0); v.now = i
  }
  focus(i) { this.current(i); const x = this.element(i); x.focus({ preventScroll: true }); x.scrollIntoView({ block: 'nearest' }) }
  key(e) {
    const v = this.shown, last = v.items.length - 1, to = { ArrowDown: v.now + 1, ArrowUp: v.now - 1, PageDown: v.now + 15, PageUp: v.now - 15, Home: 0, End: last }[e.key]
    if (e.ctrlKey || e.metaKey || e.altKey || e.shiftKey) return
    if (to !== undefined) { e.preventDefault(); this.focus(Math.max(0, Math.min(last, to))) } else if (e.key === 'Enter' && !e.target.closest('button')) { e.preventDefault(); this.source(v.now) }
  }

  // ---- ways through the program -----------------------------------------
  /** Remembers the place in the listing and in the source. */
  leave() { const v = this.shown, { app } = this; if (v) { this.back.push({ tid: v.tid, address: v.s.address, now: v.now, doc: app.doc, pos: app.editor.pos }); this.back = this.back.slice(-50) } }
  goBack() {
    const b = this.back.pop(), { app } = this; if (!b) return
    if (!app.costs.get(b.tid)?.all.some(s => s.address === b.address)) return this.panel.render()
    if (app.readOnly(b.doc) || app.project.docs[b.doc] !== undefined) app.open(b.doc, null, { pos: b.pos, focus: false })
    this.hold(b.address, b.tid); this.panel.render(); if (this.shown) this.focus(Math.min(b.now, this.shown.items.length - 1))
  }
  jump(address) { this.leave(); this.focus(this.shown.row.get(address)); this.panel.render() }
  /** Follows a call. The source goes along if the subprogram is in the project. */
  open(sub) {
    const v = this.shown, s = v.c.all[sub], w = this.app.analysis().worlds.get(v.tid); this.leave()
    const key = [...v.c.of].find(([, d]) => d.own.includes(s))?.[0], sym = key && declaration(w, key); if (sym) this.app.goto(w.completion.get(sym) || sym, { focus: false })
    this.hold(s.address, v.tid); this.panel.render(); if (this.shown) this.focus(0)
  }
  /** Shows a place of the program in the source; the listing stays. */
  place(p) {
    const { app } = this, v = this.shown, doc = v.c.image.doc(p.file), tok = v.c.image.token(p.file, p.line)
    if (app.project.docs[doc] === undefined) return false
    if (!v.c.image.same(doc, app.project.docs[doc])) { toast('This package has changed since the build, so the line is not known any more.'); return true }
    app.open(doc, tok < 0 ? null : tok, { focus: false, length: false }); this.hold(v.s.address, v.tid); this.follow(false); return true
  }
  source(i) { const p = this.shown.items[i].g.chain.find(p => p.line && this.shown.c.image.doc(p.file)); if (p) this.place(p) }

  // ---- in step with the source ------------------------------------------
  /** The cursor has moved: marks what comes from its line. scroll: bring it into view */
  follow(scroll = true) {
    const { app } = this, v = this.shown; if (this.panel.tab !== 'disassembly' || !app.doc) return
    if (this.ids().length) { const { s, here } = this.state(); if (s !== this.drawn?.s || here?.key !== this.drawn.key) return this.panel.render() }
    if (!v) return
    const doc = app.editor.view.state.doc, line = doc.lineAt(app.editor.pos), im = v.c.image, on = new Set()
    if (!app.readOnly(app.doc) && im.same(app.doc, app.project.docs[app.doc])) {
      const T = im.toks?.text === app.editor.text ? im.toks.list : (im.toks = { text: app.editor.text, list: app.unitFor(app.doc)?.tree.toks || [] }).list, k = []; T.forEach((t, i) => { if (t.from >= line.from && t.from < line.to) k.push(i) })
      const lines = im.lines(app.doc, k); if (lines.size) v.items.forEach((x, i) => { if (x.g.chain.some(p => lines.has(`${p.file}:${p.line}`))) on.add(i) })
    }
    for (const i of this.on) if (!on.has(i)) this.paint(i, false)
    for (const i of on) this.paint(i, true)
    this.on = [...on]
    const rows = this.on.filter(i => v.items[i].r).length, places = this.on.filter((i, n) => i !== this.on[n - 1] + 1), b = document.getElementById('asm-marked'); this.places = places
    if (b) { b.hidden = !rows; b.textContent = `This line: ${plural(rows, 'instruction')}${places.length > 1 ? ` in ${places.length} places` : ''}` }
    if (scroll && places.length && !v.el.contains(document.activeElement)) { const box = v.el.parentElement?.getBoundingClientRect(), seen = i => { if (i >= v.done) return false; const r = this.element(i).getBoundingClientRect(); return r.bottom > box.top + 50 && r.top < box.bottom - 10 }; if (box && !places.some(seen)) this.reveal(places[0]) }
  }
  paint(i, on) { if (i >= this.shown.done) return; const x = this.element(i); x.classList.toggle('on', on); x.setAttribute('aria-selected', String(on)) }
  reveal(i) { const x = this.element(i), b = x.closest('#panel-body'); if (b) b.scrollTop += x.getBoundingClientRect().top - b.getBoundingClientRect().top - 52 }
  next() { const l = this.places, v = this.shown; if (l.length) { this.focus(l.find(i => i > v.now) ?? l[0]); this.reveal(v.now) } }
  async copy(c, s, tid) { try { await navigator.clipboard.writeText(c.image.text(s, target(tid).name)); toast('The listing is copied.') } catch { toast('The browser did not allow copying. Select the text and press Ctrl+C.', 'error') } }
}
