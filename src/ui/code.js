// SPDX-License-Identifier: AGPL-3.0-or-later
// How Ada looks, in the editor and everywhere else: which part of a text gets which class of styles.css.
import { lex } from '../ada/syntax.js'
import { declaration, docOf } from '../ada/model.js'
import { format } from '../ada/format.js'
import { h } from './dom.js'

const CLASS = { kw: 'a-kw', num: 'a-num', str: 'a-str', char: 'a-str', com: 'a-com', type: 'a-type', package: 'a-pkg', subprogram: 'a-sub' }
/** The token after the operand that starts at token k: a literal, a name with its selectors and arguments, or a parenthesis. */
function operandEnd(T, k) {
  const close = i => { let d = 0; for (; i < T.length; i++) { if (T[i].s === '(') d++; else if (T[i].s === ')' && !--d) return i + 1 } return 0 }
  if (T[k]?.s === '(') return close(k)
  if (T[k]?.k === 'num') return k + 1
  if (T[k]?.k !== 'id') return 0
  for (k++; T[k];) { if (T[k].s === '(') { k = close(k); if (!k) return 0 } else if (/^['.]$/.test(T[k].s) && T[k + 1]) k += T[k + 1].s === '(' ? 1 : 2; else break }
  return k
}
/** The coloured parts of a text: [{ from, to, class }]. They nest: what is raised holds parts of its own. names: Map of position -> kind of symbol. */
export function parts(text, names, L = lex(text)) {
  const out = [], put = (c, from, to) => out.push({ from, to, class: c }), com = c => put(CLASS.com, c.from, c.to)
  for (const [k, t] of L.toks.entries()) {
    t.lead.forEach(com)
    if (CLASS[t.k]) put(CLASS[t.k], t.from, t.to)
    else if (t.s === '**') {
      const e = operandEnd(L.toks, k + 1), to = e && L.toks[e - 1].to, one = e && !text.slice(t.from, to).includes('\n')      // an exponent across lines stays as it is
      put(one ? 'a-op a-pow' : 'a-op', t.from, t.to); if (one) put('a-exp', L.toks[k + 1].from, to)
    } else if (t.k === 'op' && t.to - t.from === 2) put('a-op', t.from, t.to)      // := => <= >= /= .. ** <> << >>
    else if (t.k === 'id') { const c = CLASS[names?.get(t.from)]; if (c) put(c, t.from, t.to) }
    t.trail.forEach(com)
  }
  L.tail.forEach(com)
  return out
}

const dotted = (c = '') => ['span', ...c.split(' ').filter(Boolean)].join('.')
/** A text as it looks in the editor, for h('code.ada', …). marked: { from, to } of a part to stand out. */
export function painted(text, { names, marked, toks } = {}) {
  const l = parts(text, names, toks); if (marked) l.push({ ...marked, marked: true })
  l.sort((a, b) => a.from - b.from || b.to - a.to || !!b.marked - !!a.marked || (a.class === 'a-exp') - (b.class === 'a-exp')); let i = 0      // the same order as in the editor
  const inside = (from, to) => {
    const out = []; let at = from
    while (i < l.length && l[i].from < to) { const p = l[i++]; if (p.from > at) out.push(text.slice(at, p.from)); out.push(h(p.marked ? 'mark' : dotted(p.class), inside(p.from, p.to))); at = p.to }
    if (at < to) out.push(text.slice(at, to))
    return out
  }
  return inside(0, text.length)
}
/** Part of a source, laid out for the pixels there are; as it is if it cannot be parsed on its own */
export const block = (text, px) => h('code.ada.decl', painted(format(text, columns(px)).replace(/^\n+|\s+$/g, '')))
/** One line or less of Ada within other text */
export const inline = (text, o) => h('code.ada', painted(text, o))

const measure = globalThis.document && document.createElement('canvas').getContext('2d')
/** How many characters of code fit into so many pixels. */
export function columns(px) { const s = getComputedStyle(document.documentElement); measure.font = `${s.getPropertyValue('--ada-size')} ${s.getPropertyValue('--code')}`; return Math.floor(px / measure.measureText('0').width) }

/** The declaration of a symbol, laid out for the pixels there are. kinds: Map of token of its unit -> kind of symbol. */
export function declared(s, kinds, px) {
  const { text, tokens } = declaration(s, columns(px)), L = lex(text)
  return h('code.ada.decl', painted(text, { names: new Map(L.toks.map((t, k) => [t.from, kinds.get(tokens[k])])), toks: L }))
}
/** Its comment. What the unit declares under exactly that name is shown as code; an ordinary word that starts a sentence is not. */
export function comment(s, max) {
  let doc = docOf(s); if (!doc) return null
  if (doc.length > max) doc = doc.slice(0, max - 3).replace(/\s+\S*$/, '') + '…'
  const known = new Map(s.unit.symbols.map(x => [x.name, x.kind])), out = []; let at = 0
  for (const m of doc.matchAll(/\S+:\/\/\S+|\p{L}[\p{L}\p{M}\p{N}_]*(?:\.\p{L}[\p{L}\p{M}\p{N}_]*)*/gu)) {
    const [w] = m, last = w.split('.').at(-1); if (!known.has(w) && !(last !== w && known.has(last))) continue
    if (/:\/\/|^\p{Ll}/u.test(w) || (/^\p{Lu}\p{Ll}*$/u.test(w) && /(^|[.!?:]\s+)$/.test(doc.slice(0, m.index)))) continue
    out.push(doc.slice(at, m.index), h('code.ada', h(dotted(CLASS[known.get(last)]), w))); at = m.index + w.length
  }
  return h('p', ...out, doc.slice(at))
}
