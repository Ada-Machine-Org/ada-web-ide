// SPDX-License-Identifier: AGPL-3.0-or-later
// The same units in a world of the JavaScript version and in one of the Ada version: is every answer the same?

/** { error, crashed }: the first difference as text or null, and how often the JavaScript version crashed, which nothing is compared with. */
export function compareWorlds(Old, New, a, b, { next, queries = 0, resolve = 0, all = false }) {
  const at = l => { const m = new Map(); l.forEach((u, i) => u.symbols.forEach((s, j) => m.set(s, `${i}:${j}`))); return s => s == null ? null : s.opaque ? `opaque${s.standard ? ' standard' : ''}${s.guessed ? ' guessed' : ''}` : m.get(s) || '?' }
  const A = at(a), B = at(b), links = (m, f) => [...m].map(([k, s]) => [f(k), f(s)]), unit = (l, m) => [...m].map(([k, u]) => [k, l.indexOf(u)])
  let crashed = 0, error = null
  const check = (what, f, g) => {
    if (error) return
    let x; try { x = f() } catch { crashed++; try { g() } catch (e) { error = `${what}: ${e.stack}` } return }
    let y; try { y = g() } catch (e) { error = `${what}: ${e.stack}`; return }
    const s = JSON.stringify(x), t = JSON.stringify(y); if (s === t) return
    let i = 0; while (s[i] === t[i]) i++
    error = `${what}\nJavaScript …${s.slice(Math.max(0, i - 150), i + 150)}\nAda        …${t.slice(Math.max(0, i - 150), i + 150)}`
  }
  let v, w; check('world', () => { v = new Old.World(a, null) }, () => { w = new New.World(b, null) }); if (error || !v) return { error, crashed }
  check('specs', () => [unit(a, v.specs), unit(a, v.bodies)], () => [unit(b, w.specs), unit(b, w.bodies)])
  check('completions', () => [links(v.completion, A), links(v.canon, A)], () => [links(w.completion, B), links(w.canon, B)])
  v.opaqueUnits = w.opaqueUnits = new Set(['pico_sdk', 'pico.sdk'])
  const name = (r, f) => [r.parts.map(p => [p.tok, p.syms?.map(f) ?? null, f(p.sym), f(p.from)]), f(r.last), r.end, r.skipped.map(([x, y, s]) => [x, y, f(s)])]
  const found = (r, f) => [links(r.refs, s => typeof s === 'number' ? s : f(s)), r.problems.map(p => ({ from: p.from, to: p.to, tok: p.tok, msg: p.msg, code: p.code, name: p.name, owner: f(p.owner), near: p.near })), [...r.known].sort((x, y) => x - y)]
  const unsure = (l, x) => { const m = new Map(l.flatMap((u, i) => u.tree.toks.map((t, k) => [t, `${i}:${k}`]))); return [...x.unsure].map(t => m.get(t)).sort() }
  for (let i = 0; i < a.length; i++) if (all || i < resolve) check(`resolve ${a[i].doc || a[i].file}`, () => found(v.resolve(a[i]), A), () => found(w.resolve(b[i]), B))
  for (let n = 0; n < queries && !error; n++) {
    const i = next(resolve && next(5) ? resolve : a.length), u = a[i], x = b[i]; if (!u.tree.toks.length) continue
    const k = next(u.tree.toks.length), s = next(u.symbols.length || 1), what = `${u.doc || u.file}, token ${k} "${u.tree.toks[k].s}", symbol ${s} ${u.symbols[s]?.name}: `
    check(`${what}name`, () => name(v.nameAt(u, k), A), () => name(w.nameAt(x, k), B))
    check(`${what}plain name`, () => name(v.nameAt(u, k, undefined, true), A), () => name(w.nameAt(x, k, null, true), B))
    check(`${what}withed`, () => [...v.withed(u)], () => [...w.withed(x)])
    check(`${what}lookup`, () => v.lookup(u.tree.toks[k].s, u.scopes.at(-1), u)?.map(A) ?? null, () => w.lookup(u.tree.toks[k].s, x.scopes.at(-1), x)?.map(B) ?? null)
    if (!next(4)) check(`${what}visible`, () => v.visible(u, k).map(A), () => w.visible(x, k).map(B))
    if (u.symbols.length) for (const f of ['follow', 'typeOf']) check(what + f, () => A(v[f](u.symbols[s])), () => B(w[f](x.symbols[s])))
    if (u.symbols.length) check(`${what}members`, () => v.membersOf(u.symbols[s]).map(A), () => w.membersOf(x.symbols[s]).map(B))
    if (u.tree.toks[k].v === '(') check(`${what}arguments`, () => v.args(u.tree.toks, k), () => New.argsAt(x.tree.toks, k))
  }
  if (!crashed) check('unsure', () => unsure(a, v), () => unsure(b, w))
  return { error, crashed }
}
