// SPDX-License-Identifier: AGPL-3.0-or-later
// Symbol model: declarations, scopes and name resolution over parsed units.
//
// A World is the set of units one target sees: the portable packages, that
// target's variant of Board, and the crates' specs. Resolution runs once per
// selected target, so "undefined on the Uno only" is a normal answer.
import { parse } from './syntax.js'

const STANDARD = new Set(`ascii long_long_long_integer integer natural positive boolean true false character string float duration
long_integer long_long_integer short_integer short_short_integer long_float long_long_float short_float
wide_character wide_string wide_wide_character wide_wide_string constraint_error program_error storage_error
tasking_error universal_integer standard`.split(/\s+/))
const PREDEFINED = new Set(['ada', 'system', 'interfaces', 'gnat', 'standard'])

export class Sym {
  constructor(o) { Object.assign(this, o) }
  get lower() { return this.name.toLowerCase() }
}
class Scope {
  constructor(owner, parent, a, b) { this.owner = owner; this.parent = parent; this.a = a; this.b = b; this.decls = new Map(); this.uses = []; this.all = [] }
  add(s) { const l = this.decls.get(s.lower); l ? l.push(s) : this.decls.set(s.lower, [s]); this.all.push(s); s.scope = this }
}

/** Declaration pass over one compilation unit. Independent of every other unit. */
export function declare(src, meta) {
  const tree = parse(src), T = tree.toks
  const unit = { ...meta, src, tree, scopes: [], scopeAt: new Array(T.length), declAt: new Map(), withs: [], symbols: [], endNames: [], name: null, root: null, main: null }
  const v = k => T[k]?.v
  const ctx = scopeNew(null, null, 0, T.length)
  unit.context = ctx

  function scopeNew(owner, parent, a, b) { const s = new Scope(owner, parent, a, b); unit.scopes.push(s); return s }
  function sym(kind, tok, scope, o = {}) {
    const s = new Sym({ kind, name: T[tok].s, unit, tok, from: T[tok].from, to: T[tok].to, ...o })
    unit.declAt.set(tok, s); unit.symbols.push(s); if (scope) scope.add(s); return s
  }
  const close = k => { let d = 0; for (let i = k; i < T.length; i++) { if (v(i) === '(') d++; else if (v(i) === ')' && --d === 0) return i } return T.length - 1 }
  const find = (a, b, f) => { for (let k = a; k < b; k++) { if (f(k)) return k; if (v(k) === '(') k = close(k) } return -1 }

  /** `A, B : in out T := E` over tokens a..b (without the semicolon). */
  function object(a, b, scope, kind, extra = {}) {
    const names = []; let k = a
    for (;;) { if (T[k]?.k !== 'id') return []; names.push(k); if (v(k + 1) === ',') k += 2; else break }
    if (v(k + 1) !== ':') return []
    let t = k + 2, mode = '', constant = false
    const asp = find(t, b, i => v(i) === 'with'), lim = asp < 0 ? b : asp
    while (/^(in|out|constant|aliased)$/.test(v(t))) { if (v(t) === 'constant') constant = true; else if (v(t) !== 'aliased') mode += (mode ? ' ' : '') + v(t); t++ }
    const asg = find(t, lim, i => v(i) === ':='), ren = find(t, lim, i => v(i) === 'renames')
    const te = [asg, ren].filter(i => i >= 0).concat(lim).sort((x, y) => x - y)[0]
    const isExc = v(t) === 'exception'
    return names.map(n => sym(isExc ? 'exception' : kind, n, scope, { type: t < te && !isExc ? [t, te] : null, mode: mode || 'in', constant: constant || (kind === 'param' && !/out/.test(mode)), init: asg >= 0 ? [asg + 1, lim] : null, ...extra }))
  }
  function params(open, scope) {                 // ( ... ; ... )
    const e = close(open), out = []
    let s = open + 1
    while (s < e) { let k = find(s, e, i => v(i) === ';'); if (k < 0) k = e; out.push(...object(s, k, scope, 'param')); s = k + 1 }
    return out
  }

  function decls(items, scope, o = {}) { for (const it of items || []) decl(it, scope, o) }

  function decl(it, scope, o = {}) {
    const { a, b } = it, unitLevel = o.library
    if (it.generic) {
      // Formals are visible inside the unit and at the instantiation.
      it.formals = scopeNew(null, scope, it.generic.a, it.b)
      for (const f of it.generic.formals) formal(f, it.formals)
      if (unitLevel) it.formals.around = unit
      o = { ...o, formals: it.formals.all.slice(), scope: it.formals }
    }
    const inner = o.scope || scope, target = unitLevel ? null : scope
    const nameTok = it.name ? it.name[1] - 1 : a
    const common = { item: it, private: o.private, formals: o.formals, generic: !!it.generic }
    const nested = parent => { const s = scopeNew(parent, inner, a, b); parent.body = s; return s }
    switch (it.kind) {
      case 'package': case 'packageBody': {
        const s = sym('package', nameTok, target, { ...common, part: it.kind === 'package' ? 'spec' : 'body' })
        const sc = nested(s); s.members = sc
        decls(it.decls, sc); decls(it.priv, sc, { private: true }); stmts(it.stmts, sc)
        if (it.endName) unit.endNames.push([it.endName[1] - 1, s])
        s.full = T.slice(...it.name).map(t => t.s).join(''); return s
      }
      case 'instance': case 'renaming': {
        const k = find(a, b, i => v(i) === 'is' || v(i) === 'renames')
        const s = sym(it.what === 'package' ? 'package' : 'subprogram', nameTok, target, { ...common, instance: it.kind === 'instance', target: v(k) === 'is' ? k + 2 : k + 1, function: it.what === 'function', params: [] })
        s.full = T.slice(...it.name).map(t => t.s).join(''); return s
      }
      case 'stub': return sym(it.what === 'package' ? 'package' : 'subprogram', nameTok, target, common)
      case 'subprogram': case 'subprogramBody': case 'entry': case 'entryBody': {
        const n = it.name ? nameTok : a + 1
        const s = sym('subprogram', n, target, { ...common, function: it.what === 'function', entry: /^entry/.test(it.kind), part: /Body$/.test(it.kind) ? 'body' : 'spec', complete: it.complete, params: [] })
        const sc = nested(s); let k = n + 1
        s.full = it.name ? T.slice(...it.name).map(t => t.s).join('') : T[n].s
        if (it.kind === 'entryBody' && v(k) === '(' && v(k + 1) === 'for') k = close(k) + 1
        if (v(k) === '(') { s.params = params(k, sc); k = close(k) + 1 }
        s.params.forEach((p, i) => { p.of = s; p.index = i })
        if (v(k) === 'return') { let e = k + 1; while (e < b && !(T[e].k === 'kw' && /^(is|with|renames)$/.test(v(e))) && v(e) !== ';') e++; s.type = [k + 1, e] }
        s.profileEnd = k; s.abstract = find(k, b, i => v(i) === 'abstract') >= 0 && it.complete !== false && !/Body$/.test(it.kind)
        decls(it.decls, sc); stmts(it.stmts, sc)
        if (it.endName) unit.endNames.push([it.endName[1] - 1, s])
        return s
      }
      case 'task': case 'protected': case 'taskBody': case 'protectedBody': {
        const s = sym(it.what, nameTok, target, { ...common, part: /Body$/.test(it.kind) ? 'body' : 'spec' })
        const sc = nested(s); s.members = sc
        if (v(nameTok + 1) === '(') params(nameTok + 1, sc)
        decls(it.decls, sc); decls(it.priv, sc, { private: true }); stmts(it.stmts, sc)
        if (it.endName) unit.endNames.push([it.endName[1] - 1, s])
        return s
      }
      case 'type': case 'subtype': {
        const s = sym('type', a + 1, target, { ...common, subtype: it.kind === 'subtype' })
        const sc = nested(s)
        let k = a + 2; if (v(k) === '(') { for (const d of params(k, sc)) d.kind = 'component'; k = close(k) + 1 }
        if (v(k) === 'is') {
          s.def = [k + 1, it.record ? it.segs[0].line[1] : b - 1]
          if (v(k + 1) === '(' && it.kind === 'type') for (let i = k + 2, e = close(k + 1); i < e; i += 2) if (T[i].k === 'id' || T[i].k === 'char') sym('literal', i, target, { ofType: s, private: o.private })
        }
        if (it.record) { for (const c of it.record) if (c.kind === 'plain') object(c.a, c.b - 1, sc, 'component', { item: c, of: s }) }
        s.members = sc; return s
      }
      case 'plain': return object(a, b - 1, target || scope, o.kind || 'object', common)[0]
      case 'use': scope.uses.push([a, b]); return
    }
  }
  function formal(f, scope) {
    const { a, b } = f
    if (v(a) === 'type') return sym('type', a + 1, scope, { item: f, formal: true, def: (k => k < 0 ? null : [k + 1, b - 1])(find(a, b, i => v(i) === 'is')) })
    if (v(a) === 'with') {
      const w = v(a + 1), n = a + 2
      if (w === 'package') { const k = find(a, b, i => v(i) === 'is'); return sym('package', n, scope, { item: f, formal: true, instance: true, target: k + 2 }) }
      const s = sym('subprogram', n, scope, { item: f, formal: true, function: w === 'function', params: [], part: 'spec' })
      const sc = scopeNew(s, scope, n + 1, b); let k = n + 1
      if (v(k) === '(') { s.params = params(k, sc); s.params.forEach((p, i) => { p.of = s; p.index = i }); k = close(k) + 1 }
      if (v(k) === 'return') { let e = k + 1; while (T[e].k !== 'kw' && v(e) !== ';') e++; s.type = [k + 1, e] }
      return s
    }
    object(a, b - 1, scope, 'object', { item: f, formal: true, constant: true })
  }
  function stmts(items, scope) {
    for (const it of items || []) {
      if (it.label !== undefined) sym('label', it.label, scope, { item: it })
      let sc = scope
      if (it.kind === 'declare') { sc = scopeNew(null, scope, it.a, it.b); decls(it.decls, sc) }
      if (it.kind === 'for') { sc = scopeNew(null, scope, it.a, it.b); const n = it.for; if (T[n]?.k === 'id') sym('object', n, sc, { item: it, constant: true, loop: true, type: v(n + 1) === ':' ? [n + 2, find(n, it.b, i => v(i) === 'of')] : null }) }
      if (it.kind === 'return' && T[it.a + 1]?.k === 'id' && v(it.a + 2) === ':') { sc = scopeNew(null, scope, it.a, it.b); object(it.a + 1, it.segs[0].line[1] - 1, sc, 'object', { item: it }) }
      for (const s of it.segs) if (s.items && s.items !== it.decls) stmts(s.items, sc)
    }
  }

  // Context clauses, then the unit itself.
  for (const it of tree.items) {
    if (it.kind === 'with') {
      let k = it.a; while (T[k].k === 'kw') k++
      for (let s = k; k < it.b; k++) if (v(k) === ',' || v(k) === ';') { unit.withs.push({ name: T.slice(s, k).map(t => t.s).join(''), a: s, b: k, item: it }); s = k + 1 }
    } else if (it.kind === 'use') ctx.uses.push([it.a, it.b])
    else if (it.kind !== 'pragma' && it.kind !== 'error' && !unit.main) {
      const s = decl(it, ctx, { library: true })
      if (s) { unit.main = s; unit.root = s.body || ctx; unit.name = s.full || s.name; unit.item = it }
    }
  }
  // Profiles of callback types: access procedure (Pin : Natural).
  for (let k = 2; k < T.length; k++) if (/^(procedure|function)$/.test(v(k)) && v(k + 1) === '(' && (v(k - 1) === 'access' || (v(k - 1) === 'protected' && v(k - 2) === 'access'))) {
    const e = close(k + 1); let outer = ctx; for (const s of unit.scopes) if (s.a <= k && s.b >= e) outer = s
    params(k + 1, scopeNew(null, outer, k, e + 1)).forEach(p => { p.callback = true })
  }
  // `when E : others =>` declares E for its handler.
  for (let k = 1; k < T.length; k++) if (v(k) === 'when' && T[k + 1]?.k === 'id' && v(k + 2) === ':') {
    let outer = ctx; for (const s of unit.scopes) if (s.a <= k && s.b > k) outer = s
    const sc = scopeNew(null, outer, k, outer.b); for (const s of unit.scopes) if (s !== sc && s.parent === outer && s.a > k) s.parent = sc
    sym('object', k + 1, sc, { constant: true, loop: true, handler: true, item: null })
  }
  // Quantified expressions and iterated associations introduce a name inside their parentheses.
  for (let k = 1; k < T.length; k++) {
    if (v(k) !== 'for' || !/^[(,]$/.test(v(k - 1))) continue
    const n = /^(all|some)$/.test(v(k + 1)) ? k + 2 : k + 1
    if (T[n]?.k !== 'id') continue
    let e = k, d = 0; for (; e < T.length; e++) { if (v(e) === '(') d++; else if (v(e) === ')' && --d < 0) break; if (v(e) === ';' && d <= 0) break }
    let outer = ctx; for (const s of unit.scopes) if (s.a <= k && s.b >= e) outer = s
    const sc = scopeNew(null, outer, k, e); sc.add(new Sym({ kind: 'object', name: T[n].s, unit, tok: n, from: T[n].from, to: T[n].to, constant: true, loop: true }))
    unit.declAt.set(n, sc.all[0]); unit.symbols.push(sc.all[0])
  }
  unit.scopes.slice().sort((x, y) => x.a - y.a || y.b - x.b).forEach(s => { for (let k = s.a; k < s.b; k++) unit.scopeAt[k] = s })
  return unit
}

export class World {
  /** @param units units visible to one target; @param target { id, name } */
  constructor(units, target) {
    this.target = target; this.specs = new Map(); this.bodies = new Map(); this.units = units; this.cache = new Map(); this.busy = new Set()
    for (const u of units) if (u.name) {
      const m = u.part === 'body' && u.main.kind === 'package' ? this.bodies : u.main.part === 'body' && this.specs.has(u.name.toLowerCase()) ? this.bodies : this.specs
      if (!m.has(u.name.toLowerCase())) m.set(u.name.toLowerCase(), u)
    }
    this.unsure = new Set(); this.deep = new Set(); this.pair()
  }

  /** Link declarations in specs with their completions in bodies. */
  pair() {
    this.canon = new Map(); this.completion = new Map()
    const link = (d, c) => {
      this.canon.set(c, d); this.completion.set(d, c)
      d.params?.forEach((p, i) => { if (c.params?.[i]?.lower === p.lower) this.canon.set(c.params[i], p) })
    }
    // Overloads belong to the body with the same types; names alone decide only where that leaves no choice.
    const mark = (s, r) => r ? s.unit.tree.toks.slice(...r).filter((t, i, l) => t.v !== '.' && l[i + 1]?.v !== '.').map(t => t.v).join(' ') : ''
    const exact = (x, y) => x.params.every((p, i) => mark(p, p.type) === mark(y.params[i], y.params[i].type)) && mark(x, x.type) === mark(y, y.type)
    const same = (x, y) => x.lower === y.lower && !!x.function === !!y.function && x.params?.length === y.params?.length &&
      x.params.every((p, i) => p.lower === y.params[i].lower)
    // A private or incomplete type and its full declaration are one type; so are deferred constants.
    const views = scope => {
      for (const l of scope?.decls.values() || []) if (l.length > 1) for (let i = 1; i < l.length; i++) {
        const p = l[0], f = l[i], T = p.unit.tree.toks
        if (p.kind === 'type' && f.kind === 'type' && !this.completion.has(p) && (!p.def || T.slice(...p.def).some(t => t.v === 'private'))) { link(p, f); for (const m of f.members?.all || []) { const q = p.members?.decls.get(m.lower)?.[0]; if (q) this.canon.set(m, q) } }
        else if (p.kind === 'object' && f.kind === 'object' && p.constant && !p.init && f.init && !this.completion.has(p)) link(p, f)
      }
      for (const s of scope?.all || []) if (s.kind === 'package' && s.members) views(s.members)
    }
    const match = (specScope, bodyScope) => {
      if (!bodyScope) return
      for (const pass of [exact, () => true]) for (const c of bodyScope.all) {
        const expr = c.part === 'spec' && c.complete      // expression function or null procedure as completion
        if (pass === exact && c.kind === 'type') { const d = specScope?.decls.get(c.lower)?.[0]; if (d?.kind === 'type' && !d.def && !this.completion.has(d)) link(d, c) }
        if ((c.part !== 'body' && !expr) || this.canon.has(c)) continue
        const l = [...(specScope?.all || []), ...bodyScope.all].filter(x => x !== c && !x.complete && !x.abstract && x.part === 'spec' && x.kind === c.kind && !this.completion.has(x) && (c.kind === 'subprogram' ? same(x, c) && pass(x, c) : x.lower === c.lower))
        if (l.length === 1 || (l.length && pass === exact)) link(l[0], c)
      }
      for (const c of bodyScope.all) {
        if (c.part !== 'body' && !(c.part === 'spec' && c.complete)) continue
        const d = this.canon.get(c)
        if (c.kind === 'package' || c.kind === 'protected') match(d?.members, c.members)
        else if (c.body) match(null, c.body)
      }
    }
    for (const u of [...this.specs.values(), ...this.bodies.values()]) views(u.main.members)
    for (const [name, b] of this.bodies) {
      const s = this.specs.get(name)
      if (s) { link(s.main, b.main); if (s.main.members && b.main.members) match(s.main.members, b.main.members) }
    }
    for (const u of this.specs.values()) { if (u.main.kind === 'subprogram' && u.main.body) match(null, u.main.body); else if (u.main.members) match(null, u.main.members) }
  }
  canonical(s) { return this.canon.get(s) || s }

  outer(s) {                                     // enclosing scope, continuing into the spec and parent units
    if (s.parent && !s.around && s.parent !== s.owner?.unit.context) return s.parent
    const u = s.around || s.owner?.unit             // around: the formals of a generic library unit
    if (!u || (s !== u.root && !s.around)) return s.parent && s.parent.parent !== undefined && s.parent !== u?.context ? s.parent : null
    const name = u.name.toLowerCase()
    if (!s.around && this.bodies.get(name) === u && this.specs.get(name) && this.specs.get(name) !== u) return this.specs.get(name).root
    const dot = name.lastIndexOf('.')
    return dot > 0 ? this.specs.get(name.slice(0, dot))?.root || null : null
  }
  *chain(s) {
    const seen = new Set()
    while (s && !seen.has(s)) {
      seen.add(s); yield s
      // A protected, task or nested package body sees its own declaration's private parts.
      const decl = s.owner && s.owner !== s.owner.unit.main && this.canon?.get(s.owner)?.members
      if (decl && decl !== s && !seen.has(decl)) { seen.add(decl); yield decl }
      const g = s.owner && s.owner !== s.owner.unit.main && this.canon?.get(s.owner)?.item?.formals
      if (g && !seen.has(g)) { seen.add(g); yield g }
      const up = this.outer(s)
      if (!up && s.owner?.unit.main?.formals && s === s.owner.unit.root) { const f = s.owner.unit.item.formals; if (f && !seen.has(f)) { seen.add(f); yield f } }
      s = up
    }
  }

  /** Visible declarations of a simple name. */
  lookup(name, scope, unit) {
    const n = name.toLowerCase(), key = scope
    let c = this.cache.get(key); if (!c) this.cache.set(key, c = new Map())
    if (c.has(n)) return c.get(n)
    const r = this.lookup1(n, scope, unit)
    // Corrected after the port: `package P is new N; use P;` asks for N again, to know what P opens up. If that says that N is not declared,
    // P is unknown only for this reason, and N cannot come from it. N used to count as known or not, depending on what was asked first.
    if (r?.[0].opaque && c.has(n) && !c.get(n)) return null
    c.set(n, r); return r
  }
  lookup1(n, scope, unit) {
    for (const s of this.chain(scope)) {
      const d = s.decls.get(n); if (d) return d
      // The unit itself and its generic formals.
      if (s.owner && s.owner.lower === n) return [s.owner]
    }
    if (unit.context.decls.get(n)) return unit.context.decls.get(n)
    for (const pk of this.usedPackages(scope, unit)) { const m = this.member(pk, n); if (m) return m }
    for (const w of this.withed(unit)) if (w === n || w.startsWith(n + '.')) { const u = this.specs.get(n); return u ? [u.main] : [{ opaque: true }] }
    const own = unit.name?.toLowerCase() || ''
    if (own === n || own.startsWith(n + '.')) { const u = this.specs.get(n); if (u) return [u.main] }
    if (STANDARD.has(n)) return [{ opaque: true, standard: true }]
    // Names from a used package whose spec is not here cannot be called undefined.
    return this.opaqueUse(scope, unit) ? [{ opaque: true, guessed: true }] : null
  }
  withed(unit) {
    if (unit.withedIn?.has(this)) return unit.withedIn.get(this)
    const out = new Set(), add = u => u.withs.forEach(w => out.add(w.name.toLowerCase()))
    add(unit)
    const name = unit.name?.toLowerCase() || '', spec = this.specs.get(name)
    if (spec && spec !== unit) add(spec)
    let d = name; while ((d = d.slice(0, Math.max(0, d.lastIndexOf('.'))))) { const p = this.specs.get(d); if (p) add(p); out.add(d) }
    ;(unit.withedIn ??= new WeakMap()).set(this, out)
    return out
  }
  opaqueUse(scope, unit) {
    const has = (uses, u) => uses.some(([a, b]) => {
      const T = u.tree.toks; if (/^(type|all)$/.test(T[a + 1].v)) return false
      for (let k = a + 1; k < b; k++) if (T[k].k === 'id' && T[k - 1].v !== '.') {
        if (this.busy.has(T[k])) continue
        this.busy.add(T[k]); const r = this.nameAt(u, k, u.scopeAt[k] || u.context).last; this.busy.delete(T[k]); if (r?.opaque) return true
      }
      return false
    })
    for (const s of this.chain(scope)) if (has(s.uses, s.owner?.unit || unit) || (s === s.owner?.unit.root && has(s.owner.unit.context.uses, s.owner.unit))) return true
    return has(unit.context.uses, unit)
  }
  usedPackages(scope, unit) {
    const out = [], take = (uses, u, from) => {
      for (const [a, b] of uses) {
        if (u.tree.toks[a + 1].v === 'type' || u.tree.toks[a + 1].v === 'all' || this.busy.has(u.tree.toks[a])) continue
        this.busy.add(u.tree.toks[a])            // names in use clauses must not resolve through themselves
        for (let k = a + 1; k < b; k++) if (u.tree.toks[k].k === 'id' && u.tree.toks[k - 1].v !== '.') { const s = this.nameAt(u, k, from).last; if (s && s.kind === 'package') out.push(s) }
        this.busy.delete(u.tree.toks[a])
      }
    }
    for (const s of this.chain(scope)) { take(s.uses, s.owner?.unit || unit, s); if (s === s.owner?.unit.root) take(s.owner.unit.context.uses, s.owner.unit, s) }
    take(unit.context.uses, unit, scope)
    return out
  }

  /** What a renaming, instance or formal package stands for. */
  follow(s, depth = 0) {
    if (!s || s.opaque || depth > 8 || s.target === undefined || this.deep.has(s)) return s
    this.deep.add(s)
    const r = this.nameAt(s.unit, s.target, s.unit.scopeAt[s.item.a] || s.unit.context, true).last
    this.deep.delete(s)
    return r && r !== s ? this.follow(r, depth + 1) : r
  }
  typeSym(range, unit) {                         // type denoted by a subtype mark
    if (!range) return null
    const T = unit.tree.toks; let k = range[0]
    while (k < range[1] && T[k].k === 'kw' && T[k].v !== 'array') k++
    if (T[k]?.k !== 'id' || this.deep.has(T[k])) return null      // "Climate : Climate.Reading" names itself
    this.deep.add(T[k])
    const r = this.nameAt(unit, k, unit.scopeAt[k] || unit.context).last
    this.deep.delete(T[k])
    return r?.kind === 'type' ? r : null
  }
  baseType(t, depth = 0) {                       // through subtypes and derivations, to the one with structure
    if (t && this.completion.get(t)?.kind === 'type') t = this.completion.get(t)
    if (!t || !t.def || depth > 8) return t
    const T = t.unit.tree.toks, k = t.def[0]
    if (t.subtype || T[k].v === 'new') { const p = this.typeSym(t.def, t.unit); return p && p !== t ? this.baseType(p, depth + 1) : t }
    return t
  }
  typeOf(s) { return s?.type ? this.typeSym(s.type, s.unit) : s?.ofType || null }

  /** Declarations named n selected from s (package, object, call, protected object, ...). */
  member(s, n) {
    if (!s || s.opaque) return [{ opaque: true }]
    const f = this.follow(s)
    if (!f || f.opaque) return [{ opaque: true }]
    if (f.kind === 'package') {
      const m = f.members?.decls.get(n)
      if (m) return m
      if (s.instance || s.formal) { const g = f.formals?.filter(x => x.lower === n); if (g?.length) return g }
      const full = f.full?.toLowerCase()
      if (full && f.unit.main === f) { const c = this.specs.get(full + '.' + n); if (c) return [c.main] }
      return f.unit.tree.errors.length ? [{ opaque: true }] : null
    }
    if (f.kind === 'task' || f.kind === 'protected') return this.canonical(f).members?.decls.get(n) || f.members.decls.get(n) || null
    if (f.kind === 'subprogram' && f.body && !f.type) return f.body.decls.get(n) || null
    if (f.kind === 'type') return [{ opaque: true }]
    const t = this.baseType(this.typeOf(f))
    if (!t) return [{ opaque: true }]
    if (t.members?.all.length) return t.members.decls.get(n) || (t.private || (t.def && t.unit.tree.toks[t.def[0]].v === 'private') ? [{ opaque: true }] : null)
    return [{ opaque: true }]
  }

  /** Resolve the dotted name starting at token k. */
  nameAt(unit, k, scope = unit.scopeAt[k] || unit.context, plain = false) {
    const T = unit.tree.toks, parts = [], skipped = []
    let cands = this.lookup(T[k].s, scope, unit), at = k
    parts.push({ tok: k, syms: cands })
    let cur = cands && this.pick(cands, unit, k)
    parts[0].sym = cur
    while (T[at + 1]?.v === '.' || (!plain && T[at + 1]?.v === '(' && T[this.close(T, at + 1) + 1]?.v === '.')) {
      if (T[at + 1].v === '(') { const e = this.close(T, at + 1); skipped.push([at + 1, e, cur]); at = e }
      const n = at + 2; if (!T[n] || T[n].k !== 'id' && T[n].k !== 'str') break
      if (!cur) { at = n; continue }
      const m = cur.kind === 'package' || !cur.opaque ? this.member(cur, T[n].v) : [{ opaque: true }]
      parts.push({ tok: n, syms: m, from: cur })
      cur = m && this.pick(m, unit, n); parts[parts.length - 1].sym = cur
      at = n
      if (!m) break
    }
    return { parts, last: cur, end: at, skipped }
  }
  close(T, k) { let d = 0; for (; k < T.length; k++) { if (T[k].v === '(') d++; else if (T[k].v === ')' && --d === 0) return k } return T.length - 1 }
  pick(cands, unit, k) {                         // overloads: choose by argument count and names
    if (cands.length === 1) return cands[0]
    const T = unit.tree.toks, own = unit.declAt.get(k); if (own && cands.includes(own)) return own
    const args = T[k + 1]?.v === '(' ? this.args(T, k + 1) : []
    const fits = cands.filter(s => s.kind === 'subprogram' && s.params && args.length <= s.params.length && s.params.filter(p => !p.init).length <= args.length &&
      args.every(x => !x.name || s.params.some(p => p.lower === x.name)))
    let spec = fits.filter(s => s.part !== 'body')
    if (spec.length > 1) { const s = spec.filter(x => args.every((a, i) => this.mayFit(a.name ? x.params.find(p => p.lower === a.name) : x.params[i], unit, a))); if (s.length) spec = s }
    if (new Set((spec.length ? spec : fits).map(s => this.canonical(s))).size > 1) this.unsure.add(T[k])
    return spec[0] || fits[0] || cands.find(s => s.part !== 'body') || cands[0]
  }
  /** Can this argument be meant for the parameter? Only plain mismatches count. */
  mayFit(p, unit, a) {
    if (!p?.type) return true
    const T = unit.tree.toks, s0 = a.name ? a.a + 2 : a.a, PT = p.unit.tree.toks, mark = PT[p.type[1] - 1]?.v, x = T[s0]
    const kind = m => /^(boolean)$/.test(m) ? 'bool' : /^(integer|natural|positive|long_integer|short_integer)$/.test(m) ? 'int' : /^(string)$/.test(m) ? 'str' : /^(character)$/.test(m) ? 'char' : /^(float|long_float|duration)$/.test(m) ? 'real' : null
    let want = kind(mark)
    const pt = this.typeOf(p), base = this.baseType(pt)
    if (base?.def) { const d = base.unit.tree.toks[base.def[0]].v; want = /^(range|mod)$/.test(d) ? 'int' : /^(digits|delta)$/.test(d) ? 'real' : d === '(' ? 'enum' : base.item?.record ? 'record' : null }
    if (!want) return true
    if (a.b - s0 === 1) {
      const got = /^(true|false)$/.test(x.v) ? 'bool' : x.k === 'num' ? (/\./.test(x.s) ? 'real' : 'int') : x.k === 'str' ? 'str' : x.k === 'char' ? 'char' : null
      if (got) return got === want
    }
    if (T[s0].k === 'id' && a.b - s0 <= 3) {
      const last = this.nameAt(unit, s0).last, t = last?.type && last.unit ? this.baseType(this.typeOf(last)) : last?.ofType
      if (t && base) return t === base
      const m = last?.type && last.unit && !t ? kind(last.unit.tree.toks[last.type[1] - 1]?.v) : null; if (m) return m === want && !base
    }
    return true
  }
  args(T, open) {
    const e = this.close(T, open), out = []; let s = open + 1, d = 0
    for (let k = open + 1; k <= e; k++) {
      if (T[k].v === '(') d++; else if (T[k].v === ')' && k < e) d--
      else if ((T[k].v === ',' && !d) || k === e) { if (k > s) out.push({ a: s, b: k, name: T[s].k === 'id' && T[s + 1]?.v === '=>' ? T[s].v : null }); s = k + 1 }
    }
    return out
  }

  /** All identifier occurrences of a unit: token -> symbol, plus problems. */
  resolve(unit) {
    const T = unit.tree.toks, refs = new Map(), problems = [], usedWiths = new Set()
    const report = (tok, msg, o = {}) => problems.push({ from: T[tok].from, to: T[tok].to, msg, tok, ...o })
    const known = new Set()
    const frames = []                            // open parentheses: { callee, type }
    const silent = new Uint8Array(T.length)      // aspects and pragmas: resolve, but do not complain
    const skip = new Uint8Array(T.length)
    for (let k = 0; k < T.length; k++) {
      if (T[k].v === 'pragma') { for (let i = k; i < T.length && T[i].v !== ';'; i++) silent[i] = 1; skip[k + 1] = 1 }
      if (T[k].k === 'kw' && T[k].v === 'with' && k > 0 && T[k - 1].v !== ';' && !/^(package|procedure|function|private|record)$/.test(T[k + 1]?.v) && T[k - 1].v !== 'generic' && !/^(limited|private)$/.test(T[k - 1].v) && !unit.withs.some(w => w.item.a === k)) {
        let d = 0, start = true
        for (let i = k + 1; i < T.length; i++) {
          if (T[i].v === '(') d++; else if (T[i].v === ')' && --d < 0) break
          if (!d && (T[i].v === ';' || (T[i].k === 'kw' && T[i].v === 'is'))) break
          silent[i] = 1; if (start && !d) skip[i] = 1; start = !d && T[i].v === ','
          if (T[i].v === "'" ) skip[i + 1] = 1
        }
      }
      if (T[k].v === "'" && T[k + 1]?.v !== '(') skip[k + 1] = 1
    }
    for (const w of unit.withs) {
      const r = this.specs.get(w.name.toLowerCase()), first = w.name.split('.')[0].toLowerCase()
      if (r) { const segs = w.name.split('.'); for (let i = 0, n = ''; i < segs.length; i++) { n += (i ? '.' : '') + segs[i].toLowerCase(); const u = this.specs.get(n); if (u) refs.set(w.a + i * 2, u.main) } }
      else if (!PREDEFINED.has(first) && !this.opaqueUnits?.has(w.name.toLowerCase()) && !this.opaqueUnits?.has(first)) report(w.b - 1, `no package "${w.name}" in this project or its crates`, { code: 'no-unit', name: w.name, from: T[w.a].from })
      for (let i = w.a; i < w.b; i++) skip[i] = 1
    }
    for (const [tok, s] of unit.declAt) refs.set(tok, s)
    for (const [tok, s] of unit.endNames) refs.set(tok, s)
    if (unit.item?.name) {                       // package A.B is ... end A.B;
      const mark = (a, full) => full.split('.').slice(0, -1).reduce((n, x, i) => { n += (i ? '.' : '') + x.toLowerCase(); const u = this.specs.get(n); if (u) refs.set(a + i * 2, u.main); skip[a + i * 2] = 1; return n }, '')
      mark(unit.item.name[0], unit.name); if (unit.item.endName) mark(unit.item.endName[0], unit.name)
    }

    let expected = null                          // type expected by an aggregate that starts here
    const walk = (from, to) => { for (let k = from; k < to; k++) {
      const t = T[k]
      if (t.v === '(') { const f = frames.pending || {}; if (!f.callee && /^(return|is)$/.test(T[k - 1]?.v)) { let s = unit.scopeAt[k]; while (s && s.owner?.kind !== 'subprogram') s = s.parent; if (s?.owner.type) expected = this.typeOf(s.owner) } frames.pending = null; frames.push({ callee: f.callee, type: f.callee ? null : expected, arg: 0, open: k }); expected = this.argType(frames[frames.length - 1], T, k + 1); continue }
      if (t.v === ')') { frames.pop(); expected = null; continue }
      if (t.v === ',' && frames.length) { const f = frames[frames.length - 1]; f.arg++; expected = this.argType(f, T, k + 1); continue }
      if (t.v === ';') { frames.length = 0; frames.pending = null; expected = null; continue }
      if (t.k !== 'id' || skip[k] || refs.has(k)) {
        if (refs.has(k) && t.k === 'id') { const s = refs.get(k); if (s.type && T[k + 1]?.v === ':') expected = this.typeOf(s) }
        continue
      }
      if (T[k - 1]?.v === '.') continue          // handled with its prefix
      const f = frames[frames.length - 1]
      // (Object with delta Component => ...)
      if (f && T[k - 1].v === 'delta' && T[k - 2]?.v === 'with' && !f.callee) f.type = this.typeOf(refs.get(k - 3)) || f.type
      // Named association: resolve against the callee's formals or the record's components.
      if (f && (/^[(,|]$/.test(T[k - 1].v) || (T[k - 1].v === 'delta' && T[k - 2]?.v === 'with')) && /^(=>|\|)$/.test(T[k + 1]?.v) && !(T[k - 1].v === '|' && this.inWhen(T, k))) {
        const set = f.callee ? (this.follow(f.callee)?.formals && (f.callee.instance || f.callee.generic) ? this.follow(f.callee).formals : f.callee.params) : this.baseType(f.type)?.members?.all
        const p = set?.find(x => x.lower === t.v)
        if (p) { refs.set(k, p); expected = p.type ? this.typeOf(p) : null; continue }
        if (f.callee && set?.length && !silent[k] && !f.callee.opaque) { report(k, `"${f.callee.name}" has no parameter "${t.s}"`, { code: 'no-param', near: set.map(x => x.name) }); continue }
        // The name before => belongs to the callee; unknown callee, unknown name.
        if (f.callee) { known.add(k); continue }
        const r = this.lookup(t.s, unit.scopeAt[k], unit); if (r && !r[0].opaque && (r[0].kind === 'literal' || r[0].kind === 'type' || (r[0].kind === 'object' && r[0].constant))) refs.set(k, r[0])
        continue
      }
      const r = this.nameAt(unit, k)
      const pk = r.parts.map(p => p.sym)
      for (const p of r.parts) { if (p.sym && !p.sym.opaque) refs.set(p.tok, p.sym); else if (p.sym && (p.tok === k || p.from?.kind === 'package' || p.from?.opaque)) known.add(p.tok) }
      if (r.parts[0].sym?.opaque) for (let i = k; i <= r.end; i++) known.add(i)
      const text = T.slice(k, r.end + 1).filter(x => x.v !== '.').map(x => x.v)
      usedWiths.add(text.join('.'))
      const bad = r.parts.find(p => !p.syms)
      if (bad && !silent[bad.tok]) {
        const name = T[bad.tok].s
        if (bad.tok !== k && T[bad.tok].k === 'str') known.add(bad.tok)    // Data."+": operators of a type are not declared anywhere
        else if (bad.tok === k) {
          const libs = [...this.specs.values()].filter(u => u.name.toLowerCase() === t.v || u.name.toLowerCase().startsWith(t.v + '.'))
          if (libs.length && T[k + 1]?.v === '.') { let full = '', best = null; for (const x of text) { full += (full ? '.' : '') + x; if (this.specs.has(full)) best = this.specs.get(full).name } report(k, `"${best || t.s}" needs a with clause`, { code: 'missing-with', name: best || libs[0].name }) }
          else if (PREDEFINED.has(t.v)) report(k, `"${t.s}" needs a with clause`, { code: 'missing-with', name: T.slice(k, k + 3).map(x => x.s).join('') })
          else report(k, `"${name}" is undefined`, { code: 'undefined', near: this.visible(unit, k).map(s => s.name) })
        } else report(bad.tok, `"${name}" is not declared in "${bad.from.name}"`, { code: 'no-member', owner: bad.from, near: this.membersOf(bad.from).map(s => s.name) })
      } else {
        // `with Machine.UART` does not make Machine.UART.Generic_Port visible.
        for (const [i, p] of r.parts.entries()) {
          const u = p.sym?.unit
          if (i && u && p.sym === u.main && u.origin && !silent[p.tok]) {
            const need = u.name.toLowerCase(), ws = this.withed(unit)
            if (![...ws].some(w => w === need || w.startsWith(need + '.')) && need !== unit.name?.toLowerCase()) { report(p.tok, `"${u.name}" needs a with clause`, { code: 'missing-with', name: u.name }); break }
          }
        }
      }
      // Table (I).Field: the index is an expression of its own.
      for (const [a, b, of] of r.skipped) {
        const keep = frames.splice(0), was = expected; frames.pending = { callee: of && of.kind === 'subprogram' ? of : { opaque: true } }; expected = null
        walk(a, b + 1); frames.length = 0; frames.pending = null; frames.push(...keep); expected = was
      }
      let last = r.last, end = r.end
      while (T[end + 1]?.v === "'" && T[end + 2]?.k === 'id') { end += 2; last = null }
      if (T[end + 1]?.v === "'" && T[end + 2]?.v === '(') { expected = last?.kind === 'type' ? last : null; k = end + 1; continue }
      if (T[end + 1]?.v === '(') frames.pending = { callee: last && (last.kind === 'subprogram' || last.kind === 'package' || last.generic) ? last : { opaque: true } }
      if (T[end + 1]?.v === ':=') expected = last?.kind === 'type' ? last : this.typeOf(last)
      if (last) this.checkRange(unit, k, last, report)
      k = end
    } }
    walk(0, T.length)
    for (const s of unit.symbols) if (s.init && s.type) this.checkLiteral(unit, s, s.init[0], s.init[1], report)
    for (let k = 0; k < T.length; k++) if (skip[k] || silent[k]) known.add(k)
    return { refs, problems, usedWiths, known }
  }
  inWhen(T, k) { for (let i = k - 1; i > 0; i--) { if (T[i].v === 'when') return true; if (T[i].v === '(' || T[i].v === ';' || T[i].v === ',') return false } return false }
  argType(f, T, k) {
    if (f.callee) {
      if (f.callee.opaque) return null
      const ps = f.callee.instance || f.callee.kind === 'package' ? null : f.callee.params
      return T[k + 1]?.v === '=>' ? null : ps?.[f.arg] ? this.typeOf(ps[f.arg]) : null
    }
    if (f.arg === 0 && f.type && T[k]?.v === '(') return f.type
    return null
  }

  /** Static bounds of an integer type, when they are plain literals. */
  bounds(t) {
    for (let i = 0; t?.def && i < 8; i++) {
      const T = t.unit.tree.toks, r = T.slice(...t.def).map(x => x.v), at = r.lastIndexOf('range')
      if (at >= 0 && r.length === at + 4 && r[at + 2] === '..') { const lo = num(r[at + 1]), hi = num(r[at + 3]); return Number.isFinite(lo) && Number.isFinite(hi) ? [lo, hi] : null }
      if (!t.subtype && r[0] !== 'new') return null
      t = this.typeSym(t.def, t.unit)
    }
    return null
  }
  checkLiteral(unit, formal, a, b, report) {
    const T = unit.tree.toks
    if (b - a !== 1 || T[a].k !== 'num') return
    const t = this.typeOf(formal), bd = this.bounds(t), n = num(T[a].s)
    if (bd && (n < bd[0] || n > bd[1])) report(a, `${T[a].s} is not in ${t.full || t.name} (${bd[0]} .. ${bd[1]})`, { code: 'range' })
  }
  checkRange(unit, k, callee, report) {
    const T = unit.tree.toks, r = this.nameAt(unit, k).end
    if (callee.kind !== 'subprogram' || !callee.params || T[r + 1]?.v !== '(') return
    this.args(T, r + 1).forEach((x, i) => { const p = x.name ? callee.params.find(q => q.lower === x.name) : callee.params[i]; if (p) this.checkLiteral(unit, p, x.name ? x.a + 2 : x.a, x.b, report) })
  }

  /** Names usable at token k, innermost first. */
  visible(unit, k) {
    const out = [], seen = new Set(), add = s => { if (!s.opaque && !seen.has(s.lower)) { seen.add(s.lower); out.push(s) } }
    const scope = unit.scopeAt[Math.min(k, unit.scopeAt.length - 1)] || unit.root || unit.context
    for (const s of this.chain(scope)) { s.all.forEach(add) }
    for (const p of this.usedPackages(scope, unit)) this.membersOf(p).forEach(add)
    for (const w of this.withed(unit)) { const u = this.specs.get(w.split('.')[0]); if (u) add(u.main) }
    return out
  }
  membersOf(s) {
    const f = this.follow(s)
    if (!f || f.opaque) return []
    if (f.kind === 'package') {
      const full = f.unit.main === f ? f.full.toLowerCase() + '.' : null
      const kids = full && !s.instance ? [...this.specs.values()].filter(u => { const n = u.name.toLowerCase(); return n.startsWith(full) && !n.slice(full.length).includes('.') }).map(u => u.main) : []
      return [...(f.members?.all.filter(x => !x.private) || []), ...kids]
    }
    if (f.kind === 'task' || f.kind === 'protected') return f.members.all.filter(x => !x.private)
    return this.baseType(this.typeOf(f))?.members?.all || []
  }
}

export const num = s => { const t = s.replace(/_/g, ''), m = /^(\d+)#([\da-fA-F]+)#$/.exec(t); return m ? parseInt(m[2], +m[1]) : /^\d+$/.test(t) ? +t : NaN }

/** One-line declaration text, as shown in hovers, completion and the symbol list. */
export function signature(s) {
  const T = s.unit.tree.toks, txt = (a, b) => { let o = ''; for (let k = a; k < b; k++) { const x = T[k - 1]?.v, y = T[k].v; o += (k > a && !/^[.'(]$/.test(x) && !/^[.',;)]$/.test(y) && !(y === '**' || x === '**') ? ' ' : '') + T[k].s } return o }
  switch (s.kind) {
    case 'subprogram': {
      if (s.instance) return `${s.function ? 'function' : 'procedure'} ${s.name} is ${txt(s.target - 1, s.item.b - 1)}`
      const ps = s.params?.length ? ' (' + s.params.map(p => `${p.name} : ${p.mode === 'in' ? '' : p.mode + ' '}${p.type ? txt(...p.type) : ''}${p.init ? ' := ' + txt(...p.init) : ''}`).join('; ') + ')' : ''
      return `${s.entry ? 'entry' : s.function ? 'function' : 'procedure'} ${s.name}${ps}${s.type ? ' return ' + txt(...s.type) : ''}`
    }
    case 'package': return `${s.generic ? 'generic ' : ''}package ${s.full || s.name}${s.instance ? ' is new ' + txt(s.target, nameEnd(T, s.target)) : ''}`
    case 'type': return `${s.subtype ? 'subtype' : 'type'} ${s.name}${s.def ? ' is ' + (s.item?.record ? 'record …' : clip(txt(...s.def))) : ''}`
    case 'literal': return `${s.name} : ${s.ofType.name}`
    case 'object': case 'param': case 'component':
      return `${s.name} : ${s.constant && s.kind === 'object' && !s.loop ? 'constant ' : ''}${s.kind === 'param' && s.mode !== 'in' ? s.mode + ' ' : ''}${s.type ? clip(txt(...s.type)) : s.loop ? 'loop parameter' : ''}${s.init ? ' := ' + clip(txt(...s.init)) : ''}`
    default: return `${s.kind} ${s.name}`
  }
}
/** Where a position is, in symbols: "Climate.Measure". Positions in lines change with every reflow. */
export function whereIs(u, pos) {
  if (!u?.name) return u?.doc || ''
  let best = null
  for (const s of u.symbols) if (s.body && s !== u.main && s.item && /subprogram|package|protected|task/.test(s.kind)) { const T = u.tree.toks; if (T[s.item.a].from <= pos && pos <= T[s.item.b - 1].to && (!best || s.item.a > best.item.a)) best = s }
  const path = []; for (let s = best; s && s !== u.main; s = s.scope?.owner) path.unshift(s.name)
  return [u.name, ...path].join('.')
}
const nameEnd = (T, k) => { k++; while (T[k]?.v === '.') k += 2; return k }
const clip = s => s.length > 60 ? s.slice(0, 57) + '…' : s

/** Leading comment of a declaration, joined to prose. */
export function docOf(s) {
  const T = s.unit.tree.toks, it = s.item; if (!it) return ''
  const own = (T[it.a0 ?? it.a]?.lead || []), trail = T[it.b - 1]?.trail || []
  let lead = own; for (let i = own.length - 1; i > 0; i--) if (own[i].blank) { lead = own.slice(i); break }
  if (s.unit.main === s && !lead.length) lead = T[0]?.lead || []
  const t = [...lead, ...trail].map(c => c.text.replace(/^--+\s*/, '').replace(/-{4,}/g, '').trim()).filter(Boolean).join(' ')
  return t
}
export { PREDEFINED, STANDARD }
