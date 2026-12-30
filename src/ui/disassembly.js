// SPDX-License-Identifier: AGPL-3.0-or-later
// The editor shows instructions instead of the source: those of the subprogram at the cursor, from the last build, with one column for each target.
// The editor stays below, with its cursor: a line that is chosen in one column moves the cursor, and every column marks what comes from its line.
// src/platform/disassembly.js has the data.
import { h, $, fill, plural, keepFocus, keyLabel } from './dom.js'
import { signature } from '../ada/model.js'
import { target } from '../platform/targets.js'
import { docInfo } from '../platform/project.js'
import { keys, path } from '../platform/costs.js'
import { around, declaration, hex, short } from '../platform/disassembly.js'
import { inline } from './code.js'
import { toast, closeAll } from './overlays.js'
import { old, pending } from './costs.js'

const num = n => n.toLocaleString('en'), SLICE = 250                     // lines put on the page at once
const HEAD = 30                                                          // height of the names of the columns, which stay on top of a listing

/** A subprogram remembered as { name, address, decl }: the next build may put it elsewhere, names of the compiler's own may occur twice, and overloaded ones are numbered anew. */
const same = (c, { name, address, decl }) => {
  if (decl) { const d = c.of.get(decl), l = d ? (d.own.length ? d.own : d.into) : []; return l.find(s => s.name === name) || l[0] || null }
  return c.all.find(s => s.name === name && s.address === address) || c.all.find(s => s.name === name) || null
}

/** What one target made of the subprogram */
class Column {
  constructor(view, tid) {
    this.view = view; this.app = view.app; this.tid = tid; this.on = new Set(); this.places = []; this.s = this.shown = this.last = this.waits = this.failed = null
    this.head = h('div.colhead'); this.notes = h('div.colnotes'); this.body = h('div.colbody')
    this.el = h('section.asmcol', { 'data-target': tid, 'aria-label': target(tid).name }, this.head, this.notes, this.body)
    this.el.addEventListener('focusin', () => { view.active = tid })
  }
  get costs() { return this.app.costs.get(this.tid) }

  draw() {
    const { view, app, tid } = this, c = this.costs, { s, here, others, missing } = view.wanted(tid), was = this.shown, last = was || this.last, top = this.top
    this.s = s; if (this.waits?.s !== s) this.waits = null
    if (this.failed?.s !== s) this.failed = null
    const list = s && c.image.have(s), notes = [old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new instructions.'),
      others.includes(s) && h('p.dim.fine', `${path(here.sym)} has no code of its own here. It is inlined into ${others.length > 1 ? `${others.length} subprograms; this is ${s.title}` : s.title}.`)]
    let body
    if (!s) body = h('p.empty', { tabindex: '-1' }, missing ? `${missing} is not in the program for the ${target(tid).short}.` : here ? `${path(here.sym)} is not in the program: ${here.sym.generic ? 'there is no instance of it' : 'it is not used, or it was optimised away'}.` : 'Put the cursor into a subprogram, or choose one above.')
    else if (this.failed) body = h('p.empty', { tabindex: '-1', role: 'status' }, `The instructions of this subprogram could not be read. (${this.failed.why}) `, h('button.link.under.again', { onclick: () => { this.failed = null; this.draw() } }, 'Try again'))
    else if (!list) { body = h('p.empty.asm-wait', { tabindex: '-1', role: 'status' }, 'The instructions are being read.'); if (!this.waits) this.read(c, s) }
    if (body) { this.last = last; this.shown = null } else if (was?.list !== list) this.build(list, c, s)
    if (list && !list.groups.some(g => g.chain.length)) notes.push(h('p.dim.fine', 'The build has no source lines for it: only your own packages have them.'))
    const mark = list && this.head.querySelector('.marked:not([hidden])'); keepFocus(this.head, () => fill(this.head, h('b', target(tid).short), list && h('span.dim.fine.figures', { title: `${num(s.instructions)} instructions, ${num(s.size)} bytes` }, `${num(s.instructions)} ${s.instructions === 1 ? 'instruction' : 'instructions'}, ${num(s.size)} ${s.size === 1 ? 'byte' : 'bytes'}`), h('button.link.dim.fine.marked', { title: 'Go to the next of them', hidden: !mark, onclick: () => this.next() }, mark && mark.textContent), h('span.grow'), s && h('button.quiet', { 'aria-label': `Copy the listing for the ${target(tid).short}`, onclick: () => this.copy(c, s) }, 'Copy')))
    fill(this.notes, notes)
    const fresh = this.shown && this.shown !== was, inside = this.body.contains(document.activeElement)
    if (body) fill(this.body, body); else if (this.shown.el.parentNode !== this.body) { fill(this.body, this.shown.el); this.body.scrollTop = 0 }
    const lost = inside && !this.body.contains(document.activeElement); this.follow(fresh, fresh ? undefined : top)
    if (!lost) return
    if (!this.shown) return this.body.firstChild.focus({ preventScroll: true })
    // The keyboard was in the listing before: to the same line, if it still belongs to the cursor, or to the first that does
    const again = last?.s.name === s.name, i = again && this.on.has(last.now) ? last.now : this.places[0] ?? (again ? last.now : 0); this.focus(Math.min(i, this.shown.items.length - 1)); if (this.places.length) this.reveal(i)
  }
  get top() { return this.body.getBoundingClientRect().top }
  /** What stands above the listing has got higher or lower: the lines stay where they were, under the pointer. */
  steady(top) { const by = this.top - top; if (by) this.body.scrollTop += by }
  /** For a change of the width, which breaks lines elsewhere. -> f() that brings the marked line, or else the first one in sight, back to its height */
  anchor() {
    const v = this.shown; if (!v) return () => {}
    const box = this.body.getBoundingClientRect(), y = i => v.rows[i].getBoundingClientRect(), seen = i => i < v.done && y(i).bottom > box.top + HEAD && y(i).top < box.bottom; let i = [...this.on].find(seen)
    if (i === undefined) { let a = 0, b = v.done - 1; while (a < b) { const m = a + b >> 1; if (y(m).bottom > box.top + HEAD) b = m; else a = m + 1 } i = a }
    const was = y(i).top - box.top; return () => { if (this.shown === v) this.body.scrollTop += y(i).top - this.top - was }
  }
  /** Has the listing of a subprogram read, and shows it if it is still the one wanted. */
  async read(c, s) {
    const w = this.waits = { s }
    try { await c.image.listing(s) } catch (e) { console.warn('disassembly', e); if (this.waits === w) this.failed = { s, why: e.message } }
    if (this.waits !== w) return
    this.waits = null; if (!this.view.open || !this.el.isConnected) return
    const a = document.activeElement, here = !a || a === document.body || a.matches('.asm-wait') && this.el.contains(a)
    this.draw(); if (here && w.f && this.shown) w.f()
  }
  /** f() once the listing is there: now, or when the worker has answered. The person may have gone elsewhere by then, so f must be about the focus only. false: there will be none. */
  after(f) { if (this.shown) { f(); return true } if (!this.waits) return false; this.waits.f = f; this.body.firstChild.focus({ preventScroll: true }); return true }

  // ---- the listing ------------------------------------------------------
  build(list, c, s) {
    const items = []; for (const g of list.groups) { items.push({ g }); for (let i = g.first; i <= g.last; i++) items.push({ g, r: list.rows[i] }) }
    const cycles = list.rows.some(r => r.cycles), el = h('div.asm' + (cycles ? '.cyc' : ''), { role: 'grid', 'aria-label': `Instructions of ${s.title} on the ${target(this.tid).short}`, 'aria-multiselectable': 'true', 'aria-rowcount': items.length + 1 },
      h('div.head', { role: 'row', 'aria-rowindex': 1 }, ['Address', 'Bytes', 'Instruction', cycles && 'Cycles', 'Refers to'].filter(Boolean).map(x => h('span', { role: 'columnheader', title: x === 'Cycles' ? 'Where the AVR manual gives one number' : null }, x))))
    const at = e => { const x = e.target.closest('[data-i]'); return x && !e.target.closest('button') ? +x.dataset.i : -1 }
    // A double click means the line that its first click hit.
    let hit = -1; el.onclick = e => { if (e.detail > 1) return; const i = hit = at(e); if (i < 0 || getSelection().toString()) return; this.focus(i); this.source(i) }
    el.ondblclick = () => { if (hit >= 0 && this.source(hit)) this.view.close() }
    el.onkeydown = e => this.key(e)
    el.addEventListener('focusin', e => { const x = e.target.closest('[data-i]'); if (x) this.current(+x.dataset.i) })
    clearTimeout(this.shown?.timer); this.on = new Set(); this.places = []; this.shown = { list, items, el, c, s, row: new Map(items.flatMap((x, i) => x.r ? [[x.r.at, i]] : [])), jumps: new Set(list.rows.filter(r => r.to !== undefined && !r.sub).map(r => r.to)), rows: [], done: 0, now: 0, wanted: null, cycles }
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
    const w = v.wanted, inside = v.el.contains(document.activeElement); if (w && w.i < v.done) { v.wanted = null; if (w.focus ? inside : !inside) { if (w.focus) this.focus(w.i); if (w.top) this.reveal(w.i) } }
  }
  item(v, { g, r }, i) {
    const attrs = { role: 'row', 'data-i': i, tabindex: i === v.now ? '0' : '-1', 'aria-rowindex': i + 2, 'aria-selected': 'false' }
    if (!r) {
      const p = g.chain[0], text = p?.line && v.c.image.line(p), by = g.through, doc = p && v.c.image.doc(p.file)
      return h('div.src', attrs, h('span', { role: 'gridcell', 'aria-colspan': v.cycles ? 5 : 4 }, text ? inline(text) : h('span.dim', g.data ? 'Data' : p?.line ? `${short(p.file)}, line ${p.line}` : g.chain.length ? 'From no single line' : 'No source line'), by && h('span.dim.fine', `inlined: ${by}`), text && !doc && h('span.dim.fine', `${short(p.file)}, line ${p.line}`)))
    }
    const inside = v.row.has(r.to), link = (text, run) => h('button.link', { tabindex: '-1', onclick: run }, text), m = /^(.*?)(\[pc, [^\]]*\]|[^,\s]+)$/.exec(r.operands)
    const goes = r.to !== undefined && m && (inside ? () => this.jump(r.to) : r.sub !== undefined ? () => this.call(r.sub) : null), decl = v.c.image.doc(r.file) ? v.c.image.token(r.file, r.line) : -1
    return h('div.ins', { ...attrs, 'data-at': hex(r.at), class: r.data ? 'data' : '' }, h('span.a', { role: 'gridcell', title: v.jumps.has(r.at) ? 'Something in this subprogram refers to it' : null }, v.jumps.has(r.at) && h('i', { 'aria-hidden': 'true' }, '›'), hex(r.at)), h('span.b', { role: 'gridcell' }, r.bytes),
      h('span.c', { role: 'gridcell' }, h('b', r.name), ' ', goes ? [m[1], link(m[2], goes)] : r.operands), v.cycles && h('span.n', { role: 'gridcell' }, r.cycles || ''),
      h('span.r', { role: 'gridcell' }, !r.note ? null : r.sub !== undefined ? link(r.note, () => this.call(r.sub)) : decl >= 0 ? link(r.note, () => this.place(r)) : r.note))
  }
  /** The one line that is reached with Tab, and its links */
  current(i) {
    const v = this.shown, set = (n, t) => { const x = v.rows[n]; x.tabIndex = t; for (const b of x.querySelectorAll('button')) b.tabIndex = t }
    if (i !== v.now) set(v.now, -1); set(i, 0); v.now = i
  }
  /** A line that is not on the page yet gets the focus when it is; until then the last one there has it. */
  focus(i) { const v = this.shown; v.wanted = i < v.done ? null : { i, focus: true }; this.current(i = Math.min(i, v.done - 1)); const x = v.rows[i]; x.focus({ preventScroll: true }); x.scrollIntoView({ block: 'nearest' }) }
  key(e) {
    const v = this.shown, last = v.items.length - 1, to = { ArrowDown: v.now + 1, ArrowUp: v.now - 1, PageDown: v.now + 15, PageUp: v.now - 15, Home: 0, End: last }[e.key], side = { ArrowLeft: -1, ArrowRight: 1 }[e.key]
    if (e.ctrlKey || e.metaKey || e.altKey || e.shiftKey) return
    if (to !== undefined) this.focus(Math.max(0, Math.min(last, to)))
    else if (side) this.view.beside(this, side)
    else if (e.key === ' ' && !e.target.closest('button')) this.source(v.now)
    else if (e.key === 'Enter' && !e.target.closest('button')) { const r = this.source(v.now); if (r) this.view.close(); else if (r === null) toast('This belongs to no line of your packages.') }
    else return
    e.preventDefault()
  }

  // ---- ways through the program -----------------------------------------
  jump(address) { this.view.leave(this); this.focus(this.shown.row.get(address)); this.view.render() }
  /** Follows a call. The source goes along if the subprogram is in the project, and so do the other columns. */
  call(sub) {
    const { view, tid } = this, s = this.shown.c.all[sub]; view.leave(this)
    view.quietly(() => { const key = view.key(this.costs, s); if (key) view.declared(tid, key) }); view.hold(s, tid); view.render(); this.after(() => this.focus(0))
  }
  /** Puts the cursor to a place of the program in the source, for all columns; the listings stay. null: the place is not in the project, false: nobody knows where it is by now. */
  place(p) {
    const { app, view } = this, v = this.shown, doc = v.c.image.doc(p.file), tok = v.c.image.token(p.file, p.line)
    if (app.project.docs[doc] === undefined) return null
    if (!v.c.image.same(doc, app.project.docs[doc])) { toast('This package has changed since the build, so the line is not known any more.'); return false }
    const stay = view.showing(); view.quietly(() => app.open(doc, tok < 0 ? null : tok, { focus: false, length: false })); view.hold(v.s, this.tid, stay); view.follow(); return true
  }
  source(i) { const p = this.shown.items[i].g.chain.find(p => p.line && this.shown.c.image.doc(p.file)); return p ? this.place(p) : null }

  // ---- in step with the source ------------------------------------------
  /** Marks what comes from the cursor's line. scroll: bring it into view; top: where the listing began before */
  follow(scroll = true, top = this.top) {
    const { app } = this, v = this.shown; if (!v) return
    const doc = app.editor.view.state.doc, line = doc.lineAt(app.editor.pos), im = v.c.image, was = this.on, on = new Set()
    if (!app.readOnly(app.doc) && im.same(app.doc, app.project.docs[app.doc])) {
      const T = im.toks?.text === app.editor.text ? im.toks.list : (im.toks = { text: app.editor.text, list: app.unitFor(app.doc)?.tree.toks || [] }).list, k = []; T.forEach((t, i) => { if (t.from >= line.from && t.from < line.to) k.push(i) })
      const lines = im.lines(app.doc, k); let g, hit; if (lines.size) v.items.forEach((x, i) => { if (x.g !== g) { g = x.g; hit = g.chain.some(p => lines.has(`${p.file}:${p.line}`)) } if (hit) on.add(i) })
    }
    for (const i of was) if (!on.has(i)) this.paint(i, false)
    for (const i of on) if (!was.has(i)) this.paint(i, true)
    this.on = on
    const rows = [...on].filter(i => v.items[i].r).length, places = [...on].filter(i => !on.has(i - 1)), b = this.head.querySelector('.marked'); this.places = places
    if (b) { b.hidden = !rows; b.textContent = `This line: ${plural(rows, 'instruction')}${places.length > 1 ? ` in ${places.length} places` : ''}`; this.steady(top) }
    if (scroll && places.length && !v.el.contains(document.activeElement)) { const box = this.body.getBoundingClientRect(), seen = i => { if (i >= v.done) return false; const r = v.rows[i].getBoundingClientRect(); return r.bottom > box.top + HEAD && r.top < box.bottom - 10 }; if (!places.some(seen)) this.reveal(places[0]) }
  }
  paint(i, on) { const x = this.shown.rows[i]; if (!x) return; x.classList.toggle('on', on); x.setAttribute('aria-selected', String(on)) }
  reveal(i) { const v = this.shown, x = v.rows[i]; if (!x) { v.wanted = { i, focus: v.wanted?.i === i && v.wanted.focus, top: true }; return } this.body.scrollTop += x.getBoundingClientRect().top - this.body.getBoundingClientRect().top - HEAD }
  next() { const l = this.places, v = this.shown; if (l.length) { this.focus(l.find(i => i > v.now) ?? l[0]); this.reveal(v.now) } }
  async copy(c, s) { try { const text = await c.image.text(s, target(this.tid).name).catch(e => { console.warn('disassembly', e); return null }); if (text === null) return toast('The listing could not be written.', 'error'); await navigator.clipboard.writeText(text); toast('The listing is copied.') } catch { toast('The browser did not allow copying. Select the text and press Ctrl+C.', 'error') } }
}

export class Disassembly {
  /** check: starts a build */
  constructor(app, check) { this.app = app; this.check = check; this.open = false; this.off = new Set(); this.reset() }
  /** For another project: back to the source */
  reset() { this.pin = null; this.back = []; this.active = null; this.columns = new Map(); this.still = this.arrived = this.lost = false; this.entries = []; this.seen = undefined; this.typed = -Infinity; this.left = false; if (this.open) this.close(false) }

  // ---- the switch -------------------------------------------------------
  toggle() { if (this.open) this.close(); else this.show() }
  /** key: for this declaration instead of the one at the cursor. */
  show(key) {
    const all = this.ids(), has = t => { const d = this.app.costs.get(t).of.get(key); return d && (d.own[0] || d.into[0]) }, tid = key && (all.includes(this.active) && has(this.active) ? this.active : this.ids(true).find(has) || all.find(has)); this.state(true)
    if (tid) { this.off.delete(tid); this.active = tid; this.hold(has(tid), tid) }
    closeAll(); this.render(); this.focus()
  }
  close(focus = true) { this.state(false); this.pin = null; fill($('asm')); this.columns.clear(); if (focus) { this.app.editor.view.focus(); this.app.editor.select(this.app.editor.pos) } }
  state(on) { this.open = on; $('asm').hidden = !on; $('editor').inert = on; $('asm-switch').setAttribute('aria-checked', String(on)) }
  /** To the line that belongs to the cursor, in the column used last */
  focus() { const c = this.columns.get(this.active) || [...this.columns.values()][0]; if (!c?.after(() => { c.follow(); const i = c.places[0] ?? c.shown.now; c.focus(i); c.reveal(i) })) ($('asm').querySelector('.go') || $('asm-pick') || $('asm-switch')).focus() }
  beside(col, step) { const l = [...this.columns.values()], c = l[l.indexOf(col) + step]; if (c?.shown) { const { now, done } = c.shown, i = c.on.has(now) ? now : c.places.find(i => i < done) ?? now; c.focus(i); if (i !== now) c.reveal(i); c.el.scrollIntoView({ inline: 'nearest', block: 'nearest' }) } }

  // ---- what is shown ----------------------------------------------------
  /** The targets with a program; shown: only those with a column */
  ids(shown = false) { const l = this.app.project.targets.filter(t => this.app.costs.get(t)?.image), some = l.filter(t => !this.off.has(t)); return shown && some.length ? some : l }
  /** The declaration around the cursor, as a target has it. Board has a text for each target: then the one of that name. */
  at(tid) {
    const { app } = this; if (!app.doc || app.readOnly(app.doc)) return null
    const worlds = app.analysis().worlds, own = around(worlds.get(tid), app.doc, app.editor.pos); if (own) return own
    for (const [t, w] of worlds) { const o = t !== tid && around(w, app.doc, app.editor.pos); if (o) return this.twin(tid, o.sym) }
    return null
  }
  /** The declaration of another target that corresponds to this one: { sym, key } or null */
  twin(tid, sym) {
    const w = this.app.analysis().worlds.get(tid), all = w ? [...keys(w)] : [], x = all.find(([s]) => s === sym) || all.find(([s]) => s.kind === sym.kind && path(s)?.toLowerCase() === path(sym).toLowerCase() && signature(s) === signature(sym))
    return x ? { sym: x[0], key: x[1] } : null
  }
  /** Where the cursor is, to notice when it gets into another subprogram */
  get here() { for (const t of this.ids()) { const x = this.at(t); if (x) return x.key } return undefined }
  /** The declaration of the project a subprogram comes from */
  key(c, s) { return [...c.of].find(([, d]) => d.own.includes(s))?.[0] }
  /** What each column shows now */
  showing() { return new Map([...this.columns].filter(([, c]) => c.s).map(([t, c]) => [t, this.note(t, c.s)])) }
  note(tid, s) { return { name: s.name, address: s.address, decl: this.key(this.app.costs.get(tid), s) } }
  /** stay: what the columns go on showing, if they are not to show the same subprogram */
  hold(s, tid, stay = null) {
    const note = this.note(tid, s), w = note.decl && this.app.analysis().worlds.get(tid), sym = w && declaration(w, note.decl)
    this.pin = { tid, stay, ...note, title: s.title, here: this.here, keys: new Map(sym ? this.app.project.targets.map(t => [t, this.twin(t, sym)?.key]) : []) }
  }
  /** The person has gone somewhere in the source: that counts more than an earlier choice. */
  arrive() { if (this.open && !this.still) { this.pin = null; this.arrived = true } }
  /** Is the text in the middle of a change, perhaps by somebody else in the session? Then nobody can say where the cursor is, and everything stays. */
  get unsettled() { const { app } = this; return !this.arrived && !app.readOnly(app.doc) && app.unitFor(app.doc)?.tree.errors.length > 0 }
  /** Which subprogram a column shows: { s, here, others: those the one at the cursor is inlined into, missing }. A choice holds until the cursor gets into another subprogram. */
  wanted(tid) {
    const c = this.app.costs.get(tid), p = this.pin, here = this.at(tid), d = here && c.of.get(here.key), of = d ? (d.own.length ? d.own : d.into) : []
    if (!p) { const was = this.unsettled && this.columns.get(tid)?.s; return was ? { s: same(c, this.note(tid, was)) || null, here, others: [] } : { s: of[0] || null, here, others: d?.own.length ? [] : of } }
    const own = p.stay?.get(tid) || tid === p.tid && p, exact = own && same(c, own); if (exact) return { s: exact, here, others: d?.own.length ? [] : of, missing: null }
    // Of the project: by its declaration, because overloaded subprograms have the same title. Anything else by its name.
    const worlds = this.app.analysis().worlds, find = (t, key) => { const w = key && worlds.get(t); return w && declaration(w, key) }, k = p.keys.get(tid), sym = find(tid, k) || find(p.tid, p.decl), there = sym && this.twin(tid, sym), e = there && c.of.get(there.key)
    if (sym) { const l = e ? (e.own.length ? e.own : e.into) : []; return { s: l.find(x => x.name === p.name) || l[0] || null, here: there || here, others: e?.own.length ? [] : l, missing: l.length ? null : p.title } }
    const like = c.all.filter(x => x.title === p.title), s = like.find(x => x.name === p.name) || like[0] || null
    return { s, here, others: d?.own.length ? [] : of, missing: s ? null : p.title }
  }
  /** Moves the cursor without showing each step. */
  quietly(f) { this.still = true; try { f() } finally { this.still = false } }

  render() {
    if (!this.open) return
    const all = this.ids(); if (all.every(t => this.off.has(t))) this.off.clear()                                             // the last one that was not hidden is gone
    const { app } = this, box = $('asm'), ids = this.ids(true), late = pending(app), hold = this.unsettled, had = box.contains(document.activeElement); if (!hold && this.pin && this.pin.here !== this.here) this.pin = null
    this.back = this.back.filter(b => { const c = app.costs.get(b.tid); return app.project.targets.includes(b.tid) && (!c?.image || same(c, b)) })
    if (!ids.length) { this.columns.clear(); this.lost ||= had; return keepFocus(box, () => fill(box, h('div.nothing', late.length ? late : [h('p.empty', 'The instructions are taken from the compiled program, and there is none yet.'), h('button.go', { onclick: () => this.check() }, 'Check')]))) }
    let bar = box.querySelector('.asmbar'); if (!bar) fill(box, bar = h('div.asmbar'), h('div.late'), h('div.cols'))
    for (const t of [...this.columns.keys()]) if (!ids.includes(t)) this.columns.delete(t)
    for (const t of ids) if (!this.columns.has(t)) this.columns.set(t, new Column(this, t))
    const cols = ids.map(t => this.columns.get(t)), row = box.querySelector('.cols')
    // Those that stay are not touched, or they would lose their place.
    const back = [...row.children].length !== cols.length ? cols.filter(c => c.el.isConnected).map(c => c.anchor()) : []
    for (const x of [...row.children]) if (!cols.some(c => c.el === x)) x.remove()
    cols.forEach((c, i) => { if (row.children[i] !== c.el) row.insertBefore(c.el, row.children[i] || null) }); for (const f of back) f()
    this.columns = new Map(ids.map(t => [t, this.columns.get(t)])); if (!hold) { this.seen = this.here; this.arrived = false }
    fill(box.querySelector('.late'), late); for (const c of cols) c.draw()
    // The list stays the same element, or typing a name in it would begin anew with each letter.
    if (!bar.firstChild) fill(bar, h('span.tids'), h('select', { id: 'asm-pick', 'aria-label': 'Subprogram', onchange: e => this.choose(e.target.value), onblur: () => { this.typed = -Infinity }, onkeydown: e => { const t = performance.now(); if (e.key.length > 1) this.typed = -Infinity; else { if (t - this.typed > 1000) this.left = false; this.typed = t } } }), h('button.back', { onclick: () => this.goBack() }, 'Back'))
    const [tids, pick, b] = bar.children, options = this.options(cols), now = options.pop(), list = h('select', options); keepFocus(tids, () => fill(tids, this.chooser())); if (list.innerHTML !== pick.innerHTML) fill(pick, [...list.children]); pick.value = now ?? ''
    if (!this.back.length && document.activeElement === b) pick.focus()
    b.disabled = !this.back.length
    const a = document.activeElement; if ((had || this.lost) && (!a || a === document.body || this.lost && a.id === 'asm-switch')) this.focus()
    this.lost = false
  }
  chooser() {
    const all = this.ids(), on = this.ids(true); if (all.length < 2) return null
    return h('div.seg', { role: 'group', 'aria-label': 'Targets side by side' }, all.map(id => h('button', { 'aria-pressed': String(on.includes(id)), disabled: on.length === 1 && on[0] === id, title: on.includes(id) ? `Hide the ${target(id).short}` : `Show the ${target(id).short}, too`, onclick: () => { if (on.includes(id)) this.off.add(id); else this.off.delete(id); this.render() } }, target(id).short)))
  }
  /** Subprograms to choose from: those of the cursor, of the project, and all else in one of the programs. */
  options(cols) {
    const groups = [['At the cursor', new Map()], ['Your program', new Map()], ['Start code, runtime and crates', new Map()]], known = new Map(); this.entries = []; let now = null
    const first = cols.find(c => c.tid === this.active && c.s) || cols.find(c => c.s)
    for (const col of cols) {
      const c = col.costs, own = new Set([...c.of.values()].flatMap(d => d.own)), here = this.at(col.tid), d = here && c.of.get(here.key), of = new Set(d ? (d.own.length ? d.own : d.into) : []), n = new Map(), all = c.all.filter(x => x.size && !/\+\d+$/.test(x.name)); for (const x of all) n.set(x.title, (n.get(x.title) || 0) + 1)
      for (const s of all) { const label = n.get(s.title) > 1 ? `${s.title} (${s.name})` : s.title; if (!known.has(label)) { known.set(label, this.entries.length); groups[of.has(s) ? 0 : own.has(s) ? 1 : 2][1].set(label, this.entries.length); this.entries.push({ tid: col.tid, s }) } if (col === first && s === col.s) now = known.get(label) }
    }
    return [h('option', { value: '', hidden: now !== null }, 'Choose a subprogram'), groups.map(([label, l]) => l.size > 0 && h('optgroup', { label }, [...l].sort(([a], [b]) => a.localeCompare(b)).map(([text, i]) => h('option', { value: String(i) }, text)))), now]
  }
  /** Typing a name in the list passes over others: only where that began is remembered. */
  choose(i) { const typing = performance.now() - this.typed < 1000; if (!typing || !this.left) this.leave(); this.left = typing; const x = i !== '' && this.entries[i]; if (x) this.hold(x.s, x.tid); else this.pin = null; this.render(); $('asm-pick')?.focus() }

  // ---- ways through the program -----------------------------------------
  /** Remembers the place in the listing and in the source. */
  leave(col = this.columns.get(this.active) || [...this.columns.values()][0]) {
    const v = col?.shown, { app } = this; if (!v) return
    this.back.push({ tid: col.tid, ...this.note(col.tid, v.s), now: v.now, doc: app.doc, tok: app.place().tok, key: this.at(col.tid)?.key }); this.back = this.back.slice(-50)
  }
  goBack() {
    const b = this.back.pop(), { app } = this; if (!b) return
    const c = app.costs.get(b.tid), s = c?.image && same(c, b); if (!s) return this.render()
    const board = !app.readOnly(b.doc) && docInfo(b.doc).board, gone = board && !app.project.targets.includes(board)
    // An edit may have moved the text: then to the subprogram the cursor was in.
    if (!gone && (app.readOnly(b.doc) || app.project.docs[b.doc] !== undefined)) this.quietly(() => { app.open(b.doc, b.tok, { focus: false, length: false }); if (b.key && this.at(b.tid)?.key !== b.key) this.declared(b.tid, b.key) })
    this.off.delete(b.tid); this.active = b.tid; this.hold(s, b.tid); this.render(); const col = this.columns.get(b.tid); col?.after(() => col.focus(Math.min(b.now, col.shown.items.length - 1)))
  }
  /** Puts the cursor to a subprogram of the project, if it is still there. */
  declared(tid, key) { const w = this.app.analysis().worlds.get(tid), sym = declaration(w, key); if (sym) this.app.goto(w.completion.get(sym) || sym, { focus: false }) }

  /** The cursor has moved. */
  follow() {
    if (!this.open || this.still || !this.app.doc) return
    if (this.arrived || !this.unsettled && this.here !== this.seen) return this.render()
    for (const c of this.columns.values()) c.follow()
  }
}
