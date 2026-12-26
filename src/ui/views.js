// SPDX-License-Identifier: AGPL-3.0-or-later
// Project tree, header, status bar and the lower panel.
import { h, $, fill, icon, kb, plural, keyLabel, keepFocus } from './dom.js'
import { docId, docInfo } from '../platform/project.js'
import { target, presetCrates, PROFILES } from '../platform/targets.js'
import { planned } from '../platform/alire.js'
import { crateNote } from './crates.js'
import { signature } from '../ada/model.js'
import { inline } from './code.js'
import { label, mainNames } from '../ada/refactor.js'
import { unitCase, docInfoSafe } from './app.js'
import { menu, toast } from './overlays.js'
import * as costs from './costs.js'
import { Disassembly } from './disassembly.js'

export const mark = s => { const [c, t] = s.kind === 'package' ? ['pkg', s.generic ? 'G' : 'P'] : s.kind === 'subprogram' ? ['sub', s.entry ? 'e' : s.function ? 'ƒ' : 'p'] : s.kind === 'type' ? ['type', 'T'] : s.kind === 'task' ? ['task', 't'] : s.kind === 'protected' ? ['task', 'o'] : s.kind === 'object' ? ['obj', s.constant ? 'c' : 'v'] : ['obj', '·']; return h('span.mark.' + c, { title: s.kind === 'subprogram' ? (s.function ? 'function' : 'procedure') : s.kind === 'object' ? (s.constant ? 'constant' : 'variable') : s.kind, 'aria-hidden': 'true' }, t) }

// ---- tree --------------------------------------------------------------------
export class Tree {
  constructor(el, app, act) {
    this.el = el; this.app = app; this.act = act; this.open = new Set(); this.focusKey = null
    el.addEventListener('keydown', e => this.key(e))
    el.addEventListener('focusin', e => { const r = e.target.closest('[data-key]'); if (r) this.focusKey = r.dataset.key })
  }
  reset() { this.open = new Set(['p:' + this.app.project.name]); }
  /** Packages of the project as { name, spec, body, kids }. */
  packages() {
    const m = new Map(), app = this.app, main = app.mainDoc()
    for (const id of Object.keys(app.project.docs)) { const i = docInfo(id); if (id === main || (i.board && i.board !== app.board)) continue; const p = m.get(i.name) || m.set(i.name, { name: i.name, kids: [] }).get(i.name); p[i.part] = id }
    const top = []; for (const p of [...m.values()].sort((a, b) => a.name.localeCompare(b.name))) { const up = m.get(p.name.split('.').slice(0, -1).join('.')); (up ? up.kids : top).push(p) }
    return top
  }
  symbols(p) {
    const app = this.app, an = app.analysis(), w = app.worlds()[0], out = [], take = (id, only) => { for (const s of an.units.get(id)?.main?.members?.all || []) { if (!/package|subprogram|type|object|task|protected|exception/.test(s.kind) || (only && w.canonical(s) !== s)) continue; if (s.kind === 'type' && out.some(x => x.s.lower === s.lower && x.s.kind === 'type')) continue; out.push({ s, only }) } }
    if (p.spec) take(p.spec, false); if (p.body) take(p.body, true); return out
  }
  row(key, level, { open, kids, cls = '', onclick, cells, title, more }) {
    return h('div.row', { role: 'treeitem', 'data-key': key, 'aria-level': level, 'aria-expanded': kids ? String(open) : null, 'aria-selected': cls.includes('here') ? 'true' : 'false', tabindex: '-1', style: `--l:${level}`, class: cls, title, onclick: e => { if (e.target.closest('.twist')) this.toggle(key); else if (!e.target.closest('.more')) onclick?.() }, oncontextmenu: more && (e => { e.preventDefault(); more(e.currentTarget) }) },
      h('span.twist', kids && icon('chevron', 14)), cells, more && h('button.more.quiet', { tabindex: '-1', 'aria-label': 'Actions', onclick: e => more(e.currentTarget) }, icon('dots', 16)))
  }
  toggle(key) { this.open.has(key) ? this.open.delete(key) : this.open.add(key); this.render() }
  render() {
    const app = this.app; if (!app.project) return
    const an = app.analysis(), at = document.activeElement, variant = at?.closest?.('.variants') && this.el.contains(at) ? at.textContent : null, had = this.el.contains(at) && variant === null, rows = [], ch = new Map(app.changes().map(c => [docInfo(c.id).name, c.state])), here = docInfoSafe(app.doc), where = app.where?.() || ''
    this.actions = new Map()
    const count = ids => { let e = 0, w = 0; for (const id of ids) for (const p of app.problemsOf(id)) p.severity === 'error' ? e++ : w++; return e ? h('span.count.err', { title: plural(e, 'error') }, e) : w ? h('span.count', { title: plural(w, 'warning') }, w) : null }
    const dot = n => ch.has(n) && h('span.dot', { title: ch.get(n) === 'new' ? 'New since the last commit' : 'Changed since the last commit' })
    const main = app.mainDoc()
    if (main) { const u = an.units.get(main), i = docInfo(main); rows.push(this.row('main', 1, { cls: 'top' + (app.doc === main ? ' here' : ''), onclick: () => app.open(main), title: 'The one procedure outside a package', cells: [h('span.mark.sub', { 'aria-hidden': 'true' }, 'p'), h('span.name', u?.name || unitCase(i.name)), h('span.tag', 'starts here'), dot(i.name), count([main])], more: a => menu(a, this.act.main(main)) })); this.actions.set('main', () => this.act.main(main)) }
    else rows.push(h('button.link.add', { onclick: () => this.act.addMain() }, icon('plus', 14), `Add procedure ${mainNames(app.project).join(' or ')}`))
    const pack = (p, l) => {
      const key = 'p:' + p.name, id = p.spec || p.body, u = an.units.get(id), board = p.name === 'board', open = this.open.has(key), full = u?.name || unitCase(p.name)
      const ids = board ? app.project.targets.flatMap(t => [docId('board', 'spec', t), docId('board', 'body', t)]) : [p.spec, p.body]
      rows.push(this.row(key, l, { open, kids: true, cls: 'top' + (here?.name === p.name ? ' here' : ''), onclick: () => { app.open(p.body && !p.spec ? p.body : p.spec); if (!this.open.has(key)) this.toggle(key) }, cells: [h('span.mark.pkg', { 'aria-hidden': 'true' }, 'P'), h('span.name', full.split('.').pop()), board && h('span.tag', 'per target'), dot(p.name), count(ids)], more: a => menu(a, this.act.pack(p, full)) }))
      this.actions.set(key, () => this.act.pack(p, full))
      if (open && board && app.project.targets.length > 1) rows.push(h('div.variants', { role: 'group', 'aria-label': 'Board variant', style: `--l:${l + 1}` }, app.project.targets.map(t => h('button', { 'aria-pressed': String(app.board === t), onclick: () => { app.board = t; const i = docInfoSafe(app.doc); i?.board ? app.open(docId('board', i.part, t)) : this.render() } }, target(t).short, (an.problems.get(docId('board', 'spec', t)) || an.problems.get(docId('board', 'body', t)))?.some(x => x.severity === 'error') && h('span.count.err', '!')))))
      if (open) for (const { s, only } of this.symbols(p)) { const k = `s:${p.name}:${s.name}:${s.tok}${only ? 'b' : ''}`; rows.push(this.row(k, l + 1, { cls: (only ? 'inner' : '') + (here?.name === p.name && where === `${full}.${s.name}` ? ' here' : ''), title: signature(s) + (only ? '\nVisible in the body only' : ''), onclick: () => app.goto(s.kind === 'subprogram' ? app.bodyOf(s) || s : s), cells: [mark(s), h('span.name', s.name)], more: a => menu(a, this.act.symbol(s)) })); this.actions.set(k, () => this.act.symbol(s)) }
      p.kids.forEach(k => pack(k, l + 1))
    }
    this.packages().forEach(p => pack(p, 1))
    fill(this.el, rows)
    const all = [...this.el.querySelectorAll('[role=treeitem]')], f = all.find(r => r.dataset.key === this.focusKey) || all.find(r => r.classList.contains('here')) || all[0]
    if (f) { f.tabIndex = 0; if (had) f.focus({ preventScroll: true }) }
    app.session?.tree(this.el)
    if (variant !== null) [...this.el.querySelectorAll('.variants button')].find(b => b.textContent === variant)?.focus({ preventScroll: true })
  }
  key(e) {
    if (e.target.closest('.variants') || e.target.matches('.more')) return
    const l = [...this.el.querySelectorAll('[role=treeitem]')], i = l.indexOf(document.activeElement), r = l[i]; if (!r) return
    const to = x => { if (x) { r.tabIndex = -1; x.tabIndex = 0; x.focus() } }, lev = x => +x.getAttribute('aria-level')
    switch (e.key) {
      case 'ArrowDown': to(l[i + 1]); break
      case 'ArrowUp': to(l[i - 1]); break
      case 'Home': to(l[0]); break
      case 'End': to(l.at(-1)); break
      case 'ArrowRight': r.getAttribute('aria-expanded') === 'false' ? this.toggle(r.dataset.key) : to(l[i + 1]); break
      case 'ArrowLeft': r.getAttribute('aria-expanded') === 'true' ? this.toggle(r.dataset.key) : to(l.slice(0, i).reverse().find(x => lev(x) < lev(r))); break
      case 'Enter': case ' ': r.click(); break
      case 'ContextMenu': case 'F10': if (e.key === 'F10' && !e.shiftKey) return; { const a = this.actions.get(r.dataset.key); if (a) menu(r, a()) } break
      case 'F2': case 'Delete': case 'F6': case 'F12': {
        const names = e.key === 'F2' ? ['Rename'] : e.key === 'Delete' ? ['Delete'] : e.key === 'F6' ? ['Move to package'] : e.shiftKey ? ['Find references'] : ['Go to declaration', 'Open'], it = this.actions.get(r.dataset.key)?.().find(x => !x.disabled && names.some(n => x.label?.startsWith(n)))
        if (it) it.run(); else toast(`${names[0]} is not available for ${r.querySelector('.name')?.textContent || 'this entry'}.`); break }
      default: return
    }
    e.preventDefault(); e.stopPropagation()
  }
}
export function crates(el, app, act) {
  const an = app.analysis(), preset = new Set(presetCrates(app.project.targets, app.project.profile)), list = [...app.project.crates, ...planned(app.project).map(r => r.name), ...preset].filter((x, i, a) => a.indexOf(x) === i)
  keepFocus(el, () => fill(el, list.map(n => { const c = app.library.crates.find(x => x.name === n), used = c && [...an.units.values()].some(u => u.withs.some(w => Object.keys(c.specs).some(f => f.replace(/\.ads$/, '').replace(/-/g, '.') === w.name.toLowerCase())))
    return h('div.crate', h('button.link', { onclick: e => act.crate(e.currentTarget, n, c, preset.has(n)), title: c?.description || '' }, n), (x => x && h(x.bad ? 'span.bad' : 'span.dim', x.text))(crateNote(app, n)) || h('span.dim', preset.has(n) ? (used ? 'preset' : 'preset, unused') : used || !c ? '' : 'unused')) })))
}

// ---- header and status --------------------------------------------------------
export function header(app) {
  const p = app.project, t = p.targets.map(target)
  fill($('targets'), h('span.what', 'Targets'), h('span.list', t.map((x, i) => h('span.t', x.short, i < t.length - 1 && ','))), h('span.sum', t.length > 1 ? `${t.length} targets` : t[0].short), icon('down', 14)); $('targets').setAttribute('aria-label', `Targets: ${t.map(x => x.name).join(', ')}`)
  fill($('runtime'), h('span.what', 'Runtime'), h('span.list', p.profile), icon('down', 14)); $('runtime').setAttribute('aria-label', `Runtime: ${p.profile}`)
  $('project-name').textContent = p.name; $('runtime').title = PROFILES.find(x => x.id === p.profile).note
}
export function editorHead(app, act) {
  const id = app.doc, i = docInfoSafe(id), ro = app.readOnly(id), u = app.unitFor(id)
  const unit = u?.name || (i ? unitCase(i.name) : ''), rest = app.where().slice(unit.length + 1)
  keepFocus($('edhead'), () => { fill($('crumb'), ro ? [h('span.dim', u?.crate), h('span.sep', '/')] : null, h('button.link', { onclick: act.outline, title: `Symbols of ${unit} (${keyLabel('Mod+Shift+O')})` }, unit), rest && [h('span.sep', '.'), h('span', rest)], ro && h('span.tag', 'read only'))
  const other = i && docId(i.name, i.part === 'spec' ? 'body' : 'spec', i.board), has = other && app.project.docs[other] !== undefined, need = i?.part === 'spec' && !has && (app.analysis().problems.get(id) || []).some(p => p.code === 'no-body')
  const seg = $('part'); seg.hidden = ro || app.isMain(id)
  if (!seg.hidden) fill(seg, ['spec', 'body'].map(x => h('button', { 'aria-pressed': String(i.part === x), disabled: i.part !== x && !has && !need, title: i.part !== x ? (has ? `Switch (${keyLabel('Mod+F12')})` : need ? 'Create the missing body' : 'This package needs no body') : '', onclick: () => i.part !== x && app.otherPart() }, x === 'spec' ? 'Spec' : need && !has ? 'Create body' : 'Body')))
  const v = $('variant'); v.hidden = !i?.board
  if (i?.board) fill(v, app.project.targets.map(t => h('button', { 'aria-pressed': String(t === i.board), onclick: () => app.open(docId('board', i.part, t)) }, target(t).short)))
  $('back').disabled = app.navAt <= 0; $('fwd').disabled = app.navAt >= app.nav.length - 1 })
}
export function status(app) {
  const l = app.allProblems(), e = l.filter(p => p.severity === 'error').length, w = l.length - e, n = app.changeText(), s = app.storage
  fill($('st-problems'), e ? h('b.err', plural(e, 'error')) : 'No errors', w ? `, ${plural(w, 'warning')}` : '')
  $('st-layout').textContent = app.paused ? 'Layout waits for a syntax error' : `Laid out for ${app.editor.width} columns`
  fill($('st-storage'), icon(s.kind === 'git' ? 'branch' : 'folder', 15), s.kind === 'git' ? `${s.repo.replace(/^https:\/\//, '')} (${s.branch})` : s.kind === 'disk' ? s.folder + (app.away ? ', not connected' : '') : 'Not stored yet', n ? h('b', `${n} changed`) : h('span.dim', s.kind === 'browser' ? '' : 'up to date'))
  $('st-saved').textContent = app.apart ? 'Not saved: another tab changed the draft' : app.saved === false ? 'This browser blocks saving' : 'Draft kept in this browser'
  $('commit').textContent = s.kind === 'git' ? 'Commit' : s.kind === 'disk' ? (app.away ? 'Reconnect' : 'Save') : 'Store'; const off = !n && s.kind !== 'browser' && !app.away; if (off && document.activeElement === $('commit')) $('st-storage').focus()
  $('commit').disabled = off; $('commit').hidden = !!app.session?.guest; $('session').hidden = !app.session; app.session?.status()
}

// ---- panel -------------------------------------------------------------------
export class Panel {
  constructor(app, act) { this.app = app; this.act = act; this.tab = 'problems'; this.log = []; this.only = null; this.asm = new Disassembly(app, this) }
  show(tab, open = true) { this.tab = tab; if (open) document.body.classList.add('panel-open'); this.render() }
  render() { keepFocus($('panel'), () => this.draw(), $('panel-body')) }
  draw() {
    const app = this.app; if (!app.project) return
    const n = app.allProblems().length, tabs = [['problems', 'Problems', n || ''], ['build', 'Build', ''], ['monitor', 'Monitor', ''], (costs.available(app) || this.tab === 'costs') && ['costs', 'Costs', ''], (costs.available(app) || this.tab === 'disassembly') && ['disassembly', 'Disassembly', ''], app.refs && ['refs', 'References', app.refs.list.length]].filter(Boolean)
    if (this.tab === 'refs' && !app.refs) this.tab = 'problems'
    fill($('tabs'), tabs.map(([id, t, c]) => h('button', { role: 'tab', id: 'tab-' + id, 'aria-selected': String(this.tab === id), 'aria-controls': 'panel-body', tabindex: this.tab === id ? '0' : '-1', onclick: () => this.show(id), onkeydown: e => { const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0; if (d) { const i = (tabs.findIndex(x => x[0] === id) + d + tabs.length) % tabs.length; this.show(tabs[i][0]); $('tab-' + tabs[i][0]).focus() } } }, t, c !== '' && h('span.count', c))))
    const b = $('panel-body'), y = b.scrollTop; b.setAttribute('aria-labelledby', 'tab-' + this.tab)
    fill(b, this[this.tab]()); if (this.tab !== 'monitor') b.scrollTop = y; else this.bottom()
  }
  problems() {
    const app = this.app, l = app.allProblems(); if (!l.length) return h('p.empty', `No problems on ${app.project.targets.map(t => target(t).short).join(', ')}.`)
    return h('ul.list', l.map((p, i) => h('li', h('button.item', { onclick: () => app.open(p.doc, null, { pos: p.from }) }, h('span.sev.' + p.severity, { title: p.severity }, p.severity === 'error' ? '×' : '!'), h('span.grow', app.problemText(p)), h('span.dim', p.code === 'no-board' ? 'Board' : p.code === 'crate-target' ? 'Crates' : label(p.doc))), this.act.fixes(p).slice(0, 2).map(f => h('button.fix', { 'data-i': i, onclick: () => app.apply(f.run()) }, f.title)), (why => why && h('button.fix', { 'aria-label': `Why: ${app.problemText(p)}`, onclick: why }, 'Why'))(this.act.whyNot(p)))))
  }
  refs() {
    const r = this.app.refs, by = new Map(); for (const o of r.list) (by.get(o.doc) || by.set(o.doc, []).get(o.doc)).push(o)
    return [h('p.refhead', inline(r.sig, { names: r.sigNames })), [...by].map(([doc, l]) => h('section', h('h3', label(doc)), h('ul.list', l.map(o => h('li', h('button.item', { onclick: () => { if (this.app.project.docs[doc] !== undefined) this.app.open(doc, o.tok) } }, h('span.grow', inline(o.text, o)), h('span.dim', o.decl ? 'declaration' : `${o.write ? 'writes, ' : ''}in ${o.where.split('.').slice(-1)[0]}`)))))))]
  }
  build() {
    const app = this.app; if (!app.builds.size) return h('p.empty', 'Check compiles for every selected target. Upload also writes the program to the connected boards.')
    return [app.stale && h('p.note', 'The source has changed since this build.'), h('div.builds', app.project.targets.map(id => { const b = app.builds.get(id), t = target(id); if (!b) return null
      return h('div.build', { class: b.state + (b.sim ? ' sim' : '') }, h('div.line', h('b', t.name), h('span.dim', b.step), b.state === 'wait' && t.link.hold && h('span.dim.fine', `${t.link.hold}.`), h('span.does', b.save && h('button', { onclick: b.save.run }, icon('save', 16), b.save.label), b.action && h('button', { onclick: b.action.run }, /^(Connect|.* is ready)/.test(b.action.label) && icon('usb', 16), b.action.label))),
        b.state === 'run' && h('progress', { max: 1, value: b.at, 'aria-label': `${t.name}: ${b.step}` }),
        b.detail && h('p.dim.fine.detail', b.detail), costs.overfull(app, id) && h('p.note', costs.overfull(app, id)),
        b.flash && h('dl', this.meter('Flash', b.flash, t.flash), this.meter('RAM', b.ram, t.ram), h('div', h('dt', 'Runtime'), h('dd', b.runtime || t.runtimes[app.project.profile] || '')))) })), h('p.dim.fine', [...app.builds.values()].some(b => !b.sim) && 'GNAT compiles your source in this browser. Images are real, and so are uploads. Blink and Two Tasks run on a real Pico, Blink also on a real Uno; the rest is so far tried in emulators only. ', [...app.builds.values()].some(b => b.sim) && 'What is marked as simulated never reaches a board.')]
  }
  costs() { return costs.list(this.app, this) }
  disassembly() { return this.asm.draw() }
  meter(n, v, max) { return h('div', h('dt', n), h('dd', `${kb(v)} of ${kb(max)}`, h('span.meter', { 'aria-hidden': 'true' }, h('i', { style: `width:${Math.max(1, Math.min(100, v / max * 100))}%` })))) }
  monitor() {
    const app = this.app, live = app.live || new Map()
    const B = this.act.boards, on = [...new Set([...live.keys(), ...B.links.keys(), ...this.log.map(r => r.tid)])], real = B.links.size > 0
    const written = [...app.builds].filter(([id, b]) => b.real && id !== 'uno' && !B.links.has(id)).map(([id]) => h('p.note', `The ${target(id).short} runs your program. Over its own USB port the IDE cannot read yet what it reports.${id === 'pico' ? ' Connect a USB-serial adapter for that.' : ''}`))
    if (this.only && !on.includes(this.only)) this.only = null
    if (!on.length) return [B.view(), written.length ? written : h('p.empty', 'Upload the program to see what the boards report, or connect a board that already runs it.')]
    const silent = [...live].filter(([, f]) => !f.reports), rows = this.log.filter(r => !this.only || r.tid === this.only)
    return [B.view(), h('div.monbar', h('div.seg', { role: 'group', 'aria-label': 'Board' }, h('button', { 'aria-pressed': String(!this.only), onclick: () => { this.only = null; this.render() } }, 'All boards'), on.map(id => h('button', { 'aria-pressed': String(this.only === id), onclick: () => { this.only = id; this.render() } }, target(id).short))), h('button', { onclick: () => { app.hold = !app.hold; this.render() } }, app.hold ? 'Resume' : 'Pause'), h('button', { onclick: () => { this.log = []; this.render() } }, 'Clear'), real && h('label.fine', 'Show as ', h('select', { id: 'show-as', onchange: e => B.setMode(e.target.value) }, [['events', 'Events'], ['text', 'Text'], ['hex', 'Bytes']].map(([v, t]) => h('option', { value: v, selected: B.mode === v }, t)))),
      h('span.dim.fine', `${live.size ? `${[...live.keys()].map(t => target(t).short).join(', ')}: simulated readings. ` : ''}${real ? 'Readings stay in this browser. ' : ''}Event names come from your source.`)),
      written, silent.map(([id]) => h('p.note', `${target(id).short}: this program reports no events.`)),
      h('table.log', { id: 'log' }, h('thead', h('tr', ['Time', 'Board', 'Event', 'Value'].map(x => h('th', { scope: 'col' }, x)))), h('tbody', rows.map(r => this.logRow(r))))]
  }
  logRow(r) {
    const name = s => `${s.unit.name}.${s.name}`
    return h('tr', h('td', r.time.toFixed(1) + ' s'), h('td', target(r.tid).short, r.sim && h('span.dim', ' (simulated)')), r.text !== undefined ? h('td', { colSpan: 2, class: r.bytes ? 'dim' : 'said' }, r.text) :
      [h('td', r.level && h('span.level', r.level), r.syms?.length ? r.syms.map((s, i) => [i > 0 && ' or ', h('button.link', { onclick: () => s.unit.crate ? this.app.goto(s) : this.act.event(name(s), r.tid) }, name(s))]) : r.name), h('td', String(r.value ?? ''))])
  }
  push(...l) {
    this.log.push(...l); if (this.log.length > 300) this.log.splice(0, this.log.length - 300)
    if (this.tab !== 'monitor' || this.app.hold) return
    const t = $('log')?.tBodies[0]; if (!t) return this.render()
    const b = $('panel-body'), end = b.scrollHeight - b.scrollTop - b.clientHeight < 40; t.append(...l.filter(r => !this.only || this.only === r.tid).slice(-300).map(r => this.logRow(r))); while (t.rows.length > 300) t.rows[0].remove(); if (end) this.bottom()
  }
  bottom() { const b = $('panel-body'); b.scrollTop = b.scrollHeight }
}
