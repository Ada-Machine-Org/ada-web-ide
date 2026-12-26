// SPDX-License-Identifier: AGPL-3.0-or-later
// Collects what "Add crate" searches in, from checkouts of the indexes, into data/crates.json. Names and addresses of authors are left out.
// Usage: node tools/build-catalogue.mjs <checkout of alire-project/alire-index> <checkout of RREE/ada-machine-index>
//   A crate that is in both comes from the second. The page reads manifests at the commits that are checked out here.
import fs from 'node:fs'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { load } from '../src/core/ada.js'

const dirs = process.argv.slice(2), REPOS = ['alire-project/alire-index', 'RREE/ada-machine-index'], NAMES = ['Alire', 'Ada Machine']
if (dirs.length !== 2) { console.error('usage: node tools/build-catalogue.mjs <alire-index checkout> <ada-machine-index checkout>'); process.exit(1) }
const alire = await load('alire'), indexes = [], crates = new Map(); let bad = 0, count = 0
for (const [x, dir] of dirs.entries()) {
  const commit = execFileSync('git', ['-C', dir, 'rev-parse', 'HEAD']).toString().trim()
  indexes.push({ name: NAMES[x], commit, raw: `https://raw.githubusercontent.com/${REPOS[x]}/${commit}/` })
  for (const a of fs.readdirSync(path.join(dir, 'index'))) for (const name of a.length === 2 ? fs.readdirSync(path.join(dir, 'index', a)) : []) {
    const at = path.join(dir, 'index', a, name), releases = []
    for (const f of fs.readdirSync(at)) if (f.endsWith('.toml')) {
      let r; try { r = alire.exchange('read', { name }, fs.readFileSync(path.join(at, f))).value } catch (e) { if (f !== `${name}-external.toml` || !/manifest of/.test(e.message)) { bad++; console.warn(`${f}: ${e.message}`); continue } }
      count++
      if (f === `${name}-external.toml`) r.version = null; else if (f !== `${name}-${r.version}.toml`) { bad++; console.warn(`${f} holds version ${r.version}`); continue }
      releases.push(r)
    }
    const real = releases.filter(r => r.version && !r.system).sort((p, q) => alire.call('before', { left: p.version, right: q.version }) ? 1 : -1), top = real[0] || releases[0]; if (!top) continue
    const tags = (/^\s*tags\s*=\s*\[([^\]]*)\]/m.exec(fs.readFileSync(path.join(at, top.version ? `${name}-${top.version}.toml` : `${name}-external.toml`), 'utf8'))?.[1] || '').match(/[\w.+-]+/g) || []
    const w = top.system ? 'it is a library or program of a computer’s operating system' : top.origin.refuse || (top.action && `it runs a script of its own before it can be compiled (${top.action})`)
    const p = [...new Set(real.flatMap(r => r.provides.map(q => q.name)))].filter(n => n !== name)
    crates.set(name, { n: name, d: top.description, ...(tags.length && { t: tags }), ...(top.licenses && { l: top.licenses }), v: real.map(r => r.version), ...(w ? { w } : top.origin.host === 'gitlab.com' && { h: 'gitlab.com' }), ...(p.length && { p }), ...(x && { x }) })
  }
}
const out = path.join(import.meta.dirname, '../data/crates.json'), list = [...crates.values()].sort((a, b) => a.n < b.n ? -1 : 1)
fs.writeFileSync(out, `{"indexes":${JSON.stringify(indexes)},"crates":[\n${list.map(c => JSON.stringify(c)).join(',\n')}\n]}\n`)
console.log(`crates.json: ${list.length} crates, ${count} manifests, ${bad} left out, ${(fs.statSync(out).size / 1024).toFixed(0)} KB; the page can read ${list.filter(c => !c.w).length}`)
