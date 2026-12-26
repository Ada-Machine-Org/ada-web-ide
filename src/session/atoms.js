// SPDX-License-Identifier: AGPL-3.0-or-later
// Between text, laid out for one window, and the atoms that people in a session exchange: tokens, blank lines, and comments word by word.
// An atom is [kind, text, line breaks, columns before it]. The last two only suggest a layout; what counts is in the first two (ada/session/merging.adb).
import { lex } from '../ada/syntax.js'

/** A word that starts a list item, as in ada/language/: it never joins the paragraph before it. */
const LIST_MARK = /^(?:[-*+•]|\(?\w{1,2}[.)])$/

const START = /[oia]/, WHOLE = /[vnq]/, OWN_LINE = /[oivn]/
/** Comments ahead of these belong to the block above when they are indented deeper (format.js). */
const ENDS = /^(end|else|elsif|when|begin|exception|private|or)$/
const clean = s => s.replace(/[\0-\x08\x0b-\x1f\x7f]/g, ' ')

/** Atoms of a text, each with its place: [{ k, s, l, i, from, to }] */
export function atomize(text) {
  const L = lex(text), out = []; let at = 0
  const push = (k, s, from, to) => {
    const gap = text.slice(at, from), nl = gap.lastIndexOf('\n')
    out.push({ k, s, l: nl < 0 ? 0 : 1, i: Math.min(200, nl < 0 ? from - at : from - at - nl - 1), from, to }); at = to
  }
  const blank = next => { const nl = text.slice(at, next).lastIndexOf('\n'); push('b', '', at, at + Math.max(nl, 0)) }
  // Characters that are not Ada have no token, but the others should see them too.
  const odd = L.errors.filter(e => /^illegal/.test(e.msg)), before = pos => { while (odd.length && odd[0].from < pos) { const e = odd.shift(), s = clean(text.slice(e.from, e.to)); if (s.trim()) push('t', s, e.from, e.to) } }
  const comments = (list, trail, inner) => {
    let words = false
    for (const c of list) {
      before(c.from)
      if (c.blank) blank(c.from)
      const w = c.verbatim ? [] : [...c.text.slice(2).matchAll(/\S+/g)], joins = words && !c.verbatim && !c.blank && !LIST_MARK.test(w[0]?.[0])
      if (!w.length) { push(trail ? 'q' : inner ? 'n' : 'v', clean(c.text), c.from, c.to); words = false; continue }
      if (!joins) push(trail ? 'a' : inner ? 'i' : 'o', '', c.from, c.from + 2)
      for (const m of w) push('w', clean(m[0]).replace(/ /g, '_'), c.from + 2 + m.index, c.from + 2 + m.index + m[0].length)
      words = true
    }
  }
  for (const t of L.toks) {
    comments(t.lead, false, t.lead.length > 0 && ENDS.test(t.v) && t.lead[0].col > t.col)
    before(t.from); if (t.gapBlank) blank(t.from)
    if (t.k === 'char' && t.s.includes('\n')) { push('t', "'", t.from, t.from + 1); push('t', "'", t.to - 1, t.to) } else push('t', clean(t.k === 'kw' ? t.v : t.s), t.from, t.to)
    comments(t.trail, true)
  }
  before(Infinity); comments(L.tail, false); return out
}
export const wire = atoms => atoms.map(a => [a.k, a.s, a.l, a.i])

const pairs = new Map()
/** Do these two stay two when nothing stands between them? */
function apart(a, b) {
  const key = a + '\n' + b; if (pairs.has(key)) return pairs.get(key)
  const T = lex(a + b), r = !T.errors.length && T.toks.length === 2 && T.toks[0].s === a && T.toks[1].s === b
  if (pairs.size > 5000) pairs.clear(); pairs.set(key, r); return r
}
const open = s => s[0] === '"' && (s.replace(/""/g, '').match(/"/g) || []).length % 2 === 1

/**
 * Hunks of the Ada module as edits of the text: [{ from, to, insert }]. The gaps around what stays are left alone where possible,
 * so that everybody keeps his own layout.
 */
export function edits(text, atoms, hunks) {
  const out = []
  for (const [p, n, now] of hunks) {
    // Other tokens in the same places: nothing else moves, unless one would now run into its neighbour.
    const told = i => i < p ? atoms[i]?.s : i < p + n ? now[i - p][1] : atoms[i]?.s, runs = i => atoms[i]?.k === 't' && atoms[i + 1]?.k === 't' && atoms[i].to === atoms[i + 1].from && !apart(told(i), told(i + 1))
    if (n === now.length && now.every((x, i) => x[0] === atoms[p + i].k && x[1] && !open(x[1])) && !atoms.slice(Math.max(0, p - 1), p + n).some((_, i) => runs(Math.max(0, p - 1) + i))) { now.forEach((x, i) => { const a = atoms[p + i]; if (a.s !== x[1]) out.push({ from: a.from, to: a.to, insert: x[1] }) }); continue }
    const from = p ? atoms[p - 1].to : 0, to = n ? atoms[p + n - 1].to : from, next = atoms[p + n], gap = next ? text.slice(to, next.from) : text.slice(to)
    let last = p ? [atoms[p - 1].k, atoms[p - 1].s] : null, s = ''
    /** What has to stand between two atoms so that they are read as these two again */
    const between = (k, t, had) => {
      const comment = last && last[0] !== 't' && last[0] !== 'b', prose = comment && !WHOLE.test(last[0]), line = had.includes('\n')
      if (k === 'w') return prose ? (/^\s/.test(had) && !/--/.test(had) && !line ? had : /\n *--\s+$/.test(had) ? had : START.test(last[0]) ? '  ' : ' ') : /--\s+$/.test(had) && (line || !comment) ? had : `${line ? had.replace(/\s*$/, m => m.slice(m.lastIndexOf('\n'))) : '\n'}--  `
      if (!last) return OWN_LINE.test(k) || !line ? had.replace(/^\s*\n/, '') : had
      if (last[0] === 'b' || comment || OWN_LINE.test(k) || open(last[1])) return line ? had : '\n' + had
      return had || (k === 't' && !apart(last[1], t) ? ' ' : '')
    }
    for (const [k, t, l, i] of now) {
      if (k === 'b') { s += '\n'; last = [k, t]; continue }
      s += between(k, t, k === 'w' ? '' : l ? '\n' + ' '.repeat(i) : ' '.repeat(Math.min(i, k === 't' ? 1 : 2))) + (START.test(k) ? '--' : t); last = [k, t]
    }
    let end = to
    if (next && next.k !== 'b') { const g = between(next.k, next.s, gap); if (g !== gap) { s += g; end = next.from } }
    // Somebody may be typing at the end of this line, behind a blank: a new line starts after that place.
    const rest = n || end !== to || s[0] !== '\n' ? 0 : (next ? /^ +(?=\n)/ : /^ +(?=\n|$)/).exec(gap)?.[0].length || 0
    if (end > from || s) out.push({ from: from + rest, to: end + rest, insert: s })
  }
  return out
}
