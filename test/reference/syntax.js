// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada lexer and block-structure parser.
// This was the page's parser until ada/language/ took over. It only serves test/language.test.mjs: both have to give the same answers.
//
// The parser does not build a full expression tree. It recognises the nesting
// that layout and navigation need: declarations, statements and the blocks
// that contain them. Everything between is a flat token range.

const KEYWORDS = new Set(`abort abs abstract accept access aliased all and array at begin body case
constant declare delay delta digits do else elsif end entry exception exit for function generic goto
if in interface is limited loop mod new not null of or others out overriding package parallel pragma
private procedure protected raise range record rem renames requeue return reverse select separate some
subtype synchronized tagged task terminate then type until use when while with xor`.split(/\s+/))

const OPS = ['=>', '..', '**', ':=', '/=', '>=', '<=', '<<', '>>', '<>']

/** A comment line that must keep its own line break and spacing. */
const VERBATIM = /^--(?:$|(?! )|\s{3,}|.*-{4,}\s*$)/
/** A word that starts a list item, so it may never begin a reflowed line by accident. */
export const LIST_MARK = /^(?:[-*+•]|\(?\w{1,2}[.)])$/

export function lex(src) {
  const toks = [], errors = []
  let i = 0, lineStart = 0, nl = 0            // newlines since the last token or comment
  let codeLineCol = 0, lineHasCode = false    // first code column of the latest line holding code
  let lead = []
  const n = src.length
  const push = (k, from, to) => {
    const s = src.slice(from, to), col = from - lineStart
    if (!lineHasCode) { codeLineCol = col; lineHasCode = true }
    toks.push({ k, s, v: k === 'str' || k === 'char' ? s : s.toLowerCase(), from, to, col,
      blank: nl > 1 || (lead.length > 0 && lead[0].blank), gapBlank: nl > 1, lead, trail: [] })
    lead = []; nl = 0
  }
  while (i < n) {
    const c = src[i]
    if (c === '\n') { nl++; i++; lineStart = i; lineHasCode = false; continue }
    if (c === ' ' || c === '\t' || c === '\r' || c === '\f') { i++; continue }
    if (c === '-' && src[i + 1] === '-') {
      let e = src.indexOf('\n', i); if (e < 0) e = n
      let to = e; while (to > i && /\s/.test(src[to - 1])) to--
      const text = src.slice(i, to), col = i - lineStart
      const com = { from: i, to, col, text, verbatim: VERBATIM.test(text), blank: nl > 1, own: !lineHasCode }
      const last = toks[toks.length - 1]
      const attached = last && !lead.length && (lineHasCode || (nl === 1 && col >= codeLineCol + 8))
      if (attached) last.trail.push(com); else lead.push(com)
      nl = 0; i = e; continue
    }
    if (/[A-Za-z\u00C0-\uFFFF]/.test(c)) {
      let e = i + 1; while (e < n && /[\w\u00C0-\uFFFF]/.test(src[e])) e++
      const w = src.slice(i, e).toLowerCase(), prev = toks[toks.length - 1]
      // Access'Access, Integer'Range, ... : an attribute name is never a keyword.
      push(KEYWORDS.has(w) && !(prev && prev.s === "'") ? 'kw' : 'id', i, e); i = e; continue
    }
    if (/\d/.test(c)) {
      const m = /^\d[\d_]*(?:#[\da-fA-F_.]+#(?:[eE][+-]?\d+)?|(?:\.\d[\d_]*)?(?:[eE][+-]?\d+)?)/.exec(src.slice(i, i + 80))
      push('num', i, i + m[0].length); i += m[0].length; continue
    }
    if (c === '"') {
      let e = i + 1
      for (;;) {
        if (e >= n || src[e] === '\n') { errors.push({ from: i, to: e, msg: 'missing string quote' }); break }
        if (src[e] === '"') { if (src[e + 1] === '"') { e += 2; continue } e++; break }
        e++
      }
      push('str', i, e); i = e; continue
    }
    if (c === "'") {
      const p = toks[toks.length - 1]
      const isTick = p && (p.k === 'id' || p.v === ')' || p.v === ']' || p.v === 'all' || p.k === 'str' || p.k === 'char')
      if (!isTick && src[i + 2] === "'") { push('char', i, i + 3); i += 3; continue }
      push('op', i, i + 1); i++; continue
    }
    const two = src.substr(i, 2)
    if (OPS.includes(two)) { push('op', i, i + 2); i += 2; continue }
    if (/[-+*/&=<>|:;,.()[\]@]/.test(c)) { push('op', i, i + 1); i++; continue }
    errors.push({ from: i, to: i + 1, msg: `illegal character "${c}"` }); i++
  }
  for (const t of toks) codeRuns(t.lead)
  codeRuns(lead)
  return { toks, errors, tail: lead, tailBlank: nl > 1 }
}

/** Commented-out code ("-- " and a statement) keeps its lines; prose ("--  ") is refilled. */
const CODE_LINE = /(?:;|\b(?:then|is|loop|begin|else|record|declare))\s*(?:--.*)?$/i
function codeRuns(list) {
  for (let i = 0; i < list.length;) {
    let j = i; while (j < list.length && (/^-- \S/.test(list[j].text) || (j > i && list[j].verbatim)) && (j === i || !list[j].blank)) j++
    if (j === i) { i++; continue }
    if (list.slice(i, j).some(c => CODE_LINE.test(c.text))) for (let k = i; k < j; k++) list[k].verbatim = true
    i = j
  }
}

class SyntaxErr extends Error { constructor(msg, at) { super(msg); this.at = at } }

/**
 * parse(src) -> { src, toks, tail, items, errors }
 * Item: { kind, a, b, segs, ... } over tokens a..b (b exclusive).
 * segs, in source order: { line: [a, b], ind } or { items, ind }.
 */
export function parse(src) {
  const { toks: T, errors, tail } = lex(src)
  let p = 0
  const v = (k = p) => T[k]?.v
  const isKw = (w, k = p) => T[k]?.k === 'kw' && T[k].v === w
  const fail = (msg, k = p) => { throw new SyntaxErr(msg, Math.min(k, T.length - 1)) }

  /** Index of the first token at depth 0 for which stop() holds, from k on. */
  function scan(k, stop, what) {
    let d = 0
    const start = k
    for (; k < T.length; k++) {
      const t = T[k]
      if (d === 0 && stop(t, k)) return k
      if (t.v === '(' || t.v === '[') d++
      else if (t.v === ')' || t.v === ']') { if (--d < 0) fail(`unexpected "${t.s}"`, k) }
      else if (t.v === ';' && d === 0) fail(`missing ${what}`, k)
      else if (t.k === 'kw' && k > start && BARRIER.has(t.v) && !(d && /^(case|declare|begin|elsif)$/.test(t.v)) &&
        !/^(access|protected|use|all)$/.test(T[k - 1].v))
        fail(d ? 'missing ")"' : `missing ${what}`, k - 1)
    }
    fail(`missing ${what}`, T.length - 1)
  }
  const BARRIER = new Set(['begin', 'loop', 'elsif', 'declare', 'exit', 'procedure', 'function', 'package', 'pragma', 'end', 'case', 'while', 'generic', 'type', 'subtype'])
  const semi = (k, what = '";"') => scan(k, t => t.v === ';', what)
  const simple = (kind, a, end = semi(a + 1)) => { p = end + 1; return { kind, a, b: p, segs: [{ line: [a, p], ind: 0 }] } }

  /** `end [name] ;` or `end if;` */
  function closing(word, name, opener) {
    const a = p
    if (!isKw('end')) fail(p >= T.length ? `missing "end${word ? ' ' + word : name ? ' ' + name : ''};"` : `unexpected "${T[p].s}"`, Math.min(p, T.length - 1))
    p++
    if (word) { if (!isKw(word)) { p = a; fail(`"end ${word};" expected to close "${T[opener].s}"`) } p++ }
    let endName = null
    if (T[p] && v() !== ';') {
      const s = p
      while (T[p] && v() !== ';' && !(T[p].k === 'kw' && T[p].v !== 'record')) p++
      endName = [s, p]
      const got = T.slice(s, p).map(t => t.s).join('')
      if (name && got.toLowerCase() !== name.toLowerCase()) fail(`"end ${name};" expected`, s)
    }
    if (word === 'record' && isKw('with')) p = semi(p)
    if (v() !== ';') fail('missing ";"', Math.max(p - 1, a))
    p++
    return { line: [a, p], ind: 0, endName }
  }

  function seq(stops) {
    const items = []
    while (p < T.length) {
      if (T[p].k === 'kw' && stops.has(v())) break
      const at = p
      try { items.push(item()) } catch (e) {
        if (!(e instanceof SyntaxErr)) throw e
        const t = T[e.at] || T[T.length - 1]
        errors.push({ from: t.from, to: t.to, msg: e.message, after: /^missing/.test(e.message) })
        // Resynchronise after the next semicolon that follows the failure.
        p = Math.max(e.at, at)
        while (p < T.length && v() !== ';' && !(p > at && T[p].k === 'kw' && stops.has(v()))) p++
        if (v() === ';') p++
        if (p === at) p++
        items.push({ kind: 'error', a: at, b: p, segs: [{ line: [at, p], ind: 0 }] })
      }
    }
    return items
  }

  const S = (...w) => new Set(w)
  const STMT_END = S('end', 'exception', 'else', 'elsif', 'when', 'or', 'then')

  /** Handled statement sequence with optional exception part, into segs. */
  function handled(segs) {
    const stmts = seq(STMT_END); segs.push({ items: stmts, ind: 1 })
    if (isKw('exception')) {
      segs.push({ line: [p, p + 1], ind: 0 }); p++
      arms(segs, 1)
    }
    return stmts
  }
  /** `when ... =>` arms. */
  function arms(segs, ind, component = false) {
    const out = []
    if (!isKw('when') && !isKw('end')) fail(`"when" expected`)
    while (isKw('when')) {
      const a = p
      p = scan(p + 1, t => t.v === '=>', '"=>"') + 1
      const items = [], arm = { head: [a, p], items }
      segs.push({ line: [a, p], ind, arm: true })
      items.push(...seq(component ? S('end', 'when') : STMT_END))
      segs.push({ items, ind: ind + 1 }); out.push(arm)
    }
    return out
  }

  function qualified(k) {                       // A.B.C starting at token k -> end index
    if (T[k]?.k !== 'id' && T[k]?.k !== 'str') fail('identifier expected', k)
    k++
    while (v(k) === '.' && (T[k + 1]?.k === 'id' || T[k + 1]?.k === 'str')) k += 2
    return k
  }
  const text = (a, b) => T.slice(a, b).map(t => t.s).join('')

  function item() {
    const a = p, t = T[p]
    if (t.k !== 'kw') {
      if (t.v === '<<') { const k = scan(p + 1, x => x.v === '>>', '">>"'); p = k + 1; return { kind: 'label', a, b: p, segs: [{ line: [a, p], ind: 0 }] } }
      if (t.k !== 'id' && t.k !== 'str' && t.v !== '@') fail(`unexpected "${t.s}"`)
      if (t.k === 'id' && v(p + 1) === ':' && T[p + 2]?.k === 'kw' && /^(loop|while|for|declare|begin)$/.test(v(p + 2))) {
        p += 2; const it = compound(a, t.s); it.label = a; return it
      }
      // Object, number, exception and component declarations, or a statement.
      return simple('plain', a, semi(p))
    }
    switch (t.v) {
      case 'if': case 'case': case 'loop': case 'while': case 'declare': case 'begin': case 'accept': case 'select':
        return compound(a)
      case 'for': {
        let k = p + 1; while (T[k] && !/^(in|of|use|loop|;)$/.test(v(k))) k++
        if (v(k) !== 'use') return compound(a)
        if (v(k + 1) !== 'record') return simple('rep', a)
        const segs = [{ line: [a, k + 2], ind: 0 }]; p = k + 2
        if (isKw('at')) { p = semi(p) + 1; segs[0].line[1] = p }
        segs.push({ items: seq(S('end')), ind: 1 }, closing('record', null, a))
        return { kind: 'rep', a, b: p, segs }
      }
      case 'generic': {
        p++
        const formals = []
        while (p < T.length && !/^(package|procedure|function)$/.test(v())) {
          if (isKw('with') || isKw('type') || isKw('pragma') || isKw('use') || T[p].k === 'id') formals.push(item1(isKw('with') || isKw('type') ? 'formal' : 'plain'))
          else fail('generic formal expected')
        }
        if (p >= T.length) fail('missing "package", "procedure" or "function"', T.length - 1)
        const unit = item()
        unit.generic = { a, formals }
        unit.a0 = a
        unit.segs = [{ line: [a, a + 1], ind: 0 }, { items: formals, ind: 1 }, ...unit.segs]
        return unit
      }
      case 'package': return pkg(a)
      case 'overriding': case 'not':
        if (t.v === 'not') p++
        p++
        return subprogram(a)
      case 'procedure': case 'function': return subprogram(a)
      case 'task': case 'protected': return concurrent(a)
      case 'entry': {
        const k = scan(p + 1, x => x.v === ';' || (x.k === 'kw' && x.v === 'is'), '";"')
        return v(k) === ';' ? simple('entry', a, k) : body(a, k, 'entryBody', T[a + 1].s)
      }
      case 'separate': { const k = scan(p + 1, x => x.k === 'kw', 'unit'); p = k; const it = item(); it.a0 = a; it.segs.unshift({ line: [a, k], ind: 0 }); return it }
      case 'type': {
        const k = scan(p + 1, (x, i) => x.v === ';' || (x.k === 'kw' && x.v === 'record' && v(i - 1) !== 'null'), '";"')
        if (v(k) === ';') return simple('type', a, k)
        const segs = [{ line: [a, k + 1], ind: 0 }]; p = k + 1
        const comps = components(segs, 1)
        const close = closing('record', null, a)
        segs.push(close)
        return { kind: 'type', record: comps, a, b: p, segs }
      }
      case 'return': {
        const k = scan(p + 1, x => x.v === ';' || (x.k === 'kw' && x.v === 'do'), '";"')
        if (v(k) === ';') return simple('return', a, k)
        const segs = [{ line: [a, k + 1], ind: 0 }]; p = k + 1
        handled(segs); segs.push(closing('return', null, a))
        return { kind: 'return', a, b: p, segs }
      }
      case 'private':
        if (/^(package|procedure|function|generic)$/.test(v(p + 1))) {        // a private child unit
          p++; const unit = item(), [first, ...more] = unit.segs; unit.a = a; if (unit.a0 !== undefined) unit.a0 = a
          unit.segs = [first.line ? { ...first, line: [a, first.line[1]] } : first, ...more]; return unit
        }
      // falls through
      case 'with': case 'use': case 'limited': return simple(t.v === 'use' ? 'use' : 'with', a)
      case 'subtype': case 'pragma': return simple(t.v, a)
      case 'null': case 'exit': case 'goto': case 'raise': case 'delay': case 'requeue': case 'abort': case 'terminate':
        return simple(t.v, a, semi(p))
      case 'end': fail('unexpected "end"')
    }
    fail(`unexpected "${t.s}"`)
  }
  const item1 = kind => simple(kind, p, scanFormal(p))
  function scanFormal(a) {                      // formals may contain procedure/package/function/type
    let d = 0
    for (let k = a; k < T.length; k++) {
      if (v(k) === '(') d++; else if (v(k) === ')') d--; else if (v(k) === ';' && !d) return k
    }
    fail('missing ";"', T.length - 1)
  }

  function components(segs, ind) {
    const all = []
    for (;;) {
      const run = seq(S('end', 'case', 'when'))
      if (run.length) { segs.push({ items: run, ind }); all.push(...run) }
      if (!isKw('case')) return all
      const a = p; p = scan(p + 1, t => t.v === 'is', '"is"') + 1
      const inner = [{ line: [a, p], ind: 0 }]
      while (isKw('when')) {
        const w = p; p = scan(p + 1, t => t.v === '=>', '"=>"') + 1
        inner.push({ line: [w, p], ind: 1, arm: true })
        all.push(...components(inner, 2))
      }
      inner.push(closing('case', null, a))
      segs.push({ items: [{ kind: 'variant', a, b: p, segs: inner }], ind })
    }
  }

  function pkg(a) {
    p++
    const isBody = isKw('body'); if (isBody) p++
    const nameA = p, nameB = qualified(p), name = text(nameA, nameB)
    const k = scan(nameB, x => x.v === ';' || (x.k === 'kw' && (x.v === 'is' || x.v === 'renames')), '"is"')
    const info = { name: [nameA, nameB] }
    if (v(k) === 'renames' || (v(k) === 'is' && /^(new|separate)$/.test(v(k + 1)))) {
      const it = simple(v(k) === 'renames' ? 'renaming' : v(k + 1) === 'new' ? 'instance' : 'stub', a, semi(k + 1))
      return Object.assign(it, info, { what: 'package' })
    }
    if (v(k) === ';') fail('missing "is"', k)
    const segs = [{ line: [a, k + 1], ind: 0 }]; p = k + 1
    const decls = seq(isBody ? S('begin', 'end') : S('private', 'end')); segs.push({ items: decls, ind: 1 })
    let priv = null, stmts = null
    if (!isBody && isKw('private')) { segs.push({ line: [p, p + 1], ind: 0 }); p++; priv = seq(S('end')); segs.push({ items: priv, ind: 1 }) }
    if (isBody && isKw('begin')) { segs.push({ line: [p, p + 1], ind: 0 }); p++; stmts = handled(segs) }
    const close = closing(null, name, a); segs.push(close)
    return { kind: isBody ? 'packageBody' : 'package', ...info, a, b: p, segs, decls, priv, stmts, endName: close.endName }
  }

  function subprogram(a) {
    const kw = p; p++
    const nameB = qualified(p), info = { name: [p, nameB], what: T[kw].v }
    const k = scan(nameB, x => x.v === ';' || (x.k === 'kw' && (x.v === 'is' || x.v === 'renames')), '";" or "is"')
    if (v(k) === ';') return Object.assign(simple('subprogram', a, k), info)
    if (v(k) === 'renames') return Object.assign(simple('subprogram', a, semi(k + 1)), info, { renames: true })
    const nx = v(k + 1)
    if (nx === '(' || nx === 'new' || nx === 'abstract' || nx === 'separate' || nx === '<>' || (nx === 'null' && /^(;|with)$/.test(v(k + 2)))) {
      const it = Object.assign(simple(nx === 'new' ? 'instance' : nx === 'separate' ? 'stub' : 'subprogram', a, semi(k + 1)), info)
      if (nx === '(' || nx === 'null') it.complete = true
      return it
    }
    return Object.assign(body(a, k, 'subprogramBody', text(info.name[0], info.name[1])), info)
  }

  function body(a, isAt, kind, name) {
    const segs = [{ line: [a, isAt + 1], ind: 0 }]; p = isAt + 1
    const decls = seq(S('begin', 'end')); segs.push({ items: decls, ind: 1 })
    if (!isKw('begin')) fail(`missing "begin" for "${name}"`, Math.min(p, T.length - 1))
    const beginAt = p
    segs.push({ line: [p, p + 1], ind: 0 }); p++
    const stmts = handled(segs), close = closing(null, name, a); segs.push(close)
    return { kind, a, b: p, segs, decls, stmts, isAt, beginAt, endName: close.endName, endAt: close.line[0] }
  }

  function concurrent(a) {
    const what = v(); p++
    const isBody = isKw('body'), isType = isKw('type'); if (isBody || isType) p++
    const nameB = qualified(p), info = { name: [p, nameB], what, isType }, name = text(p, nameB)
    const k = scan(nameB, x => x.v === ';' || (x.k === 'kw' && x.v === 'is'), '";" or "is"')
    if (v(k) === ';') return Object.assign(simple(what, a, k), info)
    if (v(k + 1) === 'separate') return Object.assign(simple('stub', a, semi(k + 1)), info)
    if (isBody && what === 'task') return Object.assign(body(a, k, 'taskBody', name), info)
    const segs = [{ line: [a, k + 1], ind: 0 }]; p = k + 1
    const decls = seq(S('private', 'end')); segs.push({ items: decls, ind: 1 })
    let priv = null
    if (isKw('private')) { segs.push({ line: [p, p + 1], ind: 0 }); p++; priv = seq(S('end')); segs.push({ items: priv, ind: 1 }) }
    const close = closing(null, name, a); segs.push(close)
    return { kind: isBody ? 'protectedBody' : what, ...info, a, b: p, segs, decls, priv, endName: close.endName }
  }

  function compound(a, label = null) {
    const o = p, w = v(), segs = []
    const head = (from, kw) => { p = scan(p, (t, k) => t.k === 'kw' && t.v === kw && !(kw === 'then' && v(k - 1) === 'and'), `"${kw}"`) + 1; const l = { line: [from, p], ind: 0 }; segs.push(l); return l.line }
    const done = extra => ({ kind: w, a, b: p, segs, ...extra })
    if (w === 'if') {
      p++; head(a, 'then'); segs.push({ items: seq(STMT_END), ind: 1 })
      while (isKw('elsif')) { const e = p; p++; head(e, 'then'); segs.push({ items: seq(STMT_END), ind: 1 }) }
      if (isKw('else')) { segs.push({ line: [p, p + 1], ind: 0 }); p++; segs.push({ items: seq(STMT_END), ind: 1 }) }
      segs.push(closing('if', null, o)); return done()
    }
    if (w === 'case') { p++; head(a, 'is'); arms(segs, 1); segs.push(closing('case', null, o)); return done() }
    if (w === 'loop' || w === 'while' || w === 'for') {
      const h = head(a, 'loop'); segs.push({ items: seq(STMT_END), ind: 1 })
      segs.push(closing('loop', label, o)); return done({ head: h, for: w === 'for' ? o + 1 : null })
    }
    if (w === 'declare' || w === 'begin') {
      let decls = []
      if (w === 'declare') { p++; segs.push({ line: [a, p], ind: 0 }); decls = seq(S('begin', 'end')); segs.push({ items: decls, ind: 1 }); if (!isKw('begin')) fail('missing "begin"') }
      segs.push({ line: [w === 'declare' ? p : a, p + 1], ind: 0 }); p++
      const stmts = handled(segs); segs.push(closing(null, label, o)); return { ...done({ decls, stmts }), kind: 'declare' }
    }
    if (w === 'accept') {
      const k = scan(p + 1, t => t.v === ';' || (t.k === 'kw' && t.v === 'do'), '";"')
      if (v(k) === ';') return simple('accept', a, k)
      segs.push({ line: [a, k + 1], ind: 0 }); p = k + 1; handled(segs); segs.push(closing(null, T[o + 1].s, o)); return done()
    }
    // select
    p++; segs.push({ line: [a, p], ind: 0 })
    for (;;) {
      if (isKw('when')) { const w2 = p; p = scan(p + 1, t => t.v === '=>', '"=>"') + 1; segs.push({ line: [w2, p], ind: 1 }) }
      segs.push({ items: seq(STMT_END), ind: 1 })
      if (isKw('or') || isKw('else')) { segs.push({ line: [p, p + 1], ind: 0 }); p++; continue }
      if (isKw('then')) { segs.push({ line: [p, p + 2], ind: 0 }); p += 2; continue }
      break
    }
    segs.push(closing('select', null, o)); return done()
  }

  let items = []
  if (T.length) {
    items = seq(new Set())
  }
  // Two operands in a row: what is missing between them is a semicolon, or an operator.
  if (!errors.length) for (let k = 1, d = 0; k < T.length; k++) {
    const x = T[k - 1], y = T[k]
    if (x.v === '(') d++; else if (x.v === ')') d--; else if (x.v === ';') d = 0
    const ends = /^(id|num|str|char)$/.test(x.k) || x.v === ')' || (x.v === 'null' && x.k === 'kw' && T[k - 2]?.v !== 'not')
    const starts = /^(id|num|str|char)$/.test(y.k) || (y.k === 'kw' && /^(null|raise|delay|goto|pragma)$/.test(y.v))
    if (ends && starts) errors.push({ from: x.from, to: x.to, msg: d > 0 ? 'missing operator or ","' : 'missing ";"', after: true })
  }
  if (!errors.length) {                          // ( [ ) ]
    const open = []
    for (const t of T) { if (t.k !== 'op') continue; if (t.v === '(' || t.v === '[') open.push(t); else if ((t.v === ')' || t.v === ']') && open.pop()?.v !== (t.v === ')' ? '(' : '[')) { errors.push({ from: t.from, to: t.to, msg: `unexpected "${t.s}"`, after: false }); break } }
    const t = open.pop(); if (!errors.length && t) errors.push({ from: t.from, to: t.to, msg: `missing "${t.v === '(' ? ')' : ']'}"`, after: false })
  }
  errors.sort((x, y) => x.from - y.from)
  return { src, toks: T, tail, items, errors }
}

export const lineOf = (src, pos) => { let n = 1; for (let i = src.indexOf('\n'); i >= 0 && i < pos; i = src.indexOf('\n', i + 1)) n++; return n }
export const isKeyword = w => KEYWORDS.has(w.toLowerCase())
export const isIdentifier = w => /^[A-Za-z](?:_?[A-Za-z0-9])*$/.test(w) && !isKeyword(w)
export { KEYWORDS }
