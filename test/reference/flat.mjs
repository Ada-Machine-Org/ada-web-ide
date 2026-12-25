// SPDX-License-Identifier: AGPL-3.0-or-later
/** What declare() found as plain data: symbols, scopes and items become numbers. False, null and undefined count as one. */
export function flat(u) {
  const items = [], visit = l => { for (const it of l) { items.push(it); for (const s of it.segs) if (s.items) visit(s.items) } }; visit(u.tree.items)
  const ids = l => { const m = new Map(l.map((x, i) => [x, i])); return x => x == null ? null : m.get(x) ?? '?' }
  const sym = ids(u.symbols), scope = ids(u.scopes), item = ids(items)
  const plain = o => Object.fromEntries(Object.entries(o).filter(([, v]) => v !== false && v != null).sort(([a], [b]) => a < b ? -1 : 1))
  return {
    symbols: u.symbols.map(s => plain({ ...s, lower: s.lower, unit: s.unit === u, item: item(s.item), scope: scope(s.scope), members: scope(s.members), body: scope(s.body), of: sym(s.of), ofType: sym(s.ofType), params: s.params?.map(sym), formals: s.formals?.map(sym) })),
    scopes: u.scopes.map(s => [sym(s.owner), scope(s.parent), s.a, s.b, s.all.map(sym), [...s.decls].map(([n, l]) => [n, l.map(sym)]), s.uses, s.around ? s.around === u : null]),
    at: u.scopeAt.map(scope), declared: [...u.declAt].map(([k, s]) => [k, sym(s)]), ends: u.endNames.map(([k, s]) => [k, sym(s)]), withs: u.withs.map(w => ({ ...w, item: item(w.item) })),
    formals: items.map((it, i) => [i, it.formals && !Array.isArray(it.formals) ? scope(it.formals) : null]).filter(x => x[1] !== null),
    name: u.name, main: sym(u.main), item: item(u.item), root: scope(u.root), context: scope(u.context), keys: Object.keys(u).sort(),
  }
}
