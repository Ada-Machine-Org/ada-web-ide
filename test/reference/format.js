// SPDX-License-Identifier: AGPL-3.0-or-later
// Width-driven Ada formatter.
// This was the page's formatter until ada/language/ took over. It only serves test/language.test.mjs: both have to give the same answers.
//
// format() never changes what the program says: it only decides the white
// space between tokens, keyword case, and where a comment paragraph wraps.
// Its result is a list of small edits rather than a new text, so cursor,
// selection, bookmarks and undo history survive every reflow.
import { parse, LIST_MARK } from './syntax.js'

const INDENT = 3               // GNAT style
const HANG = 8                 // attached comments below their line
const COMMENT_MAX = 88         // prose gets hard to read beyond this
export const CANONICAL_WIDTH = 79

// ---- document algebra ------------------------------------------------------
const L = { t: 'l' }, SOFT = { t: 'l', soft: true }, HARD = { t: 'l', hard: true }, BLANK = { t: 'l', hard: true, blank: true }
const ind = (n, d) => ({ t: 'i', n, d, brk: brk(d) })
const al = d => ({ t: 'al', d, brk: brk(d) })
const g = (...d) => ({ t: 'g', d, brk: brk(d) })
const fill = items => ({ t: 'f', d: items, brk: brk(items) })
const pad = (n, always = false) => ({ t: 'pad', n, always })
/** Must this document be broken? A comment that merely ends it does not force that. */
function brk(d) {
  if (Array.isArray(d)) return d.some((x, i) => brk(x) || (endsInComment(x) && d.slice(i + 1).some(solid)))
  return typeof d === 'object' && !!(d.brk || d.hard || (d.t === 'c' && d.own))
}
const solid = d => typeof d === 'string' ? d.trim() !== '' : Array.isArray(d) ? d.some(solid) : d.t !== 'l' && d.t !== 'pad' && (d.d === undefined || solid(d.d))
function endsInComment(d) {
  if (Array.isArray(d)) { for (let i = d.length - 1; i >= 0; i--) if (solid(d[i])) return endsInComment(d[i]); return false }
  return typeof d === 'object' && (d.t === 'c' || (d.d !== undefined && d.t !== 'alt' && endsInComment(d.d)))
}
const joinDoc = (sep, xs) => xs.flatMap((x, i) => i ? [sep, x] : [x])

// ---- tokens to documents ---------------------------------------------------
function builder(tree, width) {
  const T = tree.toks
  const v = k => T[k]?.v, kw = (k, w) => T[k]?.k === 'kw' && T[k].v === w
  let skipLead = -1, skipTrail = -1

  function atom(k) {
    const t = T[k], out = []
    if (t.lead.length && k !== skipLead) out.push({ t: 'c', own: true, c: t.lead })
    out.push({ t: 'a', k })
    if (t.trail.length && k !== skipTrail) out.push({ t: 'c', c: t.trail })
    return out.length > 1 ? out : out[0]
  }

  const close = k => { const o = v(k) === '(' ? ')' : ']', q = v(k); let d = 0; for (let i = k; i < T.length; i++) { if (v(i) === q) d++; else if (v(i) === o && --d === 0) return i } return T.length - 1 }
  /** Positions in a..b at depth 0 for which f holds. */
  function top(a, b, f) {
    const r = []
    for (let k = a; k < b; k++) { if (v(k) === '(' || v(k) === '[') { if (f(k)) r.push(k); k = close(k); continue } if (f(k)) r.push(k) }
    return r
  }
  const isUnary = (k, a) => k === a || /^(?:[-+*/&=<>|,;(]|:=|=>|\*\*|\/=|<=|>=|\.\.)$/.test(v(k - 1)) || (T[k - 1].k === 'kw' && v(k - 1) !== 'all')

  function space(k) {                           // blank between token k-1 and k inside a primary?
    const x = v(k - 1), y = v(k)
    if (x === '(' || x === '[' || y === ')' || y === ']' || y === ',' || y === ';') return false
    if (x === '.' || y === '.' || x === "'" || y === "'") return false
    if (x === '**' || y === '**' || x === '<<' || y === '>>') return false
    if ((x === '-' || x === '+') && isUnary(k - 1, -1)) return false
    if (x === '@' || y === '@') return true
    return true
  }

  function primary(a, b) {
    let out = []
    for (let k = a; k < b; k++) {
      const isParen = v(k) === '(' || v(k) === '['
      if (!isParen) { if (k > a && space(k)) out.push(' '); out.push(atom(k)); continue }
      const e = close(k), d = paren(k, e)
      if (k === a || !space(k)) out.push(d)
      else out = [g(out, ind(2, [L, d]))]
      k = e
    }
    return out
  }

  function chain(a, b, cuts, len = () => 1) {   // operands joined by operators, broken before each operator
    const parts = []; let s = a
    cuts.forEach((c, i) => { parts.push([s, c, i ? cuts[i - 1] : -1]); s = c + len(c) })
    parts.push([s, b, cuts[cuts.length - 1]])
    const rest = parts.slice(1).map(([x, y, op]) => [L, ops(op, len(op)), ' ', expr(x, y)])
    return g(expr(parts[0][0], parts[0][1]), ind(2, rest))
  }
  const ops = (k, n) => n === 2 ? [atom(k), ' ', atom(k + 1)] : atom(k)

  function expr(a, b) {
    if (b - a <= 0) return []
    if (b - a === 1) return atom(a)
    if (kw(a, 'if')) return ifExpr(a, b)
    if (kw(a, 'case')) return caseExpr(a, b)
    if (kw(a, 'for')) {
      const c = top(a, b, k => v(k) === '=>')[0]
      if (c) return g(primary(a, c), ' ', atom(c), ind(2, [L, expr(c + 1, b)]))
    }
    let c = top(a, b, k => k > a && T[k].k === 'kw' && /^(and|or|xor)$/.test(v(k)))
    if (c.length) return chain(a, b, c, k => kw(k + 1, 'then') || kw(k + 1, 'else') ? 2 : 1)
    c = top(a, b, k => k > a && (/^(=|\/=|<|<=|>|>=)$/.test(v(k)) || kw(k, 'in') || (kw(k, 'not') && kw(k + 1, 'in'))) && !(kw(k, 'in') && kw(k - 1, 'not')))
    if (c.length) return chain(a, b, c, k => kw(k, 'not') ? 2 : 1)
    c = top(a, b, k => k > a && v(k) === '..')
    if (c.length) return chain(a, b, c)
    c = top(a, b, k => /^[-+&]$/.test(v(k)) && !isUnary(k, a))
    if (c.length) return chain(a, b, c)
    c = top(a, b, k => k > a && (/^[*/]$/.test(v(k)) || kw(k, 'mod') || kw(k, 'rem')))
    if (c.length && c[0] > a) return chain(a, b, c)
    return primary(a, b)
  }

  function ifExpr(a, b) {
    const c = top(a, b, k => k > a && T[k].k === 'kw' && ((v(k) === 'then' && v(k - 1) !== 'and') || v(k) === 'elsif' || (v(k) === 'else' && v(k - 1) !== 'or')))
    const cut = [a, ...c, b], out = []
    for (let i = 0; i < cut.length - 1; i++) { if (i) out.push(L); out.push(atom(cut[i]), ' ', ind(3, expr(cut[i] + 1, cut[i + 1]))) }
    return g(out)
  }
  function caseExpr(a, b) {
    const is = top(a, b, k => kw(k, 'is'))[0], w = top(a, b, k => kw(k, 'when'))
    if (!is || !w.length) return primary(a, b)
    const arms = w.map((k, i) => {
      const end = w[i + 1] ?? b, comma = v(end - 1) === ',' && i < w.length - 1 ? end - 1 : end
      const arrow = top(k, comma, x => v(x) === '=>')[0]
      if (arrow === undefined) return [L, primary(k, comma), comma < end ? atom(comma) : []]
      return [L, g(atom(k), ' ', choices(k + 1, arrow), ' ', atom(arrow), ind(2, [L, expr(arrow + 1, comma)])), comma < end ? atom(comma) : []]
    })
    return g(atom(a), ' ', expr(a + 1, is), ' ', atom(is), ind(2, arms))
  }
  function choices(a, b) {
    const c = top(a, b, k => v(k) === '|')
    if (!c.length) return expr(a, b)
    const out = []; let s = a
    for (const k of [...c, b]) { out.push(expr(s, k)); if (k < b) out.push([L, atom(k), ' ']); s = k + 1 }
    return g(out)
  }

  const flatLen = (a, b) => { let n = 0; for (let k = a; k < b; k++) n += T[k].s.length + (k > a && space(k) ? 1 : 0); return n }
  /** Column padding so that a delimiter lines up over sibling lines. */
  function padding(lens) {
    const max = Math.max(...lens), min = Math.min(...lens)
    return lens.map(n => max - min > 20 || width < 56 ? 0 : max - n)
  }

  function paren(a, e) {
    if (e === a + 1) return [atom(a), atom(e)]
    const cuts = top(a + 1, e, k => v(k) === ',' || v(k) === ';')
    if (T[a + 1].k === 'kw' && /^(if|case|for|declare)$/.test(v(a + 1)) && (v(a + 1) !== 'for' || top(a + 1, e, k => kw(k, 'some') || kw(k, 'all')).length || !cuts.length)) {
      return g(atom(a), al(expr(a + 1, e)), atom(e))
    }
    const el = []; let s = a + 1
    for (const c of [...cuts, e]) { el.push([s, c]); s = c + 1 }
    const mark = el.map(([x, y]) => top(x, y, k => v(k) === ':' || v(k) === '=>')[0])
    const colon = mark.every(m => m !== undefined && v(m) === ':'), arrow = mark.every(m => m !== undefined && v(m) === '=>')
    const pads = el.length > 1 && (colon || arrow) ? padding(el.map(([x], i) => flatLen(x, mark[i]))) : el.map(() => 0)
    const docs = el.map(([x, y], i) => [element(x, y, mark[i], pads[i]), y < e ? atom(y) : []])
    const plain = el.length > 5 && el.every(([x, y]) => y - x <= 2)
    return g(atom(a), al(plain ? fill(docs) : joinDoc(L, docs)), atom(e))
  }
  function element(a, b, m, padN) {
    if (m === undefined) return expr(a, b)
    if (v(m) === '=>') return [choices(a, m), pad(padN), ' ', atom(m), g(ind(2, [L, expr(m + 1, b)]))]
    return [primary(a, m), pad(padN), ' ', atom(m), ' ', typed(m + 1, b)]
  }
  function typed(a, b) {                        // [in out] T [:= default]
    const c = top(a, b, k => v(k) === ':=')[0]
    return c === undefined ? expr(a, b) : [expr(a, c), ' ', atom(c), g(ind(2, [L, expr(c + 1, b)]))]
  }

  // ---- whole lines: declarations, simple statements, block heads -----------
  function aspects(a, b) {                      // with A => X, B
    const cuts = top(a + 1, b, k => v(k) === ',')
    const el = []; let s = a + 1
    for (const c of [...cuts, b]) { el.push([s, c]); s = c + 1 }
    const mark = el.map(([x, y]) => top(x, y, k => v(k) === '=>')[0])
    const lens = el.map(([x], i) => mark[i] === undefined ? -1 : flatLen(x, mark[i])), some = lens.filter(n => n >= 0)
    const pads = some.length > 1 ? padding(some) : some.map(() => 0); let q = 0
    return g(atom(a), ' ', al(joinDoc(L, el.map(([x, y], i) => [element(x, y, mark[i], mark[i] === undefined ? 0 : pads[q++]), y < b ? atom(y) : []]))))
  }

  function line(a, b, opt = {}) {
    const last = b - 1, sLead = skipLead, sTrail = skipTrail
    skipLead = a; skipTrail = last
    const d = content(a, b, opt)
    skipLead = sLead; skipTrail = sTrail
    const tr = T[last].trail
    return [d, tr.length ? { t: 'c', c: tr } : []]
  }

  function content(a, b, { padN = 0 } = {}) {
    let e = b, tail = []
    if (v(b - 1) === ';') { e = b - 1; tail = [atom(b - 1)] }
    if (e === a) return tail
    const w = v(a)
    const isSub = kw(a, 'procedure') || kw(a, 'function') || kw(a, 'entry') || kw(a, 'accept') || kw(a, 'overriding') || (kw(a, 'not') && kw(a + 1, 'overriding')) ||
      (kw(a, 'with') && (kw(a + 1, 'procedure') || kw(a + 1, 'function') || kw(a + 1, 'package')))
    if ((w === 'with' || w === 'use' || (/^(limited|private)$/.test(w) && kw(a + 1, 'with'))) && !isSub) {
      let k = a; const head = []
      while (T[k].k === 'kw') { if (k > a) head.push(' '); head.push(atom(k)); k++ }
      const cuts = top(k, e, x => v(x) === ','), names = []; let s = k
      for (const c of [...cuts, e]) { names.push([primary(s, c), c < e ? atom(c) : []]); s = c + 1 }
      return [g(head, ' ', al(fill(names))), tail]
    }
    // Trailing keyword of a block head.
    const lastKw = T[e - 1].k === 'kw' && /^(is|then|loop|do|record)$/.test(v(e - 1)) && e === b ? e - 1 : null
    if (lastKw !== null) {
      const k = lastKw
      if (k === a) return atom(a)
      if (w === 'if' || w === 'elsif' || w === 'while') return g(atom(a), ' ', al(expr(a + 1, k)), L, atom(k))
      if (kw(k, 'record')) return [decl(a, k), ' ', atom(k)]
      if (w === 'case') return g(atom(a), ' ', al(expr(a + 1, k)), L, atom(k))
      if (T[a + 1]?.v === ':' && T[a].k === 'id' && !isSub) return g(primary(a, k), L, atom(k))
      if (kw(a, 'for') || kw(a, 'loop')) return g(forHead(a, k), L, atom(k))
      const asp = aspectAt(a, k)
      if (asp < 0) return isSub ? g(profile(a, k, true), L, atom(k)) : g(primary(a, k), L, atom(k))
      const force = w === 'package' ? HARD : L
      return g(isSub ? profile(a, k) : primary(a, asp), ind(2, [force, aspects(asp, k)]), force, atom(k))
    }
    if (w === 'when' && v(b - 1) === '=>') return g(atom(a), ' ', al(choices(a + 1, b - 1)), ' ', atom(b - 1))
    if (kw(a, 'end')) return [primary(a, e), tail]
    return [decl(a, e, isSub, padN), tail]
  }

  function forHead(a, k) {
    const c = top(a, k, x => kw(x, 'in') || kw(x, 'of'))[0]
    return c === undefined ? primary(a, k) : g(primary(a, c + 1), ind(2, [L, kw(c + 1, 'reverse') ? [atom(c + 1), ' ', expr(c + 2, k)] : expr(c + 1, k)]))
  }

  function aspectAt(a, e) {
    const c = top(a + 1, e, k => kw(k, 'with') && !(k + 1 < e && /^(private|record)$/.test(v(k + 1))) && !(kw(k + 1, 'null') && kw(k + 2, 'record')))
    // `raise X with "text"` is a message, not an aspect.
    return c.length && v(a) !== 'raise' ? c[c.length - 1] : -1
  }

  function decl(a, e, isSub = false, padN = 0) {
    const asp = aspectAt(a, e), m = asp < 0 ? e : asp
    const main = isSub ? profile(a, m) : mainPart(a, m, padN)
    return asp < 0 ? main : g(main, ind(2, [L, aspects(asp, e)]))
  }

  /** Subprogram profile, optionally completed by `is (expr)`, `is new G (...)`, `is <>` or `renames X`. */
  function profile(a, m, open = false) {
    const asp0 = top(a + 1, m, k => kw(k, 'with') && k > a + 1)[0] ?? m   // head with aspects before `is`
    const c = top(a, asp0, k => kw(k, 'is') || kw(k, 'renames'))[0] ?? asp0
    const r = top(a, c, k => kw(k, 'return'))[0] ?? c
    const pr = top(a, r, k => v(k) === '(')[0]
    const parts = [primary(a, pr ?? r)]
    if (pr !== undefined) parts.push(ind(2, [L, paren(pr, close(pr))]), close(pr) + 1 < r ? [' ', primary(close(pr) + 1, r)] : [])
    if (r < c) parts.push(ind(pr === undefined ? 2 : 3, [L, atom(r), ' ', expr(r + 1, c)]))
    if (c >= asp0) return open ? parts : g(parts)
    return g(g(parts), ' ', atom(c), ind(2, [L, completion(c + 1, asp0)]))
  }
  function completion(a, e) {
    if (kw(a, 'new')) {
      const p = top(a, e, k => v(k) === '(')[0]
      return p === undefined ? primary(a, e) : g(primary(a, p), ind(2, [L, paren(p, close(p))]), close(p) + 1 < e ? [' ', primary(close(p) + 1, e)] : [])
    }
    return expr(a, e)
  }

  function mainPart(a, m, padN) {
    const w = v(a)
    if (T[a].k === 'kw') {
      if (w === 'package' || w === 'type' || w === 'subtype' || w === 'for' || w === 'task' || w === 'protected') {
        const c = top(a, m, k => kw(k, 'is') || kw(k, 'renames') || kw(k, 'use'))[0]
        if (c === undefined || c + 1 >= m) return primary(a, m)
        if (kw(c + 1, 'new') && w === 'package') {
          const p = top(c, m, k => v(k) === '(')[0]
          const head = [primary(a, c + 1), ' ', atom(c + 1)], unit = primary(c + 2, p ?? m)
          const rest = p === undefined ? [] : ind(2, [L, paren(p, close(p))])
          return g({ t: 'alt', head: [head, ' ', unit], d: [head, ' ', unit, rest], or: [head, ind(2, [HARD, unit, rest])], brk: brk([unit, rest]) })
        }
        return g(primary(a, c + 1), ind(2, [L, typeDef(c + 1, m)]))
      }
      if (w === 'return' || w === 'delay') { let k = a + 1; while (kw(k, 'until')) k++; return k < m ? g(primary(a, k), ind(2, [L, expr(k, m)])) : primary(a, m) }
      if (w === 'exit' || w === 'raise') {
        const c = top(a, m, k => kw(k, 'when') || kw(k, 'with'))[0]
        return c === undefined ? primary(a, m) : g(primary(a, c), ind(2, [L, atom(c), ' ', expr(c + 1, m)]))
      }
      if (w === 'when') return primary(a, m)
    }
    const asg = top(a, m, k => v(k) === ':=')[0]
    const col = top(a, asg ?? m, k => v(k) === ':')[0]
    const ren = top(a, m, k => kw(k, 'renames'))[0]
    const left = (x, y) => col === undefined ? primary(x, y) : [names(x, col), pad(padN, true), ' ', atom(col), col + 1 < y ? [' ', typeDef(col + 1, y)] : []]
    if (asg !== undefined) return g(g(left(a, asg)), ' ', atom(asg), ind(2, [L, expr(asg + 1, m)]))
    if (ren !== undefined) return g(left(a, ren), ind(2, [L, atom(ren), ' ', expr(ren + 1, m)]))
    return col === undefined ? expr(a, m) : g(left(a, m))
  }
  function names(a, b) {
    const cuts = top(a, b, k => v(k) === ','), out = []; let s = a
    for (const c of [...cuts, b]) { out.push([primary(s, c), c < b ? atom(c) : []]); s = c + 1 }
    return out.length > 1 ? g(fill(out)) : out[0]
  }
  function typeDef(a, b) {                      // keeps `range A .. B` and `array (...) of T` together
    const c = top(a, b, k => (kw(k, 'range') || kw(k, 'delta') || kw(k, 'digits') || kw(k, 'mod')) && v(k + 1) !== '<>')
    if (!c.length) return kw(a, 'array') || T[a].k === 'kw' ? primary(a, b) : expr(a, b)
    const out = [], cut = [a, ...c.filter(k => k > a), b]
    for (let i = 0; i < cut.length - 1; i++) {
      const isC = c.includes(cut[i]), d = isC ? [atom(cut[i]), ' ', expr(cut[i] + 1, cut[i + 1])] : primary(cut[i], cut[i + 1])
      out.push(i ? [L, d] : d)
    }
    return g(out[0], ind(2, out.slice(1)))
  }

  // ---- blocks --------------------------------------------------------------
  function alignColons(items) {
    const pads = new Map(); let run = []
    const flush = () => { if (run.length > 1) padding(run.map(r => r.n)).forEach((p, i) => pads.set(run[i].it, p)); run = [] }
    for (const it of items) {
      const t = T[it.a]
      if (it.kind !== 'plain' || t.k !== 'id') { flush(); continue }
      if (t.blank || t.lead.length) flush()
      let k = it.a; while (T[k].k === 'id' && v(k + 1) === ',') k += 2
      if (T[k].k === 'id' && v(k + 1) === ':') run.push({ it, n: flatLen(it.a, k + 1) }); else flush()
    }
    flush()
    return pads
  }
  const before = (k, first) => first ? [] : T[k].lead.length ? (T[k].lead[0].blank ? BLANK : HARD) : T[k].blank ? BLANK : HARD
  function leads(k) {
    const t = T[k]
    return t.lead.length ? [{ t: 'c', own: true, c: t.lead }, t.gapBlank ? BLANK : HARD] : []
  }

  function block(items, isFirst) {
    const pads = alignColons(items)
    return items.map((it, i) => {
      const k = it.a0 ?? it.a
      return [before(k, isFirst && i === 0), leads(k), segs(it, pads.get(it))]
    })
  }
  function segs(it, padN) {
    return it.segs.map((s, i) => {
      if (s.items) return s.items.length ? ind(INDENT * s.ind, block(s.items, false)) : []
      const [a, b] = s.line, wrap = d => s.ind ? ind(INDENT * s.ind, d) : d
      if (i === 0) return line(a, b, { padN })
      // Comments ahead of `end`, `else`, `private`, ... belong to the block above when indented deeper.
      const lead = T[a].lead, inner = lead.length && lead[0].col > T[a].col
      if (!lead.length) return wrap([before(a), line(a, b)])
      const gap = T[a].gapBlank ? BLANK : HARD
      return wrap([ind(inner ? INDENT : 0, [before(a), { t: 'c', own: true, c: lead }]), gap, line(a, b)])
    })
  }

  const body = block(tree.items, true)
  if (tree.tail.length) body.push(tree.tail[0].blank ? BLANK : tree.items.length ? HARD : [], { t: 'c', own: true, c: tree.tail })
  return body
}

// ---- layout ----------------------------------------------------------------
function layout(tree, doc, width) {
  const { toks: T, src } = tree
  const out = []                               // { from, to, text, pre }
  let col = 0, pre = '', lineCol = 0, mustBreak = false, fresh = true
  const newline = (n, blank) => { pre = (blank ? '\n\n' : '\n') + ' '.repeat(n); col = n; lineCol = n; mustBreak = false; fresh = true }
  const emit = (from, to, text) => { out.push({ from, to, text, pre: out.length ? pre : pre.replace(/^\n+/, '') }); pre = ''; col += text.length; fresh = false }

  function width1(d, flat) {                    // flat width, or Infinity if it cannot be flat
    if (typeof d === 'string') return d.length
    if (Array.isArray(d)) { let n = 0; for (const x of d) n += width1(x, flat); return n }
    if (d.t === 'c' && !d.own) return 0
    if (d.brk || d.hard || d.t === 'c') return Infinity
    if (d.w !== undefined) return d.w
    return d.w = d.t === 'a' ? T[d.k].s.length : d.t === 'l' ? (d.soft ? 0 : 1) : d.t === 'pad' ? (d.always ? d.n : 0)
      : d.t === 'f' ? width1(d.d) + Math.max(0, d.d.length - 1) : width1(d.d)
  }
  /** Width up to the next possible line break of what follows on the stack. */
  function restWidth(stack) {
    let n = 0
    const firstChunk = d => {                   // width before the first break inside a group
      const walk = x => { if (typeof x === 'string') { n += x.length; return false } if (Array.isArray(x)) return x.some(walk); if (x.t === 'l' || x.t === 'c') return true; if (x.t === 'a') { n += T[x.k].s.length; return false } if (x.t === 'pad') return false; return walk(x.d) }
      return walk(d.d)
    }
    const walk = (d, brkMode) => {              // returns true when a break is reached
      if (typeof d === 'string') { n += d.length; return false }
      if (Array.isArray(d)) return d.some(x => walk(x, brkMode))
      if (d.t === 'l') { if (brkMode || d.hard) return true; n += d.soft ? 0 : 1; return false }
      if (d.t === 'a') { n += T[d.k].s.length; return false }
      if (d.t === 'c') return true
      if (d.t === 'pad') { if (brkMode || d.always) n += d.n; return false }
      if (d.t === 'g' || d.t === 'f') return d.brk ? walk(d.d, true) : d.t === 'g' ? firstChunk(d) : (n += width1(d.d[0] ?? []), d.d.length > 1 || canBreak(d))
      return walk(d.d, brkMode)
    }
    for (let i = stack.length - 1; i >= 0; i--) if (walk(stack[i][2], stack[i][1])) break
    return n
  }
  const canBreak = d => Array.isArray(d) ? d.some(canBreak) : typeof d === 'object' && (d.t === 'l' || (d.d !== undefined && canBreak(d.d)))
  function comment(c, own, base) {
    // Merge consecutive prose lines into paragraphs.
    const paras = []
    for (const x of c) {
      const words = []
      if (!x.verbatim) { const re = /\S+/g; re.lastIndex = 2; let m; while ((m = re.exec(x.text))) words.push({ from: x.from + m.index, to: x.from + m.index + m[0].length, s: m[0] }) }
      const prev = paras[paras.length - 1]
      if (!x.verbatim && prev && prev.words.length && !x.blank && !LIST_MARK.test(words[0].s)) prev.words.push(...words)
      else paras.push({ words, x, blank: x.blank })
    }
    let n = base, inline = false
    if (own) { if (!fresh) newline(base) }
    else {
      const p0 = paras[0], len = p0.words.length ? 2 + p0.words.reduce((s, w) => s + 1 + w.s.length, 1) : p0.x.text.length
      if (paras.length === 1 && !fresh && col + 2 + len <= width) pre = '  ', col += 2, n = col, inline = true
      else { n = lineCol + HANG; const keep = lineCol; newline(n); lineCol = keep }
    }
    const limit = inline ? Infinity : Math.min(width, Math.max(COMMENT_MAX, n + 30))
    const keepCol = own ? n : lineCol
    paras.forEach((p, i) => {
      if (i) newline(n, own && p.blank)
      if (!p.words.length) { emit(p.x.from, p.x.to, p.x.text); return }
      emit(p.x.from, p.x.from + 2, '--'); pre = '  '; col += 2
      p.words.forEach((w, j) => {
        if (j) {
          // A list marker must not start a line, or it would become one on the next pass.
          let need = w.s.length; for (let q = j + 1; q < p.words.length && LIST_MARK.test(p.words[q].s); q++) need += 1 + p.words[q].s.length
          if (!LIST_MARK.test(w.s) && col + 1 + need > limit) { pre = '\n' + ' '.repeat(n) + '--  '; col = n + 4 } else { pre = ' '; col++ }
        }
        emit(w.from, w.to, w.s)
      })
    })
    lineCol = keepCol
    mustBreak = true
  }

  const st = [[0, true, doc]]                   // [indent, break mode, doc]
  while (st.length) {
    const [n, b, d] = st.pop()
    if (typeof d === 'string') { if (!mustBreak && !fresh) { pre += d; col += d.length } continue }
    if (Array.isArray(d)) { for (let i = d.length - 1; i >= 0; i--) st.push([n, b, d[i]]); continue }
    switch (d.t) {
      case 'a': {
        if (mustBreak) newline(n)
        const t = T[d.k]; emit(t.from, t.to, t.k === 'kw' ? t.v : t.s); break
      }
      case 'l':
        if (b || d.hard) { if (!(fresh && !d.hard)) newline(n, d.blank) } else if (!d.soft && !mustBreak && !fresh) { pre += ' '; col++ }
        break
      case 'i': st.push([n + d.n, b, d.d]); break
      case 'al': st.push([mustBreak ? n : col, b, d.d]); break
      case 'pad': if (b || d.always) { pre += ' '.repeat(d.n); col += d.n } break
      case 'g': {
        const w = width1(d.d)
        st.push([n, !(w !== Infinity && col + w + restWidth(st) <= width), d.d]); break
      }
      case 'alt': st.push([n, b, col + width1(d.head) <= width ? d.d : d.or]); break
      case 'f': {
        // Greedy fill: decide each separator on its own.
        if (d.i === undefined) { for (let i = d.d.length - 1; i >= 0; i--) { st.push([n, false, d.d[i]]); if (i) st.push([n, b, { t: 'f', i, d: d.d }]) } break }
        const w = width1(d.d[d.i])
        if (mustBreak || w === Infinity || col + 1 + w + (d.i === d.d.length - 1 ? restWidth(st.slice(0, -1)) : 0) > width) newline(n); else { pre += ' '; col++ }
        break
      }
      case 'c': comment(d.c, d.own, n); break
    }
  }
  return out
}

/** True when the text has no syntax error, so it is safe to lay out. */
export const canFormat = tree => tree.errors.length === 0

/**
 * Edits that lay `src` out for `width` columns: [{ from, to, insert }].
 * Returns null while the source has syntax errors.
 * `keep` is an optional position whose surrounding white space is left alone.
 */
export function formatEdits(src, width = CANONICAL_WIDTH, keep = -1, tree = parse(src)) {
  if (!canFormat(tree)) return null
  const w = Math.max(24, Math.floor(width))
  const pieces = layout(tree, builder(tree, w), w), edits = []
  let at = 0
  const gap = (from, to, insert) => {
    if (src.slice(from, to) === insert) return
    if (keep >= from && keep <= to && /\n/.test(src.slice(from, to)) && keep !== to) return
    edits.push({ from, to, insert })
  }
  for (const p of pieces) {
    gap(at, p.from, p.pre)
    if (src.slice(p.from, p.to) !== p.text) edits.push({ from: p.from, to: p.to, insert: p.text })
    at = p.to
  }
  gap(at, src.length, pieces.length ? '\n' : '')
  return edits
}
export function applyEdits(src, edits) {
  let out = '', at = 0
  for (const e of edits) { out += src.slice(at, e.from) + e.insert; at = e.to }
  return out + src.slice(at)
}
export function format(src, width = CANONICAL_WIDTH) {
  const e = formatEdits(src, width)
  return e ? applyEdits(src, e) : src
}
