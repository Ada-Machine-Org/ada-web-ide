// SPDX-License-Identifier: AGPL-3.0-or-later
// A shared session: who is in it, and what goes from one to the other. What a change means is decided in Ada (ada/session/).
// Guests are connected to the host only, who passes on what the others need.
//
// desk is the project of this person:
//   docs() -> { name: text }   settings()   busy() -> true while text is being composed, so nothing may change it
//   change({ docs: [{ name, was, edits }], gone, order, settings })   was: the name so far, or null for a new document; see changed()
//   near(name) -> [from, to], the range of text that was edited here since the last call, or null if that is not known; may be missing
//   focus(name, pos)   cursor() -> { doc, anchor, head } | null
// tell(what, data) keeps the interface informed: people, ask, admitted, at, shaky, ended, problem,
//   held { name, why }: the text of a document cannot be shared as it is. Until it can, it stays as it is here, and nothing of others gets into it.
//   freed { name }: it is shared again, and what others did meanwhile is in it.   dropped { name }: somebody deleted or replaced such a document
import { atomize, wire, edits } from './atoms.js'
import { applyEdits } from '../ada/format.js'

export const MAX_GUESTS = 4
const VERSION = 3, PAUSE = 800, LONG = 5000, LAST = 63, PATIENCE = 20
// Steps (Merging.Receive) that a guest's changes may take: so many a second, and more for a while. Each change counts for some, as the page has work with it too.
const EACH = 20000, SPEED = 1e6, BURST = 8e6
/** The documents of a desk after a change */
export function changed(docs, { docs: list, gone, order }) {
  const next = { ...docs }; for (const n of gone) delete next[n]
  for (const d of list) if (d.was !== null) delete next[d.was]
  for (const d of list) next[d.name] = applyEdits(d.was === null ? '' : docs[d.was], d.edits)
  return Object.fromEntries([...order.filter(n => next[n] !== undefined).map(n => [n, next[n]]), ...Object.entries(next).filter(([n]) => !order.includes(n))])
}
const int = x => Number.isInteger(x) && x >= 0 && x < 2 ** 31

export class Session {
  constructor(m, desk, tell) {
    Object.assign(this, { m, desk, tell, names: new Map(), texts: new Map(), dirty: new Set(), held: new Map(), guests: new Map(), people: [], places: new Map(), inbox: [], epoch: 0, mayEdit: true, me: 1, next: 2, over: false, since: 0, began: 0 })
  }
  call(name, args = {}) { return this.m.call(name, { copy: this.copy, ...args }) }
  get guest() { return this.me !== 1 }

  // ---- host ----------------------------------------------------------------
  /** Share the project on the desk. */
  static host(m, desk, name, tell) {
    const s = new Session(m, desk, tell); s.name = m.call('shown', { name }); s.copy = m.call('new', { me: 1 })
    try { s.project({ undo: false }) } catch (e) { s.call('close'); throw e }
    s.people = [{ who: 1, name: s.name, edit: true, colour: 0 }]; return s
  }
  /** Somebody is connected and says who he is. The host decides. */
  receiveGuest(line, edit) {
    const late = setTimeout(() => line.close(), 30000)
    line.onclose = () => clearTimeout(late)
    line.onmessage = d => {
      clearTimeout(late); if (d.t !== 'hello' || line.asked) return line.close(); line.asked = true
      if (d.version !== VERSION) { line.send({ t: 'refused', why: 'version' }); return void line.finish() }
      let name; try { name = this.m.call('shown', { name: String(d.name) }) } catch { return line.close() }
      const ask = { name, code: line.code, admit: () => this.admit(line, name, edit), refuse: () => { line.send({ t: 'refused', why: 'host' }); line.finish() } }
      line.onclose = () => this.tell('gone', ask); line.onmessage = () => line.close(); this.tell('ask', ask)
    }
  }
  admit(line, name, edit) {
    if (this.over || line.closed) return false
    if (this.guests.size >= MAX_GUESTS || this.next > LAST) { line.send({ t: 'refused', why: 'full' }); line.finish(); return false }
    const g = { who: this.next++, name, edit, line, epoch: 0, bad: 0, work: 0, last: 0 }; this.guests.set(g.who, g); this.call('allow', { who: g.who, edit }); this.flush()
    this.people.push({ who: g.who, name, edit, colour: [1, 2, 3, 4].find(c => !this.people.some(p => p.colour === c)) }); line.send({ t: 'welcome', you: g.who, edit, epoch: g.epoch, people: this.people, state: this.call('state'), at: [...this.places].map(([who, p]) => ({ who, ...p })) })
    line.onmessage = d => this.fromGuest(g, d); line.onclose = () => this.left(g.who); line.onshaky = x => this.tell('shaky', { name, shaky: x }); this.everybody(); this.at(true); return true
  }
  everybody() { this.send({ t: 'people', people: this.people }); this.tell('people') }
  left(who) {
    const g = this.guests.get(who); if (!g) return
    this.guests.delete(who); this.people = this.people.filter(p => p.who !== who); this.places.delete(who); g.line.onclose = null; if (this.over) return
    if (!this.guests.size) { this.flush(); this.call('compact') } this.everybody(); this.tell('left', g)
  }
  remove(who) { const g = this.guests.get(who); if (!g) return; g.line.send({ t: 'end', why: 'removed' }); g.line.onmessage = null; g.line.finish(); this.left(who) }
  expel(g) { this.tell('problem', `${g.name} sent changes that this page cannot take, and was removed.`); this.remove(g.who) }
  allow(who, edit) { const g = this.guests.get(who); if (!g || g.edit === edit) return; g.edit = edit; this.call('allow', { who, edit }); this.people.find(p => p.who === who).edit = edit; this.everybody() }
  fromGuest(g, d) {
    const now = Date.now()
    if (d.t === 'change') this.later(() => {
      if (!this.guests.has(g.who) || d.epoch !== g.epoch) return             // sent before the guest heard that its copy is replaced
      this.flush(); let r
      try { r = this.call('receive', { change: d.change, from: g.who }) } catch (e) {
        // Nothing of it was applied. The guest goes on with the host's copy, unless this happens all the time.
        console.info('Refused a change:', e.message); if (++g.bad > PATIENCE) return this.expel(g)
        return g.line.send({ t: 'state', epoch: ++g.epoch, state: this.call('state') })
      }
      this.send({ t: 'change', change: d.change }, g.who); this.pull(r)
      g.work = Math.max(0, g.work - SPEED * Math.max(0, now - g.last) / 1000) + r.work + EACH; g.last = now; if (g.work > BURST) this.expel(g)
    })
    else if (d.t === 'at') { const p = this.place(d); if (!p) return; this.later(() => { this.places.set(g.who, p); this.send({ t: 'at', who: g.who, ...p }, g.who); this.tell('at') }) }
    else if (d.t === 'bye') g.line.close()
    else this.remove(g.who)
  }

  // ---- guest ---------------------------------------------------------------
  /** Knock at the host's. Resolves with the session once the host has let us in; open(session) puts the project on the desk. */
  static join(m, desk, line, name, tell) {
    const shown = m.call('shown', { name })
    return new Promise((ok, no) => {
      line.onclose = () => no(new Error('The connection ended before the host let you in.'))
      line.onmessage = d => {
        if (d.t === 'refused') { line.onclose = null; line.close(); return no(new Error({ full: `The session is full: ${MAX_GUESTS} guests at most.`, version: 'The host uses another version of this page. Reload the page on both sides.' }[d.why] || 'The host did not let you in.')) }
        if (d.t !== 'welcome') return line.close()
        const s = new Session(m, desk, tell); s.name = shown; s.line = line
        try { s.welcome(d) } catch (e) { console.info(e); line.onclose = null; line.close(); return no(new Error('What the host sent cannot be read. Reload the page on both sides.')) }
        ok(s)
      }
      line.send({ t: 'hello', version: VERSION, name: shown })
    })
  }
  welcome(d) {
    if (!int(d.you) || d.you < 2) throw new Error('no number')
    this.copy = this.m.call('open', { me: d.you, state: d.state }); this.me = d.you; this.mayEdit = d.edit === true; this.epoch = d.epoch; this.setPeople(d.people)
    for (const p of d.at || []) if (int(p.who) && this.place(p)) this.places.set(p.who, this.place(p))
    this.line.onmessage = x => this.fromHost(x); this.line.onclose = () => this.ended('lost'); this.line.onshaky = shaky => this.tell('shaky', { name: null, shaky })
  }
  setPeople(l) { this.people = l.filter(p => int(p.who)).slice(0, 64).map(p => ({ who: p.who, name: String(p.name).slice(0, 80), edit: p.edit === true, colour: int(p.colour) ? p.colour % 5 : 0 })); for (const w of this.places.keys()) if (!this.people.some(p => p.who === w)) this.places.delete(w) }
  fromHost(d) {
    if (d.t === 'change') this.later(() => { this.flush(); let r; try { r = this.call('receive', { change: d.change, from: 0 }) } catch (e) { console.warn(e); return this.line.close() } this.pull(r) })
    else if (d.t === 'state') this.later(() => {
      this.dirty.clear(); this.held.clear(); const old = this.copy; this.copy = this.m.call('open', { me: this.me, state: d.state }); this.m.call('close', { copy: old }); this.epoch = d.epoch
      this.again(); this.tell('problem', 'Your last changes could not be shared. The project is again as the host has it.')
    })
    else if (d.t === 'people') { this.setPeople(d.people || []); const edit = this.people.find(p => p.who === this.me)?.edit === true, was = this.mayEdit; if (was && !edit) { this.flush(); if (this.held.size) { this.held.clear(); this.again(); this.tell('problem', 'What you had not shared yet is gone. The project is as the host has it.') } } this.mayEdit = edit; this.tell('people', { changed: was !== edit }) }
    else if (d.t === 'at') { const p = this.place(d); if (p && int(d.who)) this.later(() => { this.places.set(d.who, p); this.tell('at') }) }
    else if (d.t === 'end') this.ended(d.why === 'removed' ? 'removed' : 'host')
  }
  ended(why) { if (this.over) return; this.over = true; clearTimeout(this.timer); clearTimeout(this.atTimer); clearTimeout(this.drainTimer); this.line.onclose = null; this.line.close(); this.tell('ended', why) }

  /** What the host shares, for a desk that has nothing yet: { docs, settings } */
  contents() { return { settings: this.call('settings'), docs: Object.fromEntries(this.call('docs').map(({ doc, name }) => { this.names.set(doc, name); return [name, applyEdits('', edits('', [], this.call('patch', { doc, atoms: [] })))] })) } }

  // ---- both ----------------------------------------------------------------
  send(d, but = 0) { if (this.guest) { if (!this.over) this.line.send(d) } else for (const g of this.guests.values()) if (g.who !== but) g.line.send(d) }
  /** End it for everybody, or leave. */
  end() {
    if (this.over) return; if (!this.guest) this.flush(); this.over = true; clearTimeout(this.timer); clearTimeout(this.atTimer); clearTimeout(this.drainTimer); this.inbox = []
    if (this.guest) { this.line.onclose = null; this.line.send({ t: 'bye' }); this.line.finish() } else for (const g of this.guests.values()) { g.line.onclose = null; g.line.send({ t: 'end', why: 'host' }); g.line.finish() }
  }
  release() { this.end(); if (this.copy) this.call('close'); this.copy = 0 }
  /** What comes from others waits while a character is being composed here. */
  later(f) { this.inbox.push(f); this.drain() }
  drain() {
    clearTimeout(this.drainTimer)
    while (this.inbox.length && !this.over && !this.desk.busy()) {
      const f = this.inbox.shift()
      try { f() } catch (e) {                      // the copy may have it already, so show what is in the copy
        console.error(e); try { this.again() } catch (x) { console.error(x); this.tell('problem', `This page could not show a change of somebody else. ${this.guest ? 'Leave the session and join again.' : 'End the session and share the project again.'}`) }
      }
    }
    if (this.inbox.length && !this.over) this.drainTimer = setTimeout(() => this.drain(), 200)      // nobody tells when the composing ends
  }

  /** Text of a document was edited here. It is sent once the typing pauses for a moment. */
  touched(name) { this.dirty.add(name); if (!this.timer) this.timer = setTimeout(() => this.flush(), 150) }
  /** Which atoms were edited, if the desk knows: those that touch the range of text. */
  near(name, A) { const r = this.desk.near?.(name); if (!r) return null; const a = A.findIndex(x => x.to >= r[0]), b = A.findIndex(x => x.from > r[1]); return [a < 0 ? A.length : a, b < 0 ? A.length : b] }
  flush() {
    clearTimeout(this.timer); this.timer = null; if (!this.dirty.size || this.over || !this.mayEdit) return
    const docs = this.desk.docs(), stamp = this.stamps(), now = Date.now(); if ([...this.dirty].some(n => docs[n] !== undefined && this.held.has(n))) return this.project()       // a package nobody knows yet
    const list = [...this.dirty].filter(n => stamp.has(n) && docs[n] !== undefined && (this.held.has(stamp.get(n)) || this.texts.get(stamp.get(n)) !== docs[n])); this.dirty.clear(); if (!list.length) return
    const join = now - this.since < PAUSE && now - this.began < LONG && this.lately === String(list); if (!join) this.began = now
    this.since = now; this.lately = String(list); const freed = this.commit({ docs: list.map(n => { const A = atomize(docs[n]), near = this.near(n, A); return { doc: stamp.get(n), atoms: wire(A), ...(near && { near }) } }), join }); for (const n of list) this.texts.set(stamp.get(n), docs[n]); this.free(freed)
  }
  /** Is the text of this document not shared at the moment? */
  holds(name) { return this.held.has(this.stamps().get(name)) || this.held.has(name) }
  hold(d, why) { const key = d.doc || d.name, new_ = this.held.get(key) !== why; this.held.set(key, why); if (new_) this.tell('held', { name: d.name || this.names.get(d.doc), why }) }
  free(docs) { if (!docs.length) return; this.pull({ docs }); for (const d of docs) this.tell('freed', { name: this.names.get(d) }) }
  /** Share it all, or what can be shared: the rest is held. -> held documents that are shared again; pull them. */
  commit(args) {
    const send = a => { const change = this.call('edit', a); if (change) this.send({ t: 'change', epoch: this.epoch, change }) }, fits = x => this.call('fits', x)
    let docs = args.docs.map(d => this.held.has(d.doc) ? { ...d, near: undefined, held: true } : d), rest = { ...args, docs }
    try { send(rest) } catch (e) {
      if (!this.people.length) throw e                                       // not shared yet
      console.info('Not shared:', e.message); const no = args.settings && fits({ settings: args.settings }); if (no) { rest.settings = undefined; this.tell('problem', `The settings are not shared: ${no}.`) }
      docs = docs.flatMap(d => {
        const name = d.name && fits({ name: d.name }), atoms = d.atoms && fits({ atoms: d.atoms }), why = atoms || (!d.doc && name); if (name) this.tell('problem', `The name is not shared: ${name}.`); if (why) this.hold(d, why)
        const left = { ...d, ...(name && { name: undefined }), ...(atoms && { atoms: undefined }) }; return d.doc ? left.name || left.atoms ? [left] : [] : why ? [] : [d]
      })
      try { send({ ...rest, docs }) } catch (x) { console.info('Not shared:', x.message); if (!docs.length) this.tell('problem', `This change is not shared: ${x.message}.`); for (const d of docs) this.hold(d, x.message); docs = [] }
    }
    const freed = docs.filter(d => d.held && d.atoms).map(d => d.doc); for (const d of docs) if (d.atoms && this.held.delete(d.doc || d.name) && !d.doc) this.tell('freed', { name: d.name }); return freed
  }
  stamps() { return new Map([...this.names].map(([doc, name]) => [name, doc])) }
  /** The project as a whole may have changed: packages made, deleted or renamed (old -> new), a refactoring, settings. One change, one step to undo. */
  project({ renamed = new Map(), undo = true } = {}) {
    if (this.over || !this.mayEdit) return
    const docs = this.desk.docs(), stamp = this.stamps(); for (const k of this.held.keys()) if (typeof k === 'string' && docs[k] === undefined) this.held.delete(k)
    const was = new Map([...renamed].map(([a, b]) => [b, a])), kept = new Set(), list = []; this.dirty.clear(); this.since = 0
    for (const [name, text] of Object.entries(docs)) {
      const old = was.get(name) ?? (renamed.has(name) ? null : name), doc = stamp.get(old) || 0; if (doc) kept.add(doc)
      if (doc && old === name && !this.held.has(doc) && this.texts.get(doc) === text) continue
      list.push({ doc, ...(old === name && doc ? {} : { name }), atoms: wire(atomize(text)) })
    }
    const gone = [...this.names.keys()].filter(d => !kept.has(d)); for (const d of gone) this.held.delete(d)
    const freed = this.commit({ docs: list, gone, undo, ...(this.guest ? {} : { settings: this.desk.settings() }) })
    for (const [d, n] of this.names) if (kept.has(d) && renamed.has(n)) this.names.set(d, renamed.get(n)); this.learn(); this.free(freed)
  }
  /** Take note of names and texts as they are on the desk. A package may get another name than wanted if two of one name exist. */
  learn() {
    const docs = this.desk.docs(), l = this.call('docs'), had = this.names; this.names = new Map(l.map(d => [d.doc, docs[d.name] !== undefined ? d.name : had.get(d.doc)])); this.texts = new Map(l.map(d => [d.doc, docs[d.name]]))
    if (l.some(d => docs[d.name] === undefined)) this.pull({ docs: [], structure: true })
  }
  /** Bring what others did onto the desk. */
  pull(r, at = null) {
    const texts = this.desk.docs(), list = this.call('docs'), old = this.names, docs = []
    for (const { doc, name } of list) {
      const was = old.get(doc) ?? null, known = was !== null && texts[was] !== undefined; if (known && was === name && !r.docs.includes(doc)) continue
      if (known && this.held.has(doc)) { if (was !== name) docs.push({ name, was, edits: [] }); continue }
      const text = known ? texts[was] : '', A = atomize(text), whole = () => [[0, A.length, this.call('patch', { doc, atoms: [] }).flatMap(h => h[2])]]; if (!known && this.held.delete(name)) this.tell('dropped', { name })
      let p; try { p = this.call('patch', { doc, atoms: wire(A) }) } catch { p = whole() }      // flush() holds a text that cannot be exchanged, so this one is not wanted
      docs.push({ name, was: known ? was : null, edits: edits(text, A, p) })
    }
    this.names = new Map(list.map(d => [d.doc, d.name])); for (const d of [...this.held.keys()]) if (typeof d === 'number' && !this.names.has(d)) { this.held.delete(d); this.tell('dropped', { name: old.get(d) }) }
    const gone = [...old].filter(([d, n]) => !this.names.has(d) && texts[n] !== undefined).map(x => x[1])
    if (docs.length || gone.length || r.settings) this.desk.change({ docs, gone, order: list.map(d => d.name), settings: r.settings ? this.call('settings') : null })
    const now = this.desk.docs(); this.texts = new Map(list.map(d => [d.doc, now[d.name]]))
    if (at && !this.held.has(at[0])) { const name = this.names.get(at[0]); if (name) { const i = this.call('places', { doc: at[0], at: [at[1]] })[0], a = atomize(now[name])[i]; this.desk.focus(name, a ? a.to : 0) } }
    this.tell('at')
  }
  /** Show the whole project as it is in the copy, except what is held. */
  again() {
    const docs = this.call('docs').map(d => d.doc), names = new Set(this.names.values()); this.pull({ docs, structure: true, settings: true })
    const now = this.desk.docs(), known = new Set(this.names.values()), gone = Object.keys(now).filter(n => !known.has(n) && !names.has(n) && !this.held.has(n)); if (gone.length) this.desk.change({ docs: [], gone, order: [...known], settings: null })
  }
  undo(redo = false) {
    if (!this.mayEdit || this.over) return false
    this.flush(); this.since = 0; let r
    try { r = this.call('undo', { redo }) } catch (e) { this.tell('problem', `This step cannot be ${redo ? 'redone' : 'undone'}: ${e.message}.`); return true }      // nothing of it was
    if (!r) return false
    this.send({ t: 'change', epoch: this.epoch, change: r.change }); this.pull(r, r.at); return true
  }

  // ---- cursors ---------------------------------------------------------------
  /** An own cursor, or another one that was sent: only numbers get further. */
  place(d) { return int(d.doc) && Array.isArray(d.p) && d.p.length === 4 && d.p.every(int) ? { doc: d.doc, p: d.p } : null }
  at(now = false) {
    if (now) this.lastAt = ''
    if (this.atTimer || this.over) return
    this.atTimer = setTimeout(() => {
      this.atTimer = null; if (this.over) return; if (this.mayEdit) this.flush(); const c = this.desk.cursor(), doc = c && this.stamps().get(c.doc); if (!doc) return
      const A = atomize(this.desk.docs()[c.doc]), find = pos => { let a = 0, b = A.length; while (a < b) { const x = (a + b) >> 1; A[x].from <= pos ? a = x + 1 : b = x } return a - 1 }, i = find(c.anchor), j = find(c.head), [s, t] = this.call('stamps', { doc, at: [i, j] })
      const off = (k, pos) => k < 0 ? 0 : Math.min(pos, A[k].to) - A[k].from, p = { doc, p: [s, off(i, c.anchor), t, off(j, c.head)] }, key = JSON.stringify(p); if (key === this.lastAt) return
      this.lastAt = key; this.places.set(this.me, p); this.send({ t: 'at', who: this.me, ...p })
    }, now ? 0 : 120)
  }
  /** Where the others are: [{ who, name, doc, anchor, head }], positions in the text on this desk */
  cursors() {
    const docs = this.desk.docs(), out = [], read = new Map()
    for (const [who, { doc, p }] of this.places) {
      const name = this.names.get(doc), person = this.people.find(x => x.who === who); if (who === this.me || !name || !person || docs[name] === undefined) continue
      let i; try { i = this.call('places', { doc, at: [p[0], p[2]] }) } catch { continue }
      const A = read.get(name) || read.set(name, atomize(docs[name])).get(name), pos = (k, off) => k < 0 || !A.length ? 0 : (a => Math.min(a.from + off, a.to))(A[Math.min(k, A.length - 1)])
      out.push({ who, name: person.name, doc: name, anchor: pos(i[0], p[1]), head: pos(i[1], p[3]) })
    }
    return out
  }
}
