// SPDX-License-Identifier: AGPL-3.0-or-later
// What each subprogram of the project costs on one target. The figures come from the linked program, by the Ada module "costs";
// this only tells it where the project declares subprograms, and finds the answer again for a name in the source.
import { load } from '../../src/core/ada.js'
import { lex } from '../../src/ada/syntax.js'

const text = (s, r) => r ? s.unit.tree.toks.slice(...r).map(t => t.v).join(' ') : ''
const owner = s => { let x = s.scope; while (x && !x.owner) x = x.parent; return x?.owner === s ? null : x?.owner || null }
/** Names from the unit down to the symbol, as written. */
export function path(s) { const o = []; for (let x = s; x; x = x === x.unit.main ? null : owner(x)) o.unshift(x === x.unit.main ? x.unit.name : x.name); return o.join('.') }

const known = new WeakMap()
/** The subprograms and tasks a world's own units declare: Map of symbol -> key. A key stays the same while other parts of the source change. */
export function keys(w) {
  if (known.has(w)) return known.get(w)
  const m = new Map(), count = new Map(), open = new Map()        // open: declarations in blocks, whose bodies the symbol model does not link
  for (const u of w.units) if (u.doc) for (const s of u.symbols) {
    if (!/^(subprogram|task)$/.test(s.kind) || s.formal || s.abstract || w.canonical(s) !== s) continue
    const k = `${path(s).toLowerCase()} (${(s.params || []).map(p => text(p, p.type)).join('; ')}) ${text(s, s.type)}`.trim(), d = s.part === 'body' && open.get(k)
    if (d && d.scope === s.scope) { m.set(s, m.get(d)); open.delete(k); continue }
    const n = (count.get(k) || 0) + 1; count.set(k, n); m.set(s, n > 1 ? `${k} #${n}` : k)
    if (s.part === 'spec' && !s.complete && !w.completion.has(s)) open.set(k, s)
  }
  known.set(w, m); return m
}

/** prog: what program() gave the compiler. -> [{ key, name, places, instance, task }]; lines are those the compiler saw. */
export function declarations(w, prog) {
  const files = new Map(Object.entries(prog.docs).map(([f, d]) => [d, f])), lines = new Map()
  const line = (s, k) => {
    const f = files.get(s.unit.doc); if (!lines.has(f)) { const starts = [0]; for (let i = -1; (i = prog.app[f].indexOf('\n', i + 1)) >= 0;) starts.push(i + 1); lines.set(f, { starts, toks: lex(prog.app[f]).toks }) }
    const { starts, toks } = lines.get(f); return starts.findLastIndex(x => x <= toks[k].from) + 1
  }
  const by = new Map()
  for (const [s, key] of keys(w)) if (files.has(s.unit.doc)) {
    if (!by.has(key)) by.set(key, { key, name: path(s).toLowerCase(), instance: !!s.instance, task: s.kind === 'task', places: [] })
    for (const x of [s, w.completion.get(s)]) if (x?.item && files.has(x.unit.doc)) by.get(key).places.push({ file: '/app/' + files.get(x.unit.doc), first: line(x, x.item.a), last: line(x, x.tok) })
  }
  return [...by.values()]
}

/** elf: the linked program, room: bytes for the stack of the start procedure. Tasks also get their stacks, and start says what that procedure needs if there are tasks (ada/costs/costs.ads).
 * -> { of: Map of key -> { own: [subprogram], inlined, into: [subprogram], task }, all: [subprogram], start } */
export async function measure(elf, w, prog, room = 0) {
  const list = declarations(w, prog), m = await load('costs'), { subprograms: all, declared, start } = m.exchange('analyse', { declared: list, room }, elf).value
  const of = new Map(declared.map((d, i) => [list[i].key, { ...d, own: d.own.map(k => all[k]), into: d.into.map(k => all[k]) }]))
  return { of, all, start }
}
