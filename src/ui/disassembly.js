// SPDX-License-Identifier: AGPL-3.0-or-later
// The editor shows instructions instead of the source: those of the open package or procedure, from the last build, with one column for each target.
// These are its subprograms, one after the other, and then what was inlined from it into others. A call leads to the unit it calls; code outside the project is shown alone.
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

const num = n => n.toLocaleString('en'), count = (n, w) => `${num(n)} ${w}${n === 1 ? '' : 's'}`, SLICE = 250                     // lines put on the page at once
const HEAD = 30                                                          // height of the names of the columns, which stay on top of a listing

/** A subprogram remembered as { name, address, decl }: the next build may put it elsewhere, names of the compiler's own may occur twice, and overloaded ones are numbered anew. */
const same = (c, { name, address, decl }) => {
  if (decl) { const l = c.of.get(decl)?.code || []; return l.find(s => s.name === name) || l[0] || null }
  return c.all.find(s => s.name === name && s.address === address) || c.all.find(s => s.name === name) || null
}
const unitOf = doc => doc && docInfo(doc).name
/** The unit of the project that a name begins with, written "climate.start" or "climate__start", or undefined. That of an instance has it from the unit with the instance, not from the generic's. */
const unitIn = (c, name) => [...new Set(Object.values(c.image.prog.docs).map(unitOf))].filter(u => name.toLowerCase().replaceAll('__', '.').startsWith(u + '.')).sort((a, b) => b.length - a.length)[0]
const namesake = (c, s) => unitIn(c, s.name)
/** Whether a declaration is a generic or in one */
const generic = sym => { for (let x = sym; x; x = x.scope?.owner) if (x.generic) return true; return false }
/** Whether a place of a listing is within a declaration, and so its code */
const within = (d, p) => p.home !== undefined && d.places.some(x => x.file === p.home && x.first <= p.first && p.first <= x.last)

/** What one target made of the unit */
class Column {
  constructor(view, tid) {
    this.view = view; this.app = view.app; this.tid = tid; this.on = new Set(); this.places = []; this.shown = this.last = this.waits = this.failed = null; this.inside = undefined
    this.head = h('div.colhead'); this.notes = h('div.colnotes'); this.body = h('div.colbody')
    this.el = h('section.asmcol', { 'data-target': tid, 'aria-label': target(tid).name }, this.head, this.notes, this.body)
    this.el.addEventListener('focusin', () => { view.active = tid })
    // Who scrolls is not taken elsewhere by a line that is still on its way. A press on the scroll bar hits the box itself.
    const stay = () => { this.turn = null; if (this.shown) this.shown.wanted = null }
    for (const e of ['wheel', 'touchmove']) this.body.addEventListener(e, stay, { passive: true }); this.body.addEventListener('pointerdown', e => { if (e.target === this.body) stay() })
  }
  get costs() { return this.app.costs.get(this.tid) }

  /** What to show: { alone } for a subprogram outside the project, else { own, others } of the unit. Taken from the build, so it does not matter whether the text can be read just now. */
  wanted() {
    const { view, app } = this, c = this.costs, { visit, unit } = view, whole = x => x.size && !/\+\d+$/.test(x.name); if (visit) { const s = same(c, visit); return { own: s ? [s] : [], others: [], alone: true } }
    // In the order of the source; then what has no declaration of its own there: subprograms of instances, and the elaboration of the package
    const mine = [...c.of.values()].filter(d => d.place && unitOf(c.image.doc(d.place.file)) === unit).sort((a, b) => /#body$/.test(c.image.doc(a.place.file)) - /#body$/.test(c.image.doc(b.place.file)) || a.place.first - b.place.first).flatMap(d => d.code)
    const own = [...new Set([...mine, ...c.all.filter(s => namesake(c, s) === unit)])].filter(whole)
    return { own, others: c.all.filter(s => whole(s) && !own.includes(s) && (s.units.includes(unit) || s.files.some(f => unitOf(c.image.doc(f)) === unit))), alone: false }
  }
  /** A line of the listing in a form that outlives a build */
  mark(i) { const v = this.shown, x = v?.items[i]; return x && { ...this.view.note(v.c, x.part.s), n: i - x.part.at, of: v.name } }
  /** Where that is now, or -1 */
  find(m) { const v = this.shown, s = m && same(v.c, m), p = s && v.parts.find(p => p.s === s); return p ? Math.min(p.at + m.n, p.end) : -1 }

  /** arrived: the person has gone somewhere in the source, so it has to come into view */
  draw(arrived = false) {
    const { view, app, tid } = this, c = this.costs, w = this.wanted(), all = [...w.own, ...w.others], name = view.title(), key = all.map(s => s.address).join(), was = this.shown, last = was ? this.mark(was.now) : this.last, top = this.top
    if (this.waits?.c !== c || this.waits.key !== key) this.waits = null
    if (this.failed?.c !== c || this.failed.key !== key) this.failed = null
    const lists = all.map(s => c.image.have(s)), ready = all.length && lists.every(Boolean), here = !w.alone && view.at(tid), d = here && c.of.get(here.key), short = target(tid).short
    const notes = [old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new instructions.')]
    let body, parts = null
    if (all.length && !ready && this.failed) body = h('p.empty', { tabindex: '-1', role: 'status' }, `The instructions could not be read. (${this.failed.why}) `, h('button.link.under.again', { onclick: () => { this.failed = null; this.draw() } }, 'Try again'))
    else if (all.length && !ready) { body = h('p.empty.asm-wait', { tabindex: '-1', role: 'status' }, 'The instructions are being read.'); if (!this.waits) this.read(c, all, key) }
    else {
      const from = g => g.chain.some(p => [p.file, p.home].some(f => unitOf(c.image.doc(f)) === view.unit) || p.who && unitIn(c, p.who) === view.unit)
      parts = all.map((s, i) => ({ s, list: lists[i], whole: i < w.own.length, groups: i < w.own.length ? lists[i].groups : lists[i].groups.filter(from) })).filter(p => p.groups.length)
      if (!parts.length) body = h('p.empty', { tabindex: '-1' }, w.alone || Object.values(c.image.prog.docs).some(d => unitOf(d) === view.unit) ? `Nothing of ${name} is in the program for the ${short}. ${w.alone ? '' : 'It has no code, is not used, or was optimised away.'}` : `${name} was not in the project when the program for the ${short} was built. Press Check.`)
      else if (d && !d.code.length && !d.into.length && unitOf(app.doc) === view.unit) notes.push(h('p.dim.fine', `${path(here.sym)} is not in the program: ${here.sym.generic ? 'there is no instance of it' : 'it is not used, or it was optimised away'}.`))
    }
    if (body) { this.last = last; this.shown = null } else if (was?.name !== name || was.parts.length !== parts.length || was.parts.some((p, i) => p.list !== parts[i].list || p.whole !== parts[i].whole)) this.build(parts, c, name)
    if (w.alone && this.shown && !parts[0].groups.some(g => g.chain.length)) notes.push(h('p.dim.fine', 'The build has no source lines for it: only your own packages have them.'))
    const sum = (l, f) => l.reduce((n, x) => n + f(x), 0), n = sum(w.own, s => s.instructions), size = sum(w.own, s => s.size), away = parts ? sum(parts.filter(p => !p.whole), p => sum(p.groups, g => g.last - g.first + 1)) : 0
    const figures = [w.own.length && `${count(n, 'instruction')}, ${count(size, 'byte')}`, away && `${w.own.length ? '' : `${count(away, 'instruction')} `}${w.own.length ? `${num(away)} more ` : ''}inlined elsewhere`].filter(Boolean).join(', ')
    const mark = this.shown && this.head.querySelector('.marked:not([hidden])'); keepFocus(this.head, () => fill(this.head, h('b', short), this.shown && h('span.dim.fine.figures', { title: figures }, figures), h('button.link.dim.fine.marked', { title: 'Go to the next of them', hidden: !mark, onclick: () => this.next() }, mark && mark.textContent), h('span.grow'), this.shown && w.own.length > 0 && h('button.quiet', { 'aria-label': `Copy the listing for the ${short}`, onclick: () => this.copy(c, w.own) }, 'Copy')))
    fill(this.notes, notes)
    const fresh = this.shown && this.shown !== was, inside = this.body.contains(document.activeElement)
    if (body) fill(this.body, body); else if (this.shown.el.parentNode !== this.body) { fill(this.body, this.shown.el); this.body.scrollTop = 0 }
    const lost = inside && !this.body.contains(document.activeElement); this.follow(fresh || arrived, fresh ? undefined : top)
    if (!fresh) { if (lost) this.body.firstChild.focus({ preventScroll: true }); return }
    // The same line as before a build, unless the cursor is on another one; in another unit, the place of the cursor
    const again = last?.of === name ? this.find(last) : -1, i = again >= 0 && (this.on.has(again) || !this.places.length) ? again : this.cursor
    if (lost) this.focus(i)
    this.reveal(i)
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
  /** Has the listings read, and shows them if they are still wanted. */
  async read(c, all, key) {
    const w = this.waits = { c, key }
    try { await Promise.all(all.map(s => c.image.listing(s))) } catch (e) { console.warn('disassembly', e); if (this.waits === w) this.failed = { c, key, why: e.message } }
    if (this.waits !== w) return
    this.waits = null; if (!this.view.open || !this.el.isConnected) return
    const a = document.activeElement, here = !a || a === document.body || a.matches('.asm-wait') && this.el.contains(a)
    this.draw(); if ((here || w.always) && w.f && this.shown) w.f()
  }
  /** f() once the listing is there: now, or when the worker has answered. The person may have gone elsewhere by then, so f must be about the focus only. false: there will be none. */
  after(f, focus = true) { if (this.shown) { f(); return true } if (!this.waits) return false; this.waits.f = f; this.waits.always = !focus; if (focus) this.body.firstChild.focus({ preventScroll: true }); return true }

  // ---- the listing ------------------------------------------------------
  /** parts: [{ s, list, whole, groups }], each gets at and end: its first and last line */
  build(parts, c, name) {
    const items = []; for (const part of parts) { part.at = items.length; items.push({ part }); for (const g of part.groups) { items.push({ part, g }); for (let i = g.first; i <= g.last; i++) items.push({ part, g, r: part.list.rows[i] }) } part.end = items.length - 1 }
    const rows = items.filter(x => x.r).map(x => x.r), cycles = rows.some(r => r.cycles), el = h('div.asm' + (cycles ? '.cyc' : ''), { role: 'grid', 'aria-label': `Instructions of ${name} on the ${target(this.tid).short}`, 'aria-multiselectable': 'true', 'aria-rowcount': items.length + 1 },
      h('div.head', { role: 'row', 'aria-rowindex': 1 }, ['Address', 'Bytes', 'Instruction', cycles && 'Cycles', 'Refers to'].filter(Boolean).map(x => h('span', { role: 'columnheader', title: x === 'Cycles' ? 'Where the AVR manual gives one number' : null }, x))))
    const at = e => { const x = e.target.closest('[data-i]'); return x && !e.target.closest('button') ? +x.dataset.i : -1 }
    // A double click means the line that its first click hit.
    let hit = -1; el.onclick = e => { if (e.detail > 1) return; const i = hit = at(e); if (i < 0 || getSelection().toString()) return; this.focus(i); this.source(i) }
    el.ondblclick = () => { if (hit >= 0 && this.source(hit)) this.view.close() }
    el.onkeydown = e => { this.turn = null; this.key(e) }
    el.addEventListener('focusin', e => { const x = e.target.closest('[data-i]'); if (x) this.current(+x.dataset.i) })
    clearTimeout(this.shown?.timer); this.on = new Set(); this.places = []; this.inside = undefined; this.shown = { parts, name, items, el, c, row: new Map(items.flatMap((x, i) => x.r ? [[x.r.at, i]] : [])), jumps: new Set(rows.filter(r => r.to !== undefined && r.sub === undefined).map(r => r.to)), rows: [], done: 0, now: 0, wanted: null, cycles }
    const v = this.shown; this.more(v)
  }
  /** Puts more lines on the page; the rest follows bit by bit, so that a large package does not block it. */
  more(v) {
    const part = document.createDocumentFragment()
    for (const end = Math.min(v.items.length, v.done + SLICE); v.done < end; v.done++) {
      const x = v.items[v.done]; if (!x.r) part.append(v.group = h('div', { role: 'rowgroup' })); v.group.append(v.rows[v.done] = this.item(v, x, v.done)); if (this.on.has(v.done)) this.paint(v.done, true)
    }
    v.el.append(part); if (v.done < v.items.length) v.timer = setTimeout(() => { if (this.shown === v) this.more(v) }, 0)
    // A line that was asked for before it was there; not if the person has gone elsewhere in the meantime
    const w = v.wanted, inside = v.el.contains(document.activeElement); if (w && w.i < v.done) { v.wanted = null; if (w.focus ? inside : !inside) { if (w.focus) this.focus(w.i); if (w.top) this.reveal(w.i) } }
  }
  item(v, { part, g, r }, i) {
    const attrs = { role: 'row', 'data-i': i, tabindex: i === v.now ? '0' : '-1', 'aria-rowindex': i + 2, 'aria-selected': 'false' }
    if (!g) {
      const { s, whole } = part, [text, of] = this.view.label(v.c, s, this.tid)
      return h('div.sub', attrs, h('span', { role: 'gridcell', 'aria-colspan': v.cycles ? 5 : 4 }, whole ? h('b', text) : ['Inlined into ', h('button.link', { tabindex: '-1', title: 'Show all of it', onclick: () => this.call(s) }, h('b', text))], whole && of && h('span.dim.fine', of), whole && h('span.dim.fine', `${count(s.instructions, 'instruction')}, ${count(s.size, 'byte')}`)))
    }
    if (!r) {
      const p = g.chain[0], text = p?.line && v.c.image.line(p), by = g.through, doc = p && v.c.image.doc(p.file)
      return h('div.src', attrs, h('span', { role: 'gridcell', 'aria-colspan': v.cycles ? 5 : 4 }, text ? inline(text) : h('span.dim', g.data ? 'Data' : p?.line ? `${short(p.file)}, line ${p.line}` : g.chain.length ? 'From no single line' : 'No source line'), by && h('span.dim.fine', `inlined: ${by}`), text && !doc && h('span.dim.fine', `${short(p.file)}, line ${p.line}`)))
    }
    const link = (text, run) => h('button.link', { tabindex: '-1', onclick: run }, text), m = /^(.*?)(\[pc, [^\]]*\]|[^,\s]+)$/.exec(r.operands)
    const goes = r.to !== undefined && m && (r.sub !== undefined ? () => this.call(v.c.all[r.sub]) : v.row.has(r.to) ? () => this.jump(r.to) : null), decl = v.c.image.doc(r.file) ? v.c.image.token(r.file, r.line) : -1
    return h('div.ins', { ...attrs, 'data-at': hex(r.at), class: r.data ? 'data' : '' }, h('span.a', { role: 'gridcell', title: v.jumps.has(r.at) ? 'Something shown here refers to it' : null }, v.jumps.has(r.at) && h('i', { 'aria-hidden': 'true' }, '›'), hex(r.at)), h('span.b', { role: 'gridcell' }, r.bytes),
      h('span.c', { role: 'gridcell' }, h('b', r.name), ' ', goes ? [m[1], link(m[2], goes)] : r.operands), v.cycles && h('span.n', { role: 'gridcell' }, r.cycles || ''),
      h('span.r', { role: 'gridcell' }, !r.note ? null : r.sub !== undefined ? link(r.note, () => this.call(v.c.all[r.sub])) : decl >= 0 ? link(r.note, () => this.place(r)) : r.note))
  }
  /** The one line that is reached with Tab, and its links */
  current(i) {
    const v = this.shown, set = (n, t) => { const x = v.rows[n]; x.tabIndex = t; for (const b of x.querySelectorAll('button')) b.tabIndex = t }
    if (i !== v.now) set(v.now, -1); set(i, 0); v.now = i
  }
  /** A line that is not on the page yet gets the focus when it is; until then the last one there has it. */
  focus(i) { const v = this.shown; v.wanted = i < v.done ? null : { i, focus: true }; this.current(i = Math.min(i, v.done - 1)); const x = v.rows[i]; x.focus({ preventScroll: true }); this.settle(() => x.scrollIntoView({ block: 'nearest' })) }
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
  jump(address) { const i = this.shown.row.get(address); this.view.leave(this); this.focus(i); this.reveal(i); this.view.render() }
  /** Follows a call. The source goes along if the subprogram is in the project, and so do the other columns. */
  call(s) {
    const { view, app, tid } = this, c = this.costs, key = view.key(c, s), unit = namesake(c, s); view.leave(this)
    if (key) view.quietly(() => view.declared(tid, key))
    else if (unit && unitOf(app.doc) !== unit) { const l = Object.values(c.image.prog.docs).filter(d => unitOf(d) === unit && app.project.docs[d] !== undefined), doc = l.find(d => d.endsWith('#body')) || l[0]; if (doc) view.quietly(() => app.open(doc, null, { focus: false, length: false })) }
    view.reach(tid, key, s)
  }
  /** Puts the cursor to a place of the program in the source, for all columns; the listings stay. null: the place is not in the project, false: nobody knows where it is by now. */
  place(p) {
    const { app, view } = this, v = this.shown, doc = v.c.image.doc(p.file), tok = v.c.image.token(p.file, p.line)
    if (app.project.docs[doc] === undefined) return null
    if (!v.c.image.same(doc, app.project.docs[doc])) { toast('This package has changed since the build, so the line is not known any more.'); return false }
    view.quietly(() => app.open(doc, tok < 0 ? null : tok, { focus: false, length: false })); view.follow(); return true
  }
  source(i) {
    const { g, part } = this.shown.items[i], { view, tid } = this
    if (!g) { const key = view.key(this.shown.c, part.s); let there; if (key) view.quietly(() => { there = view.declared(tid, key) }); if (!there) return null; view.follow(); return true }
    const p = g.chain.find(p => p.line && this.shown.c.image.doc(p.file)); return p ? this.place(p) : null
  }

  // ---- in step with the source ------------------------------------------
  /** Marks what comes from the cursor's line. scroll: bring it into view; top: where the listing began before */
  follow(scroll = true, top = this.top) {
    const { app } = this, v = this.shown; if (!v) return
    const doc = app.editor.view.state.doc, line = doc.lineAt(app.editor.pos), im = v.c.image, was = this.on, on = new Set()
    if (!app.readOnly(app.doc) && im.same(app.doc, app.project.docs[app.doc])) {
      const T = im.toks?.text === app.editor.text ? im.toks.list : (im.toks = { text: app.editor.text, list: app.unitFor(app.doc)?.tree.toks || [] }).list, k = []; T.forEach((t, i) => { if (t.from >= line.from && t.from < line.to) k.push(i) })
      const lines = im.lines(app.doc, k); let g, hit; if (lines.size) v.items.forEach((x, i) => { if (x.g !== g) { g = x.g; hit = !!g && g.chain.some(p => lines.has(`${p.file}:${p.line}`)) } if (hit) on.add(i) })
    }
    for (const i of was) if (!on.has(i)) this.paint(i, false)
    for (const i of on) if (!was.has(i)) this.paint(i, true)
    this.on = on
    const rows = [...on].filter(i => v.items[i].r).length, places = [...on].filter(i => !on.has(i - 1)), b = this.head.querySelector('.marked'); this.places = places
    if (b) { b.hidden = !rows; b.textContent = `This line: ${plural(rows, 'instruction')}${places.length > 1 ? ` in ${places.length} places` : ''}`; this.steady(top) }
    // In another subprogram, on a line without instructions: to its beginning
    const key = this.view.at(this.tid)?.key, moved = this.inside !== key; if (scroll) this.inside = key
    const first = scroll && !places.length && moved ? this.begin(key) : undefined; if (first !== undefined && !v.el.contains(document.activeElement)) this.reveal(first)
    if (scroll && places.length && !v.el.contains(document.activeElement)) { const box = this.body.getBoundingClientRect(), seen = i => { if (i >= v.done) return false; const r = v.rows[i].getBoundingClientRect(); return r.bottom > box.top + HEAD && r.top < box.bottom - 10 }; if (!places.some(seen)) this.reveal(places[0]) }
  }
  paint(i, on) { const x = this.shown.rows[i]; if (!x) return; x.classList.toggle('on', on); x.setAttribute('aria-selected', String(on)) }
  reveal(i) { const v = this.shown, x = v.rows[i]; if (!x) { v.wanted = { i, focus: v.wanted?.i === i && v.wanted.focus, top: true }; return }
    this.settle(() => { const by = x.getBoundingClientRect().top - this.top - HEAD; if (Math.abs(by) >= 1) this.body.scrollTop += by })
  }
  /** Scrolls now, and again with the next pictures: lines that come into sight get their real height only then. */
  settle(to) {
    const v = this.shown, turn = this.turn = {}, again = n => requestAnimationFrame(() => { if (this.turn !== turn || this.shown !== v) return; to(); if (n) again(n - 1) }); to(); again(2)
  }
  next() { const l = this.places, v = this.shown; if (l.length) { this.focus(l.find(i => i > v.now) ?? l[0]); this.reveal(v.now) } }
  /** Where the cursor is in the listing: its line, or else the beginning of its subprogram, or the line used last */
  get cursor() { return this.places[0] ?? this.begin(this.view.at(this.tid)?.key) ?? this.shown.now }
  /** The first line of a declaration: where its code begins, or where some of it was inlined; undefined if there is none */
  begin(key) {
    const v = this.shown, d = key && v.c.of.get(key); if (!d) return undefined
    const p = v.parts.find(p => p.whole && d.code.includes(p.s)); if (p) return p.at
    const i = v.items.findIndex(x => x.g?.chain.some(p => within(d, p))); return i < 0 ? undefined : i
  }
  async copy(c, all) { try { const text = await Promise.all(all.map(s => c.image.text(s, target(this.tid).name))).then(l => l.join('\n')).catch(e => { console.warn('disassembly', e); return null }); if (text === null) return toast('The listing could not be written.', 'error'); await navigator.clipboard.writeText(text); toast('The listing is copied.') } catch { toast('The browser did not allow copying. Select the text and press Ctrl+C.', 'error') } }
}

export class Disassembly {
  /** check: starts a build */
  constructor(app, check) { this.app = app; this.check = check; this.open = false; this.off = new Set(); this.reset() }
  /** For another project: back to the source. unit: whose code is shown; visit: a subprogram outside the project that is shown instead; seen: the document the cursor was in when that was decided */
  reset() { this.unit = this.visit = this.seen = null; this.back = []; this.active = null; this.columns = new Map(); this.still = this.lost = false; if (this.open) this.close(false) }

  // ---- the switch -------------------------------------------------------
  toggle() { if (this.open) this.close(); else this.show() }
  /** key: for this declaration instead of the place of the cursor. */
  show(key) {
    const all = this.ids(), has = t => { const d = this.app.costs.get(t).of.get(key); return d && (d.code.length || d.into.length) }, tid = key && (all.includes(this.active) && has(this.active) ? this.active : this.ids(true).find(has) || all.find(has)); this.state(true); this.seen = null
    closeAll(); if (tid) this.reach(tid, key, this.app.costs.get(tid).of.get(key).code[0]); else { this.render(); this.focus() }
  }
  close(focus = true) { this.state(false); this.visit = null; fill($('asm')); this.columns.clear(); if (focus) { this.app.editor.view.focus(); this.app.editor.select(this.app.editor.pos) } }
  state(on) { this.open = on; $('asm').hidden = !on; $('editor').inert = on; $('asm-switch').setAttribute('aria-checked', String(on)) }
  /** To the line that belongs to the cursor, in the column used last */
  focus() { const c = this.columns.get(this.active) || [...this.columns.values()][0]; if (!c?.after(() => { c.follow(); const i = c.cursor; c.focus(i); c.reveal(i) })) ($('asm').querySelector('.go') || c?.body.firstChild || $('asm-switch')).focus() }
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
  /** The declaration of the project a subprogram comes from */
  key(c, s) { return [...c.of].find(([, d]) => d.code.includes(s))?.[0] }
  note(c, s) { return { name: s.name, address: s.address, decl: this.key(c, s) } }
  /** What to call a subprogram: [name, what else tells it apart]. The names of the project are as written there. */
  label(c, s, tid) {
    const key = this.key(c, s), d = c.of.get(key), w = this.app.analysis().worlds.get(tid), sym = d && w && declaration(w, key), as = sym && path(sym)
    if (!d) return [/^(main|adainit)$/.test(s.name) ? `the start code (${s.name})` : s.title, c.all.filter(x => x.title === s.title).length > 1 && s.name]
    return d.code.length > 1 || generic(sym) ? [s.title, as && `from ${as}`] : [as || s.title]
  }
  /** The unit is the one of the cursor, until a listing is left for a line of another unit: then the listing stays. */
  sync() { const { doc } = this.app; if (!this.still && doc && doc !== this.seen) { this.seen = doc; this.unit = unitOf(doc); this.visit = null } }
  /** The person has gone somewhere in the source: the listing follows, even if the cursor was there already. */
  arrive() { if (this.open && !this.still) this.seen = null }
  title() {
    const { app } = this; if (this.visit) return this.visit.title; const doc = Object.keys(app.project.docs).find(d => unitOf(d) === this.unit); if (doc) return app.unitFor(doc)?.name || this.unit
    // It has gone since the build, which has names for people.
    for (const t of this.ids()) { const c = app.costs.get(t), s = c.all.find(s => namesake(c, s) === this.unit); if (s) return s.title.split('.').slice(0, this.unit.split('.').length).join('.') }
    return this.unit
  }
  /** Shows the code of a declaration (key) or a subprogram (s) or both: within its unit if the project has it, else alone. The columns of other targets go to the same one. */
  reach(tid, key, s) {
    const c = this.app.costs.get(tid), d = c.of.get(key), w = this.app.analysis().worlds.get(tid), sym = d && w && declaration(w, key), unit = d ? unitOf(c.image.doc(d.place.file)) : namesake(c, s)
    this.off.delete(tid); this.active = tid; this.seen = this.app.doc; this.visit = unit ? null : { ...this.note(c, s), title: this.label(c, s, tid)[0] }; if (unit) this.unit = unit; this.render()
    for (const [t, col] of this.columns) col.after(() => {
      const k = t === tid ? key : sym && this.twin(t, sym)?.key, own = p => p.whole && (t === tid ? p.s === s : p.s.name === s?.name), i = col.shown.parts.find(own)?.at ?? col.begin(k)
      if (t === tid) col.focus(i ?? 0); if (t === tid || i !== undefined) col.reveal(i ?? 0)
    }, t === tid)
  }
  /** Moves the cursor without showing each step. */
  quietly(f) { this.still = true; try { f() } finally { this.still = false; this.seen = this.app.doc } }

  render() {
    if (!this.open) return
    const arrived = this.seen === null; this.sync(); const all = this.ids(); if (all.every(t => this.off.has(t))) this.off.clear()                                             // the last one that was not hidden is gone
    const { app } = this, box = $('asm'), ids = this.ids(true), late = pending(app), had = box.contains(document.activeElement)
    this.back = this.back.filter(b => { const c = app.costs.get(b.tid); return app.project.targets.includes(b.tid) && (!c?.image || same(c, b)) && (b.visit || Object.keys(app.project.docs).some(d => unitOf(d) === b.unit)) })
    if (!ids.length) { this.columns.clear(); this.lost ||= had; return keepFocus(box, () => fill(box, h('div.nothing', late.length ? late : [h('p.empty', 'The instructions are taken from the compiled program, and there is none yet.'), h('button.go', { onclick: () => this.check() }, 'Check')]))) }
    let bar = box.querySelector('.asmbar'); if (!bar) fill(box, bar = h('div.asmbar'), h('div.late'), h('div.cols'))
    for (const t of [...this.columns.keys()]) if (!ids.includes(t)) this.columns.delete(t)
    for (const t of ids) if (!this.columns.has(t)) this.columns.set(t, new Column(this, t))
    const cols = ids.map(t => this.columns.get(t)), row = box.querySelector('.cols')
    // Those that stay are not touched, or they would lose their place.
    const back = [...row.children].length !== cols.length ? cols.filter(c => c.el.isConnected).map(c => c.anchor()) : []
    for (const x of [...row.children]) if (!cols.some(c => c.el === x)) x.remove()
    cols.forEach((c, i) => { if (row.children[i] !== c.el) row.insertBefore(c.el, row.children[i] || null) }); for (const f of back) f()
    this.columns = new Map(ids.map(t => [t, this.columns.get(t)]))
    fill(box.querySelector('.late'), late); for (const c of cols) c.draw(arrived)
    if (!bar.firstChild) fill(bar, h('span.tids'), h('button.back', { title: 'To where the last call was followed', onclick: () => this.goBack() }, 'Back'), h('span.dim', { id: 'asm-name', role: 'status' }))
    const [tids, b, name] = bar.children; keepFocus(tids, () => fill(tids, this.chooser())); const text = this.visit ? `${this.visit.title}, outside your project` : this.title(); if (name.textContent !== text) name.textContent = text
    const gone = !this.back.length && document.activeElement === b
    b.disabled = !this.back.length
    const a = document.activeElement; if (gone) this.focus(); else if ((had || this.lost) && (!a || a === document.body || this.lost && a.id === 'asm-switch')) this.focus()
    this.lost = false
  }
  chooser() {
    const all = this.ids(), on = this.ids(true); if (all.length < 2) return null
    return h('div.seg', { role: 'group', 'aria-label': 'Targets side by side' }, all.map(id => h('button', { 'aria-pressed': String(on.includes(id)), disabled: on.length === 1 && on[0] === id, title: on.includes(id) ? `Hide the ${target(id).short}` : `Show the ${target(id).short}, too`, onclick: () => { if (on.includes(id)) this.off.add(id); else this.off.delete(id); this.render() } }, target(id).short)))
  }
  // ---- ways through the program -----------------------------------------
  /** Remembers the place in the listing and in the source. */
  leave(col) {
    const v = col.shown, { app } = this
    this.back.push({ tid: col.tid, ...col.mark(v.now), unit: this.unit, visit: this.visit, doc: app.doc, tok: app.place().tok, key: this.at(col.tid)?.key }); this.back = this.back.slice(-50)
  }
  goBack() {
    const b = this.back.pop(), { app } = this; if (!b) return
    const board = !app.readOnly(b.doc) && docInfo(b.doc).board, gone = board && !app.project.targets.includes(board)
    // An edit may have moved the text: then to the subprogram the cursor was in.
    if (!gone && (app.readOnly(b.doc) || app.project.docs[b.doc] !== undefined)) this.quietly(() => { app.open(b.doc, b.tok, { focus: false, length: false }); if (b.key && this.at(b.tid)?.key !== b.key) this.declared(b.tid, b.key) })
    this.seen = app.doc; this.off.delete(b.tid); this.active = b.tid; this.unit = b.unit; this.visit = b.visit; this.render(); const col = this.columns.get(b.tid); col?.after(() => { const i = Math.max(0, col.find(b)); col.focus(i); col.reveal(i) })
    for (const c of this.columns.values()) if (c !== col) c.after(() => c.reveal(c.cursor), false)
  }
  /** Puts the cursor to a subprogram of the project, if it is still there. */
  declared(tid, key) { const w = this.app.analysis().worlds.get(tid), sym = w && declaration(w, key); if (sym) this.app.goto(w.completion.get(sym) || sym, { focus: false }); return !!sym }

  /** The cursor has moved. */
  follow() {
    if (!this.open || this.still || !this.app.doc) return
    if (this.app.doc !== this.seen) return this.render()
    for (const c of this.columns.values()) c.follow()
  }
}
