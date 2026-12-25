// SPDX-License-Identifier: AGPL-3.0-or-later
// Every identifier of the sample projects: do Libadalang and the IDE's own model name the same declaration? GNAT's cross references decide who is right.
//   node compare.mjs lal.wasm [--all] [--bare] [--crates]
// --bare: see worlds.mjs; --crates: compare all crates of the boards instead; --all lists every difference, not only those about the project's own declarations
import { readFileSync } from 'node:fs'
import { pathToFileURL } from 'node:url'
import { KITS, compileArgs } from '../../src/compiler/driver.js'
import { pool } from '../browser-compiler/node-pool.mjs'
import { Lal } from './lal.mjs'
import { worlds, crates, unitFile, pack, library } from './worlds.mjs'

const dec = new TextDecoder(), key = (f, l, c) => `${f}:${l}:${c}`
export const starts = text => { const s = [0]; for (let i = 0; i < text.length; i++) if (text[i] === '\n') s.push(i + 1); return s }
export const placeOf = (lines, pos) => { let a = 0, b = lines.length - 1; while (a < b) { const m = (a + b + 1) >> 1; if (lines[m] <= pos) a = m; else b = m - 1 } return [a + 1, pos - lines[a] + 1] }

/** reference -> declaration, from the X section of an .ali file */
export function xrefs(ali, name = f => f) {
  const files = [...ali.matchAll(/^D (\S+)/gm)].map(m => name(m[1])), out = new Map(); let home = null, decl = null, at = 0
  for (const line of ali.replace(/\n\./g, '').split('\n')) {
    let m = /^X (\d+) /.exec(line); if (m) { home = +m[1]; continue }
    if (home === null || !(m = /^(\d+)([A-Za-z+*>=<%&^{}$@-])(\d+)([* ])("[^"]*"|\S+?)(?=[\s{(<[=]|$)/.exec(line))) continue
    decl = key(files[home - 1], m[1], m[3]); at = home; out.set(decl, decl)
    // A renaming follows the name as =line:column, a parent or type in brackets; neither is a reference.
    const rest = line.slice(m[0].length).replace(/^=\S+/, '').replace(/^(\{[^}]*\}|\([^)]*\)|<[^>]*>)+/, '')
    for (const r of rest.matchAll(/(?:(\d+)\|)?(\d+)([a-zA-Z>=<^*&$%+-])(?:<[^>]*>)?(\d+)(?:\[[^\]]*\])*/g)) { if (r[1]) at = +r[1]; const k = key(files[at - 1], r[2], r[4]); if (!'>=<^$%'.includes(r[3])) out.set(k, decl); else out.set(k, out.get(k) ?? k) }
  }
  return out
}

async function gnat(w) {
  const kit = KITS[w.kit], short = new Map(), files = Object.fromEntries(pack(w.kit).map)
  for (const [p, b] of Object.entries(files)) if (/^\/(rts|lib)\/.*\.ad[sb]$/.test(p)) short.set(p.replace(/.*\//, ''), unitFile(dec.decode(b), p.endsWith('s')))
  const inputs = Object.fromEntries(w.own.map(f => ['/app/' + f, new TextEncoder().encode(w.files[f])])), all = new Map()
  for (const c of library.crates) for (const [f, t] of Object.entries(c.specs)) if (files['/lib/' + f]) inputs['/lib/' + f] = new TextEncoder().encode(t)       // the same layout for everybody
  const { exec, close } = await pool(new URL('../../compiler', import.meta.url).pathname, files, 2)
  await Promise.all(w.own.filter(f => f.endsWith('b') || !w.own.includes(f.slice(0, -1) + 'b')).map(async f => {
    const r = await exec('gnat1', compileArgs(kit, [...kit.flags, '-gnatW8', '-gnatws'], '/app/' + f), inputs, [`/${f.slice(0, -4)}.ali`])
    const ali = Object.values(r.files)[0]; if (!ali) { console.log(`GNAT gave no .ali for ${f}: ${(r.trap || r.out).slice(0, 300)}`); return }
    for (const [k, d] of xrefs(dec.decode(ali), n => w.own.includes(n) ? n : short.get(n) ?? n)) if (all.get(k) !== k) all.set(k, d)
  }))
  await close(); return all
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const wasm = await WebAssembly.compile(readFileSync(process.argv[2])), total = {}, count = (o, k) => { o[k] = (o[k] || 0) + 1 }
  const has = o => process.argv.includes(o), list = has('--crates') ? ['pico-tasking', 'uno'].map(crates) : worlds(has('--bare'))
  for (const w of list) {
    const lal = new Lal(wasm), here = {}, seen = [], truth = await gnat(w), lines = new Map(), line = f => lines.get(f) ?? lines.set(f, starts(w.files[f])).get(f)
    lal.open(w.files); const answer = lal.call('resolve', { names: w.own, list: true }), fileOf = new Map([...w.unitOf].map(([f, u]) => [u, f]))
    for (const f of w.own) {
      const u = w.unitOf.get(f), refs = w.model.refs.get(u.doc).refs, theirs = new Map(answer[f].map(r => [r[0] + ':' + r[1], r])), text = w.files[f].split('\n')
      u.tree.toks.forEach((t, k) => {
        if (t.k !== 'id') return
        const [l, c] = placeOf(line(f), t.from), s = refs.get(k) && w.model.canonical(refs.get(k)), r = theirs.get(l + ':' + c), g = truth.get(key(f, l, c)) ?? null
        const own = s && s.unit ? key(fileOf.get(s.unit), ...placeOf(line(fileOf.get(s.unit)), s.from)) : null, theirsAt = r && r.length === 5 ? key(r[2].slice(1), r[3], r[4]) : null
        const inside = [own, theirsAt, g].some(d => d && w.own.includes(d.split(':')[0]))
        const verdict = own === theirsAt ? (own ? 'same' : 'neither') : own && theirsAt ? 'different' : own ? 'only the model' : 'only Libadalang'
        const right = g ? [own === g && 'model', theirsAt === g && 'Libadalang'].filter(Boolean).join(' and ') || 'nobody' : 'GNAT silent'
        count(here, verdict); count(total, verdict); count(total, `  ${verdict}; GNAT agrees with: ${right}`)
        if (verdict !== 'neither' && (verdict !== 'same' || (g && own !== g)) && (inside || has('--all'))) seen.push(`   ${f}:${l}:${c} ${t.s}: ${verdict}; model ${own ?? '-'}, Libadalang ${theirsAt ?? (r?.[2] || '-')}, GNAT ${g ?? '-'}   | ${text[l - 1].trim()}`)
      })
    }
    console.log(w.name, JSON.stringify(here)); for (const s of seen) console.log(s)
  }
  console.log('\nAll projects'); for (const [k, n] of Object.entries(total).sort()) console.log(String(n).padStart(6), k)
}
