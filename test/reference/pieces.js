// SPDX-License-Identifier: AGPL-3.0-or-later
// What src/ada/model.js did in JavaScript before it moved to Ada (ada/language/fragments.ads); the other files here use it.
/** The arguments between the parenthesis at token `open` and its counterpart: tokens a..b each, and the name before =>. */
export function argsAt(T, open) {
  let e = open, d = 0; for (; e < T.length - 1; e++) { if (T[e].v === '(') d++; else if (T[e].v === ')' && --d === 0) break }
  const out = []; let s = open + 1; d = 0
  for (let k = open + 1; k <= e; k++) {
    if (T[k].v === '(') d++; else if (T[k].v === ')' && k < e) d--
    else if ((T[k].v === ',' && !d) || k === e) { if (k > s) out.push({ a: s, b: k, name: T[s].k === 'id' && T[s + 1]?.v === '=>' ? T[s].v : null }); s = k + 1 }
  }
  return out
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
export { PREDEFINED, STANDARD } from '../../src/ada/model.js'
