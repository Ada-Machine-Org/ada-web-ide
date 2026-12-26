// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada lexer and block-structure parser. They are written in Ada (ada/language/); this turns their answers into objects.
//
// The parser does not build a full expression tree. It recognises the nesting
// that layout and navigation need: declarations, statements and the blocks
// that contain them. Everything between is a flat token range.
import { load } from '../core/ada.js'

export const language = await load('language')
const enc = new TextEncoder()
/** Calls the module with a text: { value, ints }. Positions in the answer are indexes into the JavaScript string. */
export function ask(name, src, args = null) { const r = language.exchange(name, args, enc.encode(src)); return { value: r.value, ints: new Int32Array(r.data.buffer) } }

const KIND = ['kw', 'id', 'num', 'str', 'char', 'op']
const ITEM = ['error', 'label', 'plain', 'rep', 'formal',
  'package', 'packageBody', 'renaming', 'instance', 'stub', 'subprogram', 'subprogramBody', 'entry', 'entryBody',
  'task', 'taskBody', 'protected', 'protectedBody',
  'type', 'subtype', 'variant', 'with', 'use', 'pragma',
  'return', 'null', 'exit', 'goto', 'raise', 'delay', 'requeue', 'abort', 'terminate',
  'if', 'case', 'loop', 'while', 'for', 'declare', 'accept', 'select']
const ROLE = [null, 'decls', 'priv', 'stmts', 'formals'], NAMED = /^(renaming|instance|stub|subprogram|subprogramBody|package|packageBody|task|taskBody|protected|protectedBody)$/

const errorsOf = list => list.map(([from, to, msg, after]) => after === undefined ? { from, to, msg } : { from, to, msg, after })

/** Tokens { k, s, v, from, to, col, blank, gapBlank, lead, trail }; v is s in lower case, except in strings and characters. */
class Reader {
  constructor(src, ints) { this.src = src; this.d = ints; this.p = 0; this.all = [] }
  tokens() {
    const { src, d } = this, coms = new Array(d[0]), toks = []; let p = 1, c = 0
    for (let i = 0; i < coms.length; i++, p += 4) { const f = d[p + 3]; coms[i] = { from: d[p], to: d[p + 1], col: d[p + 2], text: src.slice(d[p], d[p + 1]), verbatim: !!(f & 1), blank: !!(f & 2), own: !!(f & 4) } }
    for (let n = d[p++]; n > 0; n--, p += 6) {
      const from = d[p], to = d[p + 1], f = d[p + 3], s = src.slice(from, to), a = d[p + 4], b = d[p + 5], k = KIND[f >> 2]
      toks.push({ k, s, v: k === 'str' || k === 'char' ? s : s.toLowerCase(), from, to, col: d[p + 2], blank: !!(f & 1), gapBlank: !!(f & 2), lead: a ? coms.slice(c, c + a) : [], trail: b ? coms.slice(c + a, c + a + b) : [] })
      c += a + b
    }
    this.p = p; return { toks, tail: coms.slice(c) }
  }
  items(toks) {
    const { d } = this, list = []
    for (let n = d[this.p++]; n > 0; n--) {
      const kind = ITEM[d[this.p++]], f = d[this.p++], on = i => f >> i & 1, pair = () => [d[this.p++], d[this.p++]]
      const it = { kind, a: d[this.p++], b: d[this.p++] }; this.all.push(it)
      const generic = on(0) && { a: d[this.p++], formals: [] }
      if (generic) it.generic = generic
      if (on(4)) it.a0 = d[this.p++]
      if (on(6)) it.name = pair()
      const what = d[this.p++]
      if (on(1)) it.complete = true
      if (on(2)) it.renames = true
      if (on(7)) { it.isAt = d[this.p++]; it.beginAt = d[this.p++]; it.endAt = d[this.p++] }
      if (on(8)) it.head = pair()
      if (/^(package|packageBody|declare)$/.test(kind)) it.stmts = kind === 'declare' ? [] : null
      if (kind === 'package' || kind === 'packageBody') it.priv = null
      if (kind === 'declare') it.decls = []
      it.segs = []
      for (let m = d[this.p++]; m > 0; m--) {
        const g = d[this.p++], ind = d[this.p++]
        if (g & 1) {
          const items = this.items(toks), role = ROLE[g >> 3]; it.segs.push({ items, ind })
          if (role === 'formals') generic.formals = items; else if (role) it[role] = items
        } else {
          const seg = { line: pair(), ind }; if (g & 2) seg.arm = true
          if (g & 4) { const e = pair(); seg.endName = e[0] < 0 ? null : e }
          it.segs.push(seg)
        }
      }
      const last = it.segs.at(-1)
      if (what >= 0 && !/^package/.test(kind)) it.what = toks[what].v
      if (on(9)) { it.isType = !!on(3); if (it.decls && kind !== 'taskBody') it.priv ??= null }
      if (NAMED.test(kind) && it.decls || kind === 'entryBody') it.endName = last.endName
      if (/^(loop|while|for)$/.test(kind)) it.for = kind === 'for' ? it.a + (on(5) ? 3 : 1) : null
      if (on(5)) it.label = it.a
      if (kind === 'type' && last.endName !== undefined) it.record = components(it.segs)
      list.push(it)
    }
    return list
  }
}
/** The components of a record, those of its variants included. */
const components = segs => segs.flatMap(s => s.items ? s.items.flatMap(x => x.kind === 'variant' ? components(x.segs) : [x]) : [])

/** lex(src) -> { toks, errors, tail } */
export function lex(src) {
  const { value, ints } = ask('lex', src), { toks, tail } = new Reader(src, ints).tokens()
  return { toks, errors: errorsOf(value), tail }
}

/**
 * parse(src) -> { src, toks, tail, items, errors }
 * Item: { kind, a, b, segs, ... } over tokens a..b (b exclusive).
 * segs, in source order: { line: [a, b], ind } or { items, ind }.
 */
export const parse = src => read('parse', src).tree
/** The tree, all its items in the order of the text, and what else the call answers: from index p of ints on, and the slot if the module keeps the text. */
export function read(call, src, args = null) {
  const { value, ints } = ask(call, src, args), [slot, errors] = call === 'text' ? value : [0, value], r = new Reader(src, ints), { toks, tail } = r.tokens(), items = r.items(toks)
  return { tree: { src, toks, tail, items, errors: errorsOf(errors) }, all: r.all, ints, p: r.p, slot }
}

export const KEYWORDS = new Set(language.call('keywords'))
export const isKeyword = w => KEYWORDS.has(w.toLowerCase())
export const isIdentifier = w => /^[A-Za-z](?:_?[A-Za-z0-9])*$/.test(w) && !isKeyword(w)
