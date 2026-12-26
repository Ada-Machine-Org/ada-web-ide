// SPDX-License-Identifier: AGPL-3.0-or-later
// Shared sessions in the page: dialogs, the list of people, and the project of the app as the desk of a session (src/session/session.js).
// While a session runs it is app.session, and the app asks it before it edits, saves or undoes.
import { h, $, fill, icon, plural, keepFocus } from './dom.js'
import { dialog, toast, popover, closeAll, recheck, offline } from './overlays.js'
import { setOthers, takeEdited } from './others.js'
import { reflow } from './editor.js'
import { STORE, docInfoSafe, unitCase } from './app.js'
import { Transaction } from '../../vendor/codemirror.js'
import { formatEdits, format } from '../ada/format.js'
import { whereIs } from '../ada/model.js'
import { label } from '../ada/refactor.js'
import { docInfo } from '../platform/project.js'
import { target, PROFILES, TARGETS } from '../platform/targets.js'
import { load } from '../core/ada.js'
import { planned, samePlan } from '../platform/alire.js'
import { Session, changed, MAX_GUESTS } from '../session/session.js'
import { invite, answer, supported, LinkError } from '../session/link.js'

const CONNECT = 25000, NETWORK = 'Both have to be in the same network, such as the same Wi-Fi. Guest networks and some company networks keep their devices apart.'
const WHY = { host: 'The host has ended the session.', removed: 'The host has removed you from the session.', lost: 'The connection to the host is lost.' }
const field = (id, label, value = '', more = {}) => { const i = h('input', { id, type: 'text', autocomplete: 'off', spellcheck: 'false', ...more }); i.value = value; return [i, h('label.field', h('span', label), i)] }
const copyRow = (id, label, value) => { const [i, f] = field(id, label, value, { readonly: true }); i.addEventListener('focus', () => i.select()); return [f, h('button', { type: 'button', id: id + '-copy', onclick: async () => { try { await navigator.clipboard.writeText(value); toast('Copied.') } catch { i.focus(); toast('Press Ctrl+C to copy.') } } }, 'Copy')] }
const patient = (promise, ms, message) => { let t; return Promise.race([promise, new Promise((_, no) => { t = setTimeout(() => no(new LinkError(message)), ms) })]).finally(() => clearTimeout(t)) }
const module = async () => { try { return await load('session') } catch (e) { console.warn(e); throw new LinkError('The part of the page for shared sessions could not be loaded. Check the connection and try again.') } }
const possible = () => { if (supported()) return true; toast(isSecureContext ? 'This browser cannot connect to other browsers directly.' : `Shared sessions need a secure connection. Open https://${location.host}${location.pathname} instead.`, 'error'); return false }
/** The host's project as it was when a session started, until the person has decided about it */
const BEFORE = `${STORE}/before-session`
let myName = ''                                  // only until the page is closed

export class Shared {
  constructor(app) { this.app = app; this.s = null; this.applying = false; this.moves = new Map(); app.on(what => this.heard(what)) }
  get guest() { return this.s?.guest ?? false }
  get over() { return this.s?.over ?? false }
  /** The source can only be looked at. */
  get frozen() { return !!this.s && (this.over || !this.s.mayEdit) }

  // ---- what the app asks ------------------------------------------------------
  /** Is this up to somebody else? Then say so. */
  refuses(what, plan) {
    if (!this.guest) return false
    if (what === 'edit' && plan?.next?.crates && (String(plan.next.crates) !== String(this.app.project.crates) || (plan.next.lock !== undefined && !samePlan(planned(plan.next), planned(this.app.project))))) what = 'settings'
    const why = what === 'edit' ? this.over ? 'The session has ended. Keep a copy of the project to go on.' : !this.s.mayEdit && 'You may only read in this session. The host can change that.'
      : { settings: 'Only the host changes targets, runtime and crates.', store: 'Only the host saves and commits. After the session you can keep a copy.', upload: 'Only the host uploads. Press Check to compile here.', open: 'Leave the shared session first.' }[what]
    if (why) toast(why, 'error'); return !!why
  }
  edited(id) { if (!this.applying && !this.over) this.s?.touched(id) }
  cursor() { if (!this.over) this.s?.at() }
  undo(redo) {
    if (this.refuses('edit')) return
    // What is not shared is only in the history of the editor.
    this.s.flush(); const ed = this.app.editor; if (this.s.holds(this.app.doc)) return void ((redo ? ed.redo() : ed.undo()) || toast(redo ? 'Nothing of yours to redo.' : 'Nothing of yours to undo.'))
    if (!this.s.undo(redo)) toast(redo ? 'Nothing of yours to redo.' : 'Nothing of yours to undo.')
  }
  /** Packages came, went or changed together. renamed: old id -> new id */
  project(renamed, undo = true) { if (!this.applying && this.s && !this.over) this.s.project({ renamed: renamed || new Map(), undo }) }
  heard(what) {
    if (what === 'saved' && this.app.saved === false && this.copied) { this.uncopy(); this.app.save() }      // the draft needs the room
    if (what === 'load' && !this.applying && this.ready) this.forget()
    if (this.app.session !== this) return
    if (what === 'saved' && this.copied) this.copy()       // another tab of this browser may have dropped it
    if (what === 'project' && !this.guest) this.project(null, false)
    if (what === 'doc') this.draw()
    if (what === 'load' && !this.applying) { const had = this.s && !this.over; this.close(); if (had) toast('The shared session has ended, because another project was opened.') }
  }
  close() { const s = this.s; if (this.app.session === this) this.app.session = null; this.s = null; this.invitation?.withdraw(); this.invitation = null; s?.release(); this.app.emit('width') }

  // ---- the desk of the session: the project in the app ---------------------------
  desk() {
    const app = this.app
    return {
      docs: () => app.project.docs, settings: () => ({ name: app.project.name, targets: [...app.project.targets], profile: app.project.profile, crates: [...app.project.crates], lock: planned(app.project), ci: { ...app.project.ci } }),
      busy: () => app.editor.view.composing, cursor: () => { if (!app.doc || app.readOnly(app.doc)) return null; const r = app.editor.view.state.selection.main; return { doc: app.doc, anchor: r.anchor, head: r.head } },
      near: name => name === app.doc ? takeEdited(app.editor.view.state) : null,
      focus: (name, pos) => app.open(name, null, { pos, history: false }), change: c => this.change(c),
    }
  }
  /** Changes of others: the source view moves its cursor along, and typing goes on. */
  change(c) {
    const app = this.app, ed = app.editor, open = app.doc, mine = c.docs.find(d => d.was !== null && d.was === open), structure = c.gone.length > 0 || c.settings || c.docs.some(d => d.was !== d.name); this.applying = true
    try {
      app.project.docs = changed(app.project.docs, c); for (const d of c.docs) if (d.was !== open) { app.states.delete(d.was); app.states.delete(d.name) }
      if (mine) {
        if (mine.name !== open) { app.doc = ed.doc = mine.name; app.states.delete(open); app.nav = app.nav.map(p => p.doc === open ? { ...p, doc: mine.name } : p) }
        if (mine.edits.length) ed.view.dispatch({ changes: mine.edits, annotations: [Transaction.addToHistory.of(false), reflow.of(true)] }); this.lay()
      } else if (c.gone.includes(open)) { app.states.delete(open); app.doc = ed.doc = null }
      if (c.settings) this.settings(c.settings)
      app.dirty = true; app.stale = true
      if (!app.doc) { app.open(app.mainDoc() || Object.keys(app.project.docs)[0], null, { focus: false, history: false }); toast('The package you were looking at was deleted.') }
      recheck(); app.save(); if (structure) app.emit('project'); clearTimeout(app.pending); app.pending = setTimeout(() => app.refresh(), 160)
    } finally { this.applying = false }
  }
  /** Lay the text out again, but not the line in which somebody is typing here. */
  lay() {
    const ed = this.app.editor, st = ed.view.state, pos = ed.pos; let l = formatEdits(ed.text, ed.width, pos); ed.app.onLayout?.(l !== null)
    if (l && ed.dirtyAt >= 0) { const { from, to } = st.doc.lineAt(pos); l = l.filter(e => e.to < from || e.from > to) }
    if (l?.length) ed.view.dispatch({ changes: l, annotations: [Transaction.addToHistory.of(false), reflow.of(true)] })
  }
  /** The host's plan of crates from Alire: addresses in it lead to GitHub or gitlab.com, or are left out. The guest loads the sources from there, after a click. */
  trusted(lock) { return this.reader?.call('lock', JSON.stringify({ crates: lock || [] })) ?? [] }
  /** Settings from the host, as far as this version of the page knows them */
  known(s) { const t = s.targets.filter(target); return { name: s.name, targets: t.length ? t : [TARGETS[0].id], profile: PROFILES.some(p => p.id === s.profile) ? s.profile : PROFILES[0].id, crates: [...s.crates], lock: { crates: this.guest ? this.trusted(s.lock) : s.lock || [] }, ci: { ...s.ci } } }
  settings(s) {
    const app = this.app, was = app.project.profile, { crates, lock, ...rest } = this.known(s), p = Object.assign(app.project, rest)
    if (app.doc) app.setCrates(crates, lock); else Object.assign(p, { crates, lock })      // a crate that is gone is not shown any longer
    if (this.guest || p.profile !== was) app.wanted = p.profile; if (!p.targets.includes(app.board)) app.board = p.targets[0]
  }
  /** Make the source view editable or not, as things are now. */
  again() { const app = this.app, id = app.doc, pos = app.editor.pos; if (!id) return; app.states.clear(); app.doc = null; app.editor.doc = null; app.open(id, null, { pos, focus: false, history: false }) }

  // ---- people --------------------------------------------------------------------
  told(what, d) {
    if (what === 'ask') this.ask(d)
    if (what === 'gone') { this.asked?.dlg && this.asked.d === d && this.asked.dlg.close(); toast(`${d.name} is gone.`) }
    if (what === 'left') toast(`${d.name} has left the session.`)
    if (what === 'shaky' && d.shaky) toast(d.name ? `The connection to ${d.name} is interrupted.` : 'The connection to the host is interrupted.', 'error')
    if (what === 'problem') toast(d, 'error')
    if (what === 'held') toast(`${label(d.name)} is not shared now: ${d.why}. What others change in it does not arrive here until this is corrected.`, 'error')
    if (what === 'freed') toast(`${label(d.name)} is shared again.`)
    if (what === 'dropped') toast(`Somebody else deleted or replaced ${label(d.name)}. What you had not shared of it is gone.`, 'error')
    if (what === 'people' && d?.changed) { this.again(); toast(this.s.mayEdit ? 'You may edit now.' : 'You may only read now.') }
    if (what === 'ended') { this.again(); this.over && this.ended(WHY[d]) }
    if (/people|at|ended|left|held|freed|dropped/.test(what)) { cancelAnimationFrame(this.frame); this.frame = requestAnimationFrame(() => this.draw()) }
  }
  where(c) { const u = this.app.analysis().units.get(c.doc); let w = ''; try { w = u && whereIs(u, c.head) } catch { /* broken text */ } const i = docInfoSafe(c.doc); return (w || u?.name || unitCase(i.name)) + (i.board ? ` (${target(i.board)?.short || i.board})` : '') }
  draw() {
    const app = this.app; if (app.session !== this || !this.s) return
    const seen = this.over ? [] : this.s.cursors().map(c => ({ ...c, colour: this.s.people.find(p => p.who === c.who).colour }))
    for (const c of seen) { const key = `${c.doc}:${c.anchor}:${c.head}`, m = this.moves.get(c.who); c.moved = m && m.key === key ? m.n : (m?.n || 0) + 1; this.moves.set(c.who, { key, n: c.moved }) }
    this.seen = seen; if (app.doc) app.editor.view.dispatch({ effects: setOthers.of(seen.filter(c => c.doc === app.doc)) })
    this.status(); this.tree($('tree')); if (this.pop?.isConnected) keepFocus(this.pop, () => fill(this.pop, this.list()))
  }
  /** Who is where, on the rows of the package list */
  tree(el) {
    el.querySelectorAll('.here-too').forEach(x => x.remove()); if (!this.seen?.length || this.over) return
    const rows = [...el.querySelectorAll('[role=treeitem]')], by = new Map()
    for (const c of this.seen) {
      const i = docInfo(c.doc), [unit, sub] = [i.name, this.where(c).replace(/ \(.*\)$/, '').slice(i.name.length + 1).split('.')[0].toLowerCase()], keys = c.doc === this.app.mainDoc() ? ['main'] : [sub && `s:${unit}:${sub}:`, `p:${unit}`].filter(Boolean)
      const row = keys.map(k => rows.find(r => k.endsWith(':') ? r.dataset.key.toLowerCase().startsWith(k) : r.dataset.key === k)).find(Boolean); if (row) (by.get(row) || by.set(row, []).get(row)).push(c)
    }
    for (const [row, l] of by) row.querySelector('.name').after(h('span.here-too', { title: `${l.map(c => c.name).join(', ')} ${l.length > 1 ? 'are' : 'is'} here` }, l.map(c => h(`i.p${c.colour}`, [...c.name][0]))))
  }
  status() {
    const n = this.s ? this.s.people.length - 1 : 0, b = $('session'), held = this.held(); fill(b, icon('people', 15), this.over ? 'Session ended' : held.length ? `${held.length > 1 ? `${held.length} packages` : held[0]} not shared` : n ? `Shared with ${n}` : 'Shared, nobody here'); b.classList.toggle('live', !this.over)
    if (!this.guest) return
    fill($('st-storage'), icon('people', 15), this.over ? 'The session has ended' : 'The host saves this project'); $('st-saved').textContent = 'Not kept in this browser'
  }
  /** Packages whose text cannot be shared at the moment */
  held() { return this.s ? Object.keys(this.app.project.docs).filter(d => this.s.holds(d)).map(label) : [] }
  list() {
    const s = this.s, at = new Map((this.seen || []).map(c => [c.who, c]))
    return [h('h2', 'Shared session'), h('ul.people', s.people.map(p => { const c = at.get(p.who), me = p.who === s.me
      return h('li', h(`i.p${p.colour}`, [...p.name][0]), h('span.who', h('b', p.name), h('small', [me ? 'you' : p.who === 1 ? 'host' : null, !p.edit && 'reads only'].filter(Boolean).join(', '), c && h('button.link', { onclick: () => { closeAll(); this.app.open(c.doc, null, { pos: c.head }) } }, this.where(c)))),
        !s.guest && !me && [h('select', { 'aria-label': `What ${p.name} may do`, onchange: e => s.allow(p.who, e.target.value === 'edit') }, h('option', { value: 'edit', selected: p.edit }, 'may edit'), h('option', { value: 'read', selected: !p.edit }, 'may read')), h('button', { onclick: () => s.remove(p.who) }, 'Remove')]) })),
    this.held().length > 0 && h('p.bad', `Not shared now: ${this.held().join(', ')}. What others change there does not arrive here until this is corrected.`),
    h('p.dim.fine', s.guest ? 'Everybody compiles in their own browser. Only the host saves, commits and uploads.' : 'Everybody compiles in their own browser. Only you save, commit and upload. Undo takes back your own changes only. After the session, it takes back everything that was changed in the packages.'),
    h('div.does', s.guest ? h('button', { onclick: () => { closeAll(); this.leave() } }, 'Leave…') : [h('button.primary', { disabled: s.people.length > MAX_GUESTS, title: s.people.length > MAX_GUESTS ? `${MAX_GUESTS} guests at most` : null, onclick: () => { closeAll(); this.invite() } }, 'Invite…'), h('button', { onclick: () => { closeAll(); this.end() } }, 'End session')])]
  }
  people() { if (this.over) return this.ended(''); this.pop = h('div'); fill(this.pop, this.list()); popover($('session'), 'Shared session', this.pop) }

  // ---- host ----------------------------------------------------------------------
  start() {
    if (this.app.session) return this.people()
    if (!possible()) return
    const app = this.app, [name, f] = field('share-name', 'Your name for this session', myName)
    dialog('Share this project', () => [offline('A shared session needs a network.'), h('p', 'Others work on this project together with you, each in their own browser. The source goes directly from browser to browser, encrypted. No server stores it.'),
      h('p', h('b', 'What the others see: '), 'your IP address, the name you enter here, the source and settings of this project with its CI files, and where your cursor is. The name need not be real.'), f,
      h('p.dim.fine', 'This works within one network only, such as the same Wi-Fi: without a server in between, browsers do not find each other across the internet.')],
    [{ label: 'Cancel' }, { label: 'Start session', primary: true, run: async fail => {
      try { const m = await module(); app.editor.layout(); this.m = m; this.before = this.here(); this.s = Session.host(m, this.desk(), name.value, (w, d) => this.told(w, d)) } catch (e) { this.s = null; this.before = null; return fail(e instanceof LinkError ? e.message : `${e.message[0].toUpperCase()}${e.message.slice(1)}.`) }
      this.uncopy(); this.copy()
      myName = this.s.name; app.session = this; this.s.at(true); app.emit('width'); setTimeout(() => this.invite())
    } }])
  }
  async invite(fresh = false) {
    if (fresh) { this.invitation?.withdraw(); this.invitation = null }
    let inv = this.invitation
    if (!inv || inv.line.closed) { try { inv = this.invitation = await invite(this.m) } catch (e) { return toast(e.message, 'error') } if (!this.s || this.over) return inv.withdraw() }
    let dlg; const [reply, f] = field('share-reply', 'Reply code from your guest'), edit = h('select', { id: 'share-may' }, h('option', { value: 'edit' }, 'may edit'), h('option', { value: 'read' }, 'may only read'))
    dlg = dialog('Invite', () => [h('ol.steps', h('li', h('div.copyrow', copyRow('share-link', 'Send this link to one person', inv.link)), h('small', 'It works once, and contains the network addresses of this browser. Invite each person with their own link. ', h('button.link', { type: 'button', onclick: () => { dlg.close(); this.invite(true) } }, 'Make this link invalid'))),
      h('li', f, h('small', 'The page shows it to your guest after opening the link.')), h('li', h('label.field', h('span', 'Your guest'), edit)))],
    [{ label: 'Later' }, { label: 'Connect', primary: true, run: async fail => {
      if (!reply.value.trim()) return fail('Paste the reply code of your guest first.')
      const b = dlg.querySelector('footer .primary'); b.disabled = true; b.textContent = 'Connecting…'
      try {
        await inv.reply(reply.value); const s = this.s; inv.line.opened.then(l => s.over ? l.close() : s.receiveGuest(l, edit.value === 'edit')).catch(() => {})
        await patient(inv.line.opened, CONNECT, `The two browsers did not find each other. ${NETWORK} Close this and invite again.`); this.invitation = null
      } catch (e) { b.disabled = false; b.textContent = 'Connect'; if (!/not the reply/.test(e.message)) { inv.withdraw(); this.invitation = null } return fail(e.message) }
    } }])
  }
  async ask(d) {
    this.asking = (this.asking || Promise.resolve()).then(() => new Promise(done => {
      if (!this.s || this.over) return done(d.refuse())
      let said = false; const dlg = dialog(`${d.name} wants to join`, () => [h('p', 'Compare this code with your guest, by phone or face to face:'), h('p.code', d.code), h('p', 'Your guest has to see the same one. If not, somebody sits in between: refuse.')],
        [{ label: 'Refuse', run: () => { said = true; d.refuse() } }, { label: 'Let in', primary: true, run: () => { said = true; if (d.admit()) toast(`${d.name} is in.`); else toast(`${d.name} could not be let in.`, 'error') } }])
      this.asked = { d, dlg }; dlg.addEventListener('close', () => { if (!said) d.refuse(); this.asked = null; done() })
    }))
  }
  end() {
    const app = this.app, held = (this.s.flush(), this.held()), before = this.before; this.close(); this.own(); const changed = before && this.step(before); if (changed) { app.undoStack.push(changed); app.emit('project') } else this.forget(); app.save()
    toast(`The session has ended.${held.length ? ` What others changed in ${held.join(', ')} while it was not shared is missing here.` : ''}${changed ? ' Undo takes back everything that was changed in the packages.' : ''}`, held.length ? 'error' : '')
  }
  /** Undo starts anew: the steps from before do not fit what others have changed since. */
  own() { const app = this.app; app.undoStack = []; app.redoStack = []; this.seen = []; this.again(); app.editor.view.dispatch({ effects: setOthers.of([]) }); app.emit('project') }
  here() { const p = this.app.canonicalProject(); return { name: p.name, docs: p.docs, crates: [...p.crates], lock: { crates: p.lock?.crates || [] } } }
  /** The way back to an earlier version, as one step of Undo; null if it is the same */
  step(before) {
    const app = this.app, now = this.here(), docs = { ...before.docs }, text = o => JSON.stringify([Object.entries(o.docs).sort(), o.crates])
    for (const [d, t] of Object.entries(now.docs)) if (app.project.targets.includes(docInfo(d).board)) docs[d] ??= t      // came with a target, and that stays
    if (text({ ...before, docs }) === text(now)) return null
    return { title: 'Shared session', before: { ...before, docs, states: new Map(), doc: [app.doc, 'main#body', ...Object.keys(docs)].find(d => docs[d] !== undefined), tok: 0 }, after: { ...app.snapshot(), lock: now.lock }, docs: now.docs }
  }
  copy() { try { if (!this.copied || localStorage.getItem(BEFORE) === null) localStorage.setItem(BEFORE, JSON.stringify(this.before)); this.copied = true } catch { this.copied = false /* full or blocked: it is kept as long as the page is open */ } }
  uncopy() { this.copied = false; try { localStorage.removeItem(BEFORE) } catch { /* blocked */ } }
  forget() { this.before = null; this.uncopy() }
  /** After the page was opened: is there a version from before a session? The person decides, once. */
  recall() {
    let b = null; this.ready = true; if (/^#join=/.test(location.hash)) return
    try { b = JSON.parse(localStorage.getItem(BEFORE)); if (!b) return; for (const d of Object.keys(b.docs)) { docInfo(d); b.docs[d] = format(b.docs[d]) } if (!Array.isArray(b.crates) || !Array.isArray(b.lock.crates)) throw new Error('damaged') } catch { return this.forget() }
    const app = this.app, way = b.name === app.project.name && Object.keys(b.docs).length && this.step(b); if (!way) return this.forget()
    dialog('Changed in a shared session', () => h('p', `${app.project.name} was changed in a shared session. This browser still has the version from before it. Restoring that takes back everything since then; Redo brings it back.`),
      [{ label: 'Keep the changes', primary: true, run: () => this.forget() }, { label: 'Restore the version from before', run: () => { this.forget(); app.undoStack.push(way); app.undoProject() } }])
  }

  // ---- guest ---------------------------------------------------------------------
  join(hash) {
    if (this.app.session) return toast('End the running session first, then open the link again.', 'error')
    if (!possible()) return
    const app = this.app, [name, f] = field('share-name', 'Your name for this session', myName); app.flush()
    dialog('Join a shared session', () => [offline('A shared session needs a network.'), h('p', 'Somebody has invited you to a project. Its source comes directly from the host’s browser, encrypted.'),
      h('p', h('b', 'What the others see: '), 'the host sees your IP address. The host and the other guests see the name you enter here, where your cursor is and what you change. The name need not be real.'), f,
      h(app.saved === false ? 'p.bad' : 'p.dim.fine', app.saved === false ? 'Your own draft could not be stored in this browser. It comes back after the session only if you keep this page open.' : 'Your own draft stays in this browser and is there again after the session.'),
      h('p.dim.fine', 'You and the host have to be in the same network.')],
    [{ label: 'Cancel' }, { label: 'Join', primary: true, run: async fail => {
      try { const m = await module(); myName = m.call('shown', { name: name.value }); const { code, line } = await answer(m, hash); this.m = m; setTimeout(() => this.reply(code, line)) } catch (e) { return fail(e instanceof LinkError ? e.message : `${e.message[0].toUpperCase()}${e.message.slice(1)}.`) }
    } }])
  }
  reply(code, line) {
    let inside = false; const wait = h('p', { role: 'status', id: 'share-wait' }, 'Waiting for the host. Leave this page open.'), steps = h('div', code && [h('div.copyrow', copyRow('share-code', 'Send this reply code to the host', code)), h('p.dim.fine', 'It contains the network addresses of this browser, readable only with the link you got.')])
    const dlg = dialog('Join a shared session', () => [steps, wait], [{ label: 'Cancel' }]); dlg.addEventListener('close', () => { if (!inside) line.close() })
    line.opened.then(async () => {
      fill(steps, h('p', 'Compare this code with the host, by phone or face to face:'), h('p.code', line.code), h('p', 'The host has to see the same one. If not, somebody sits in between: cancel.')); wait.textContent = 'Connected. The host decides whether you get in.'
      this.reader = await load('delivery'); const s = await Session.join(this.m, this.desk(), line, myName, (w, d) => this.told(w, d)); inside = true; dlg.close(); this.enter(s)
    }).catch(e => { if (dlg.open) { fill(steps); wait.textContent = e.message; wait.className = 'bad' } })
  }
  enter(s) {
    const app = this.app; app.flush(); this.kept = app.saved === false ? { project: app.canonicalProject(), storage: app.storage, base: app.base, settings: app.baseSettings, wanted: app.wanted, doc: app.doc } : null; this.s = s; app.session = this; this.applying = true
    try {
      const { docs, settings } = s.contents(); for (const n of Object.keys(docs)) docs[n] = format(docs[n])
      app.load({ ...this.known(settings), docs }, { kind: 'session' }); s.learn()
    } finally { this.applying = false }
    s.at(true); this.draw(); toast(`You are in the project ${app.project.name}. ${s.mayEdit ? 'You may edit it.' : 'You may read it.'}`)
  }
  /** Back to the own project, from memory if the browser could not store it */
  home() {
    const app = this.app, k = this.kept; if (!k) return this.back(); this.kept = null
    app.load(k.project, k.storage, k.base, k.settings); app.wanted = k.wanted; if (k.project.docs[k.doc] !== undefined) app.open(k.doc, null, { focus: false })
  }
  draft() { if (this.kept) return this.kept.project.name; try { return JSON.parse(localStorage.getItem(STORE))?.project?.name } catch { return null } }
  ended(why) { this.goodbye('The session has ended', `${why} The project is still on your screen.`.trim(), []) }
  leave() { this.goodbye('Leave the session?', 'The others go on without you.', [{ label: 'Stay' }]) }
  goodbye(title, text, more) {
    const app = this.app, own = this.draft(), ci = Object.keys(app.project.ci || {}), out = f => { const p = { ...app.canonicalProject() }; this.applying = true; try { this.close(); f(p) } finally { this.applying = false } app.emit('project') }
    dialog(title, () => [h('p', text), h('p', this.kept ? `This browser could not store your project ${own}. It is only in this open page, and a copy of the shared project would replace it.` : own ? `This browser keeps one draft, at the moment your project ${own}. A copy of the shared project would take its place.` : 'A copy is kept as a draft in this browser.'), ci.length > 0 && h('p.dim.fine', `A copy contains the CI files of the host: ${ci.join(', ')}. Once you commit them, your hoster runs them.`)],
      [...more, { label: own ? `Back to ${own}` : 'Start over', primary: true, run: () => out(() => this.home()) }, { label: own ? `Keep a copy instead of ${own}` : 'Keep a copy', run: () => out(p => { this.kept = null; app.load(p, { kind: 'browser' }, {}, null); toast(`${p.name} is now yours. It is not stored anywhere else yet.`) }) }])
  }
}
/** A link of a session in the address: take it, and take it out of the address. */
export function fromAddress(shared) {
  const look = () => { if (!/^#join=/.test(location.hash)) return; const hash = location.hash; history.replaceState(null, '', location.pathname + location.search); shared.join(hash) }
  addEventListener('hashchange', look); look()
  addEventListener('beforeunload', e => { if (shared.s && !shared.over && (shared.guest || shared.s.guests.size) || shared.kept) e.preventDefault() })
  addEventListener('pagehide', () => shared.s?.end())
}
