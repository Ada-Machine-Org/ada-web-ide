// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import { load } from '../src/core/ada.js'
import { atomize, wire, edits } from '../src/session/atoms.js'
import { Session, changed, MAX_GUESTS } from '../src/session/session.js'
import { format, applyEdits } from '../src/ada/format.js'
import { library } from './helpers.mjs'

const m = await load('session'), call = (copy, name, args = {}) => m.call(name, { copy, ...args })
/** Repeatable randomness */
const random = seed => { let s = seed >>> 0; const r = n => { s = (Math.imul(s ^ (s >>> 15), 2246822519) + 0x9e3779b9) >>> 0; let t = s ^ (s >>> 13); t = Math.imul(t, 3266489917) >>> 0; return ((t ^ (t >>> 16)) >>> 0) % n }; return r }
const SETTINGS = { name: 'Test', targets: ['pico'], profile: 'light', crates: [] }
const plain = s => s.split(/\s+/).filter(Boolean).map(t => ['t', t, 0, 1])
const said = (c, doc) => call(c, 'patch', { doc, atoms: [] }).flatMap(h => h[2]).map(a => a[1]).join(' ')
/** Everything visible in a copy */
const content = c => JSON.stringify([call(c, 'docs').map(d => [d.name, call(c, 'patch', { doc: d.doc, atoms: [] }).flatMap(h => h[2].map(a => [a[0], a[1]]))]), call(c, 'settings')])
const close = l => l.forEach(c => call(c, 'close'))
/** A host with one document, and guests who have its state */
function people(n, text = 'a b c d') {
  const host = m.call('new', { me: 1 }); call(host, 'edit', { docs: [{ doc: 0, name: 'main#body', atoms: plain(text) }], settings: SETTINGS, undo: false })
  const state = call(host, 'state'), doc = call(host, 'docs')[0].doc
  return { doc, all: [host, ...Array.from({ length: n - 1 }, (_, i) => m.call('open', { me: i + 2, state }))] }
}
const texts = () => library.projects.flatMap(p => [...Object.values(p.src), ...Object.values(p.boards).flatMap(b => Object.values(b))])

test('atoms: a text can be built from them again, at every width', () => {
  for (const t of texts()) for (const w of [24, 40, 79, 140]) {
    const a = format(t, w), A = atomize(a), b = applyEdits('', edits('', [], [[0, 0, wire(A)]]))
    assert.deepEqual(atomize(b).map(x => [x.k, x.s]), A.map(x => [x.k, x.s])); assert.equal(format(b), format(a))
    assert.deepEqual(atomize(format(a)).map(x => [x.k, x.s]), atomize(format(t)).map(x => [x.k, x.s]), 'they do not depend on the width')
  }
})
test('atoms: what is put in front of a token does not run into it', () => {
  const t = "A := Se'nsor;", A = atomize(t), out = applyEdits(t, edits(t, A, [[2, 0, [['t', 'Senso', 1, 8], ['t', 'Foor', 0, 1]]]])); assert.deepEqual(atomize(out).slice(2, 5).map(a => a.s), ['Senso', 'Foor', 'Se'])
})
test('atoms: broken text is exchanged as it is', () => {
  for (const t of ['X := "abc\nY;', 'a $ b ? \\', "c := '\n';", '--  one two\n--  three\nif', '"', 'x--y\n--\n--  - a\n--  - b\n\n\nz', "Integer'Range (' ', ''', 'x')", 'X : = 1 . . 2', '😀 ä', 'end;  --  note\n   --  more\n']) {
    const A = atomize(t), b = applyEdits('', edits('', [], [[0, 0, wire(A)]])); assert.deepEqual(atomize(b).map(x => [x.k, x.s]), A.map(x => [x.k, x.s]), JSON.stringify([t, b]))
  }
})
test('two people type at one place, and everything of both stays', () => {
  const { all: [a, b], doc } = people(2, 'a z')
  const x = call(a, 'edit', { docs: [{ doc, atoms: plain('a one two z') }] }), y = call(b, 'edit', { docs: [{ doc, atoms: plain('a three four z') }] })
  call(a, 'allow', { who: 2, edit: true }); call(a, 'receive', { change: y, from: 2 }); call(b, 'receive', { change: x, from: 0 })
  assert.equal(content(a), content(b)); assert.equal(said(a, doc), 'a three four one two z'); close([a, b])
})
test('a new line does not get into the statement that somebody else is typing', () => {
  const send = (from, to, change) => call(to, 'receive', { change, from: 0 }), lay = t => t.split('\n').flatMap(l => l.split(' ').map((w, i) => ['t', w, i ? 0 : 1, 1])), begin = 'a ;\nb . c\nd ;'
  for (const first of [0, 1]) {                  // whoever has the younger stamps
    const { all } = people(2), made = call(all[0], 'edit', { docs: [{ doc: 0, name: 'new#body', atoms: lay(begin) }] }), doc = call(all[0], 'docs').at(-1).doc; send(all[0], all[1], made); const [x, y] = first ? all : [...all].reverse()
    const goes = call(x, 'edit', { docs: [{ doc, atoms: lay('a ;\nb . c ( e )\nd ;') }] }), line = call(y, 'edit', { docs: [{ doc, atoms: lay('a ;\nb . c\nnew ;\nd ;') }] }); send(x, y, goes); send(y, x, line)
    assert.equal(said(x, doc), 'a ; b . c ( e ) new ; d ;'); assert.equal(said(y, doc), said(x, doc)); close(all)
  }
  // One's own line comes where one puts it, also ahead of what does not yield.
  const { all: [a, b], doc } = people(2); send(a, b, call(a, 'edit', { docs: [{ doc, atoms: lay('a b c') }] })); send(b, a, call(b, 'edit', { docs: [{ doc, atoms: lay('a\nnew\nb c') }] })); assert.equal(said(a, doc), 'a new b c'); assert.equal(said(b, doc), 'a new b c'); close([a, b])
})
test('two people type the same at one place, and each goes on with his own', () => {
  const { all: [a, b], doc } = people(2, 'a z'), send = (from, to, change) => call(to, 'receive', { change, from: 0 }), show = (c, t) => call(c, 'patch', { doc, atoms: plain(t) })
  const x = call(a, 'edit', { docs: [{ doc, atoms: plain('a C z'), near: [1, 2] }] }), y = call(b, 'edit', { docs: [{ doc, atoms: plain('a C z'), near: [1, 2] }] }); send(a, b, x); send(b, a, y)
  // Theirs is not taken for one's own: b's stamp is the younger one, so it comes first.
  assert.deepEqual(show(a, 'a C z'), [[1, 0, plain('C')]]); assert.deepEqual(show(b, 'a C z'), [[2, 0, plain('C')]])
  const x2 = call(a, 'edit', { docs: [{ doc, atoms: plain('a C C one z'), near: [3, 4] }] }), y2 = call(b, 'edit', { docs: [{ doc, atoms: plain('a C two C z'), near: [2, 3] }] }); send(a, b, x2); send(b, a, y2)
  assert.deepEqual(show(a, 'a C C one z'), [[2, 0, plain('two')]]); assert.equal(said(a, doc), 'a C two C one z'); assert.equal(said(b, doc), 'a C two C one z')
  // Another C ahead of an equal one: the range tells which of them is new.
  const z = call(a, 'edit', { docs: [{ doc, atoms: plain('a C C two C one z'), near: [1, 2] }] }); assert.equal(z.o[0][2], call(a, 'stamps', { doc, at: [0] })[0])
  // A wrong range does no harm.
  call(a, 'edit', { docs: [{ doc, atoms: plain('q w e'), near: [2, 1] }] }); assert.equal(said(a, doc), 'q w e'); call(a, 'edit', { docs: [{ doc, atoms: [], near: [50, 90] }] }); assert.equal(said(a, doc), ''); close([a, b])
})
test('two people change one token, and it stays one token', () => {
  const { all: [a, b], doc } = people(2, 'a Hea z')
  const x = call(a, 'edit', { docs: [{ doc, atoms: plain('a Head z') }] }), y = call(b, 'edit', { docs: [{ doc, atoms: plain('a Heat z') }] })
  call(a, 'receive', { change: y, from: 0 }); call(b, 'receive', { change: x, from: 0 }); assert.equal(content(a), content(b)); assert.equal(said(a, doc), 'a Heat z')
  // Undo gives the token back only while it is one's own.
  assert.equal(call(a, 'undo'), null); assert.equal(said(a, doc), 'a Heat z'); call(b, 'undo'); assert.equal(said(b, doc), 'a Hea z'); close([a, b])
})
test('undo takes back one’s own changes only, and one step across all packages', () => {
  const { all: [a, b], doc } = people(2, 'a b c')
  const send = (from, to, c) => { if (c) call(to, 'receive', { change: c.change || c, from: 0 }) }
  send(a, b, call(a, 'edit', { docs: [{ doc, name: 'climate#body', atoms: plain('a mine b c') }, { doc: 0, name: 'climate#spec', atoms: plain('package') }], settings: { ...SETTINGS, crates: ['x'] } }))
  send(b, a, call(b, 'edit', { docs: [{ doc, atoms: plain('a mine b yours c') }] })); assert.equal(content(a), content(b))
  const u = call(a, 'undo'); send(a, b, u); assert.equal(content(a), content(b)); assert.equal(said(a, doc), 'a b yours c'); assert.deepEqual(call(b, 'docs').map(d => d.name), ['main#body']); assert.deepEqual(call(b, 'settings').crates, [])
  send(a, b, call(a, 'undo', { redo: true })); assert.equal(content(a), content(b)); assert.equal(said(b, doc), 'a mine b yours c'); assert.deepEqual(call(b, 'docs').map(d => d.name), ['climate#body', 'climate#spec'])
  // Both delete the same word. One takes that back: the other has still deleted it.
  const x = call(a, 'edit', { docs: [{ doc, atoms: plain('a mine b yours') }] }), y = call(b, 'edit', { docs: [{ doc, atoms: plain('a mine b yours') }] }); send(a, b, x); send(b, a, y)
  send(a, b, call(a, 'undo')); assert.equal(said(b, doc), 'a mine b yours'); send(b, a, call(b, 'undo')); assert.equal(said(a, doc), 'a mine b yours c'); assert.equal(content(a), content(b))
  // Steps of one word
  call(a, 'edit', { docs: [{ doc, atoms: plain('a mine b yours c d') }] }); call(a, 'edit', { docs: [{ doc, atoms: plain('a mine b yours c d e') }], join: true }); call(a, 'undo'); assert.equal(said(a, doc), 'a mine b yours c'); close([a, b])
})
test('packages of one name made at once are both kept', () => {
  const { all: [a, b] } = people(2), x = call(a, 'edit', { docs: [{ doc: 0, name: 'new#spec', atoms: plain('one') }] }), y = call(b, 'edit', { docs: [{ doc: 0, name: 'new#spec', atoms: plain('two') }] })
  call(a, 'receive', { change: y, from: 0 }); call(b, 'receive', { change: x, from: 0 }); assert.equal(content(a), content(b)); assert.deepEqual(call(a, 'docs').map(d => d.name), ['main#body', 'new#spec', 'new_2#spec']); close([a, b])
})

/** Random edits by everyone, delivered in random order and sometimes twice, but never lost. */
function chaos(seed, n, steps, words = 30) {
  const r = random(seed), { all, doc } = people(n, Array.from({ length: words }, (_, i) => 'w' + i).join(' ')), post = all.map(() => []), send = (i, c) => { if (c) all.forEach((_, j) => { if (j !== i) for (let k = r(12) ? 1 : 2; k--;) post[j].push(c) }) }; let max = 0
  const deliver = j => { const [c] = post[j].splice(r(post[j].length), 1); if (c.r !== j + 1) max = Math.max(max, call(all[j], 'receive', { change: c, from: 0 }).waiting) }
  for (let s = 0; s < steps; s++) {
    const i = r(n), c = all[i], what = r(20)
    if (what < 9) {
      const docs = call(c, 'docs'); if (!docs.length) continue
      const list = docs.filter(() => !r(3)).concat(docs[r(docs.length)]).filter((d, k, l) => l.findIndex(x => x.doc === d.doc) === k).map(d => {
        const t = said(c, d.doc).split(' ').filter(Boolean); for (let k = 1 + r(3); k--;) { const at = r(t.length + 1), del = r(4) ? r(3) : r(12); t.splice(at, del, ...Array.from({ length: r(5) }, () => 'n' + r(40))) }
        return { doc: d.doc, atoms: plain(t.join(' ')).map(([a, b, , i]) => [a, b, r(3) ? 0 : 1, i]), ...(r(15) ? {} : { name: `p${r(6)}#spec` }) }
      })
      send(i, call(c, 'edit', { docs: r(12) ? list : [...list, { doc: 0, name: `p${r(6)}#body`, atoms: plain('x y z') }], gone: r(25) ? [] : [docs[r(docs.length)].doc], join: !r(3), ...(i ? {} : { settings: { ...SETTINGS, crates: ['c' + r(3)] } }) }))
    } else if (what < 12) send(i, call(c, 'undo', { redo: what === 11 })?.change)
    else if (post[i].length) deliver(i)
  }
  for (let j = 0; j < n; j++) while (post[j].length) deliver(j)
  const seen = all.map(content), waiting = all.map(c => call(c, 'receive', { change: { r: 60, q: 5, c: 1, v: [], o: [] }, from: 0 }).waiting)
  // A copy made from another one is the same, and so is one without its deleted atoms.
  const late = m.call('open', { me: 40, state: call(all[r(n)], 'state') }); seen.push(content(late)); const before = call(all[0], 'size'); call(all[0], 'compact'); seen.push(content(all[0])); assert.ok(call(all[0], 'size').atoms <= before.atoms)
  call(all[0], 'undo'); close([...all, late]); return { seen, waiting, max }
}
test('copies agree after any order of delivery', () => {
  let waited = 0; const N = +process.env.RUNS || 400
  for (let seed = 1; seed <= N; seed++) { const { seen, waiting, max } = chaos(seed, 3 + seed % 3, 40 + seed % 60); waited = Math.max(waited, max); assert.equal(new Set(seen).size, 1, `seed ${seed}`); assert.ok(waiting.every(w => w === 1), `seed ${seed}: something still waits`) }
  assert.ok(waited > 5, 'changes did arrive too early')
})

// ---- the exchange, with texts and without a network --------------------------------------------
class Desk {
  constructor(width, docs = {}, settings = SETTINGS) { this.width = width; this.d = docs; this.s = settings; this.lay() }
  lay() { for (const n of Object.keys(this.d)) this.d[n] = format(this.d[n], this.width) }
  /** Where the edit was, which may be wrong: then nothing may be lost either. */
  near() { return this.guess ? [this.guess(900), this.guess(900)] : null }
  docs() { return this.d } settings() { return this.s } busy() { return !!this.composing } cursor() { return this.c || null } focus(name, pos) { this.focused = [name, pos] }
  change(c) { this.d = changed(this.d, c); if (c.settings) this.s = c.settings; this.lay() }
}
/** Two ends of a line whose messages wait until they are delivered */
function line() {
  const end = () => ({ queue: [], sent: 0, send(v) { if (!this.closed) { this.sent++; this.other.queue.push(JSON.stringify(v)) } }, finish() { this.close() }, close() { if (this.closed) return; this.closed = true; this.other.gone = true; this.onclose?.() }, step() { if (this.queue.length) { this.onmessage?.(JSON.parse(this.queue.shift())); return true } if (this.gone && !this.closed) { this.closed = true; this.onclose?.() } return false } })
  const a = end(), b = end(); a.other = b; b.other = a; a.code = b.code = 'SAME'; return [a, b]
}
const pump = l => { for (let some = true; some;) some = l.map(x => x.step()).some(Boolean) }
const code = library.projects.find(p => p.name === 'climate_station'), source = () => ({ 'main#body': code.src['main.adb'], 'climate#spec': code.src['climate.ads'], 'climate#body': code.src['climate.adb'] })
async function meeting(widths, { edit = true } = {}) {
  const told = widths.map(() => []), desks = widths.map((w, i) => new Desk(w, i ? {} : source())), tell = i => (what, data) => told[i].push([what, data])
  const all = [Session.host(m, desks[0], 'Host', tell(0))], lines = []
  for (let i = 1; i < widths.length; i++) { const [a, b] = line(); lines.push(a, b); all[0].receiveGuest(a, edit); const s = Session.join(m, desks[i], b, 'Guest ' + i, tell(i)); a.step(); assert.equal(told[0].at(-1)[1].admit(), true); b.step(); const g = await s; g.pull({ docs: g.call('docs').map(d => d.doc), structure: true, settings: true }); all.push(g) }
  pump(lines); return { all, desks, lines, told, sync() { for (let k = 0; k < 3; k++) { all.forEach(s => s.flush()); pump(lines) } }, end() { all.slice(1).forEach(s => s.release()); all[0].release() }, same(note) { const [a, ...b] = desks.map(d => Object.entries(d.d).map(([n, t]) => [n, format(t)])); b.forEach(x => assert.deepEqual(x, a, note)) } }
}
test('a session: everybody has the same project at his own width, also while the text is broken', async () => {
  const N = +process.env.RUNS || 60
  for (let seed = 1; seed <= N; seed++) {
    const r = random(seed), M = await meeting([79, 40, 120, 60].slice(0, 3 + seed % 2)), { all, desks, lines } = M; M.same(); if (seed % 2) for (const d of desks) d.guess = r
    const bits = ['X := 1;\n', 'if A then\n', 'end if;\n', ' Foo', '\n\n', '--  a note\n', '--  ', '"', '(', ');', '\n', "'", ' $ ', 'begin', '**2 ', '_y', '--  - one\n--  - two\n']
    for (let s = 0; s < 40; s++) {
      const i = r(all.length), d = desks[i], names = Object.keys(d.d), n = names[r(names.length)], what = r(20); if (!n) continue
      if (what < 11) { let t = d.d[n]; const at = r(t.length + 1), cut = r(3) ? 0 : r(20); t = t.slice(0, at) + bits[r(bits.length)] + t.slice(at + cut); d.d[n] = r(3) ? t : format(t, d.width); all[i].touched(n); if (r(2)) all[i].flush() }
      else if (what === 11 && names.length < 6) { d.d = { ...d.d, [`new${r(3)}#spec`]: format(`package New is\n   A : constant := ${r(9)};\nend New;`, d.width) }; all[i].project() }
      else if (what === 12 && names.length > 2) { const { [n]: gone, ...rest } = d.d; d.d = rest; all[i].project() }
      else if (what === 13) { const b = `r${r(4)}#body`; if (!d.d[b]) { d.d = Object.fromEntries(Object.entries(d.d).map(([k, v]) => [k === n ? b : k, v.replace(/Climate/g, 'Weather')])); all[i].project({ renamed: new Map([[n, b]]) }) } }
      else if (what < 16) all[i].undo(what === 15)
      else for (let k = r(6); k--;) lines[r(lines.length)].step()
    }
    M.sync(); const C = all.map(s => content(s.copy)); assert.equal(new Set(C).size, 1, `seed ${seed}`)
    // Broken text keeps everybody's own line breaks, and a comment may be read as commented-out code by one only. What counts is what it says.
    const [say, ...others] = desks.map(d => Object.entries(d.d).map(([n, t]) => `${n}: ${atomize(t).map(a => a.s).join(' ').split(' ').filter(s => s && s !== '--').join(' ')}`)); for (const o of others) assert.deepEqual(o, say, `seed ${seed}`)
    assert.ok(M.told.flat().every(([w]) => w !== 'problem')); M.end()
  }
})
const type = (M, i, name, f) => { const d = M.desks[i]; d.d[name] = format(f(d.d[name]), d.width); M.all[i].touched(name) }
test('a session: a rename across packages while somebody types, and undo of either', async () => {
  const M = await meeting([79, 44, 110]), { all, desks } = M, before = desks[0].d['main#body']
  desks[1].d = Object.fromEntries(Object.entries(desks[1].d).map(([n, t]) => [n.replace('climate', 'weather'), format(t.replace(/\bClimate\b/g, 'Weather'), 44)])); type(M, 2, 'climate#body', t => t.replace(/\bbegin\b/, 'begin\nnull;')); type(M, 0, 'main#body', t => t.replace('Board.Setup;', 'Board.Setup; Board.Setup;'))
  all[1].project({ renamed: new Map([['climate#spec', 'weather#spec'], ['climate#body', 'weather#body']]) }); M.sync(); M.same(); assert.deepEqual(Object.keys(desks[2].d).sort(), ['main#body', 'weather#body', 'weather#spec'])
  assert.match(desks[0].d['weather#body'], /package body Weather[^]*begin\n\s+null;/); assert.match(desks[1].d['main#body'], /Board\.Setup;\n\s+Board\.Setup;/); assert.doesNotMatch(desks[2].d['main#body'], /\bClimate\b/)
  all[1].undo(); M.sync(); M.same(); assert.match(desks[0].d['climate#body'], /package body Climate[^]*begin\n\s+null;/); all[2].undo(); all[0].undo(); M.sync(); M.same(); assert.equal(desks[0].d['main#body'], before); assert.equal(all[2].undo(), false, 'nothing else is one’s own'); M.end()
})
test('a session: several refactorings, a new package, cursors', async () => {
  const M = await meeting([79, 40]), { all, desks } = M; desks[1].d = { ...desks[1].d, 'fresh#spec': 'package Fresh is\nend Fresh;\n' }; all[1].project(); M.sync(); M.same(); assert.ok(desks[0].d['fresh#spec'])
  const t = desks[1].d['main#body'], at = t.indexOf('Setup') + 3; desks[1].c = { doc: 'main#body', anchor: at, head: at }; all[1].at(); await new Promise(r => setTimeout(r, 200)); M.sync(); const [c] = all[0].cursors(); assert.equal(c.name, 'Guest 1'); assert.equal(desks[0].d['main#body'].slice(c.head - 3, c.head + 2), 'Setup')
  type(M, 0, 'main#body', x => x.replace('Board.Setup', 'null; Board.Setup')); M.sync(); assert.equal(desks[0].d['main#body'].slice(all[0].cursors()[0].head - 3).slice(0, 5), 'Setup', 'the cursor moves along')
  all[0].undo(); M.sync(); assert.equal(all[1].undo(), true); M.sync(); assert.equal(desks[0].d['fresh#spec'], undefined); M.end()
})
test('a session: what arrives while a character is being composed waits', async () => {
  const M = await meeting([79, 60]), { all, desks } = M; desks[1].composing = true; type(M, 0, 'main#body', t => t.replace('Board.Setup;', 'null; Board.Setup;')); M.sync(); assert.doesNotMatch(desks[1].d['main#body'], /null;/)
  desks[1].composing = false; all[1].drain(); M.same(); M.end()
})
test('a session: reading only, removal, a full house, settings of the host', async () => {
  const M = await meeting([79, 60, 60], { edit: false }), { all, desks, told } = M, [host, a, b] = all, text = desks[0].d['main#body']
  assert.equal(a.mayEdit, false); type(M, 1, 'main#body', () => 'null'); M.sync(); assert.equal(desks[0].d['main#body'], text, 'an honest page does not send it')
  a.mayEdit = true; a.touched('main#body'); M.sync(); assert.equal(desks[0].d['main#body'], text, 'and a changed page is refused'); assert.equal(format(desks[1].d['main#body']), text, 'and gets the project again'); assert.ok(told[1].some(([w]) => w === 'problem'))
  host.allow(2, true); M.sync(); assert.equal(a.mayEdit, true); type(M, 1, 'main#body', t => t.replace('Board.Setup;', 'null;')); M.sync(); M.same(); assert.match(desks[0].d['main#body'], /null;/)
  desks[0].s = { ...SETTINGS, targets: ['uno'] }; host.project({ undo: false }); M.sync(); assert.deepEqual(desks[2].s.targets, ['uno'])
  host.remove(3); M.sync(); assert.deepEqual(told[2].at(-1), ['ended', 'removed']); assert.equal(host.people.length, 2); assert.equal(Object.keys(desks[2].d).length, 3, 'what is there can be kept')
  for (let i = 0; i < MAX_GUESTS; i++) { const [x, y] = line(); host.receiveGuest(x, true); const j = Session.join(m, new Desk(79), y, 'More', () => {}); j.catch(() => {}); x.step(); const ok = told[0].findLast(([w]) => w === 'ask')[1].admit(); assert.equal(ok, i < MAX_GUESTS - 1); y.step(); if (!ok) await assert.rejects(j, /full/); else (await j).release() }
  host.end(); M.sync(); assert.deepEqual(told[1].at(-1), ['ended', 'host']); a.release(); host.release(); b.release()
})
test('others cannot break the project with what they send', () => {
  const { all: [host, guest], doc } = people(2, 'a b c'), good = call(guest, 'edit', { docs: [{ doc, atoms: plain('a b x c') }] }), before = content(host), id = call(host, 'stamps', { doc, at: [0] })[0]; call(host, 'allow', { who: 2, edit: true })
  const bad = {
    'somebody else’s name': { ...good, r: 3 }, 'the host’s name': { ...good, r: 1 }, 'not the next': { ...good, q: 7 }, 'known before, but unknown': { ...good, v: [[5, 1]] }, 'a stamp from the future': { ...good, c: 9999 }, 'an old stamp': { ...good, c: 0 }, 'no operations': { ...good, o: [] }, 'nothing': {}, 'a list': [], 'a number': 5,
    'settings': { ...good, o: [['P', SETTINGS]] }, 'unknown operation': { ...good, o: [['z', doc]] }, 'no such document': { ...good, o: [['i', 99999, 0, [['t', 'x', 0, 0]], 0]] }, 'no such atom': { ...good, o: [['i', doc, 12345678, [['t', 'x', 0, 0]], 0]] }, 'half of it wrong': { ...good, o: [...good.o, ['d', doc, [4711]]] },
    'a line break': { ...good, o: [['i', doc, id, [['t', 'x\ny', 0, 0]], 0]] }, 'too long': { ...good, o: [['i', doc, id, [['t', 'x'.repeat(9000), 0, 0]], 0]] }, 'unknown kind': { ...good, o: [['i', doc, id, [['?', 'x', 0, 0]], 0]] }, 'far to the right': { ...good, o: [['i', doc, id, [['t', 'x', 0, 1e6]], 0]] }, 'fractions': { ...good, o: [['d', doc, [id + 0.5]]] }, 'a comment that is code': { ...good, o: [['i', doc, id, [['v', 'null;', 1, 0]], 0]] },
    'neither yes nor no': { ...good, o: [['i', doc, id, [['t', 'x', 0, 0]], 2]] }, 'no answer': { ...good, o: [['i', doc, id, [['t', 'x', 0, 0]]]] },
    'a path': { ...good, o: [['D', '../../x#spec']] }, 'a prototype': { ...good, o: [['D', '__proto__#spec']] }, 'no part': { ...good, o: [['D', 'climate']] }, 'renamed to nothing': { ...good, o: [['N', doc, '']] }, 'deleting nothing': { ...good, o: [['d', doc, []]] }, 'nesting': { ...good, o: JSON.parse('['.repeat(150) + ']'.repeat(150)) },
  }
  for (const [what, change] of Object.entries(bad)) { assert.throws(() => call(host, 'receive', { change, from: 2 }), `accepted: ${what}`); assert.equal(content(host), before, what) }
  assert.equal(call(host, 'receive', { change: good, from: 2 }).applied, 1); assert.equal(said(host, doc), 'a b x c'); assert.throws(() => call(host, 'receive', { change: { ...good, q: 1 }, from: 2 }), /out of order/)
  call(host, 'allow', { who: 2, edit: false }); assert.throws(() => call(host, 'receive', { change: call(guest, 'undo').change, from: 2 }), /only read/)
  // Damaged at random: refused, or applied as a whole, and the module goes on.
  const r = random(7), state = call(host, 'state'); let refused = 0
  const damage = v => { const s = JSON.stringify(v); for (;;) { const at = r(s.length), t = s.slice(0, at) + ['0', '-', '9', '"', '[', ']', 'null', ',', 'x', '64'][r(10)] + s.slice(at + r(4)); try { return JSON.parse(t) } catch { /* no longer JSON */ } } }
  for (let i = 0; i < 1500; i++) { const was = content(host), v = call(host, 'state').seen.find(x => x[0] === 2); call(host, 'allow', { who: 2, edit: true }); const change = damage({ ...good, q: v[1] + 1, c: call(host, 'state').clock + 1 }); try { call(host, 'receive', { change, from: 2 }) } catch { refused++; assert.equal(content(host), was) } }
  for (let i = 0; i < 1500; i++) try { close([m.call('open', { me: 5, state: damage(state) })]) } catch { refused++ }
  assert.ok(refused > 800, String(refused)); assert.throws(() => m.call('open', { me: 2, state: { ...state, docs: [state.docs[0], state.docs[0]] } }), /twice/); close([host, guest])
})
test('connection data: only what is needed, and only what is harmless', () => {
  const print = Array.from({ length: 32 }, (_, i) => (i * 7 % 256).toString(16).padStart(2, '0').toUpperCase()).join(':')
  const sdp = ['v=0', 'o=- 46117 2 IN IP4 127.0.0.1', 's=-', 't=0 0', 'a=group:BUNDLE 0', 'm=application 9 UDP/DTLS/SCTP webrtc-datachannel', 'c=IN IP4 0.0.0.0', 'a=candidate:1 1 udp 2113937151 5f4d3c2b-0000-4000-8000-123456789abc.local 50001 typ host generation 0 network-cost 999', 'a=candidate:2 1 tcp 1518280447 192.168.1.2 9 typ host tcptype active', 'a=ice-ufrag:ab+/', 'a=ice-pwd:' + 'p'.repeat(24), 'a=ice-options:trickle', 'a=fingerprint:sha-256 ' + print, 'a=setup:actpass', 'a=mid:0', 'a=sctp-port:5000', ''].join('\r\n')
  const e = m.call('essence', { description: sdp }); assert.deepEqual(e, ['ab+/', 'p'.repeat(24), print, [['5f4d3c2b-0000-4000-8000-123456789abc.local', 50001, '2113937151', 'host']]]); assert.deepEqual(m.call('essence', { description: m.call('description', { essence: e, offer: false }) }), e)
  for (const [i, v] of [[0, 'a\r\na=x'], [0, 'a'], [1, 'short'], [2, print.slice(1)], [2, print.toLowerCase()], [3, []], [3, [['x\r\na=y', 1, '1', 'host']]], [3, [['10.0.0.1', 70000, '1', 'host']]], [3, [['10.0.0.1', 7, '1', 'relay']]], [3, Array(17).fill(e[3][0])]]) assert.throws(() => m.call('description', { essence: e.with(i, v), offer: true }), JSON.stringify(v).slice(0, 60))
  assert.equal(m.call('shown', { name: '  Ada\n\u202e L.  \u200b 😀 ' }), 'Ada L. 😀'); assert.equal([...m.call('shown', { name: 'ü'.repeat(99) })].length, 40); assert.throws(() => m.call('shown', { name: ' \u200b' }), /type a name/)
})
