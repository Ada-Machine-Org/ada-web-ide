// SPDX-License-Identifier: AGPL-3.0-or-later
// Take crates from Alire the way the page does, compile a program that uses them, and run it on an emulated Pico.
//   [CLONES=folder] [WORK=...] node crates.mjs [image folder]
// Asks raw.githubusercontent.com for manifests and sources and api.github.com for the lists of files. With CLONES the lists come from Git clones made there.
// WORK: folder of ../native-compiler/setup.sh; without it nothing is run. The program blinks only if the results are right.
import { readFileSync, readdirSync, writeFileSync, existsSync, mkdirSync } from 'node:fs'
import { spawnSync, execFileSync } from 'node:child_process'
import { gunzipSync } from 'node:zlib'
import { build } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { Alire, Store } from '../../src/platform/alire.js'
import { pool } from './node-pool.mjs'

const NAMES = ['blake2s', 'chests', 'cobs', 'hex_format', 'libcrc', 'sha3', 'xoshiro'], here = new URL('.', import.meta.url).pathname, { WORK, CLONES } = process.env, out = process.argv[2]
const git = (...a) => execFileSync('git', a, { maxBuffer: 1e9, encoding: 'utf8' })
const list = (repo, ref) => {
  const d = `${CLONES}/${repo.replace('/', '__')}`; if (!existsSync(d)) git('clone', '-q', '--no-checkout', '--filter=blob:none', `https://github.com/${repo}.git`, d)
  return git('-C', d, 'ls-tree', '-r', ref).trim().split('\n').map(l => { const [a, path] = l.split('\t'), [mode, type, sha] = a.split(' '); return { path, mode, type, sha, size: 0 } })
}
const get = (url, o) => { const m = CLONES && /^https:\/\/api\.github\.com\/repos\/([^/]+\/[^/]+)\/git\/trees\/([^?]+)/.exec(url); return m ? new Response(JSON.stringify({ tree: list(m[1], decodeURIComponent(m[2])), truncated: false })) : fetch(url, o) }
const store = new Store(); store.open = async () => null                       // nothing is kept
const alire = new Alire({ catalogue: async () => JSON.parse(readFileSync(here + '../../data/crates.json')), store, get })
let lock = null, crates; for (const [i, n] of NAMES.entries()) ({ lock, crates } = await alire.add(n, NAMES.slice(0, i), lock, {}))
for (const c of crates) console.log(`${c.name} ${c.version}, ${c.licenses}: ${Object.keys(c.files).length} files, ${c.web}`)

const library = unpack(gunzipSync(readFileSync(here + '../../compiler/pico.pack.gz'))), { exec, close } = await pool(here + '../../compiler', Object.fromEntries(library.map), +process.env.JOBS || 2), app = {}
for (const d of [here + 'src/crates', here + '../../data/projects/blink/boards/pico']) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] ??= readFileSync(`${d}/${f}`)
let r; try { r = await build({ kit: 'pico', app, library, exec, crates }) } catch (e) { console.log(`FAIL  ${JSON.stringify(e.problems) || e.message}`); process.exitCode = 1 } finally { await close() }
if (r) {
  console.log(`ok    compiled: ${r.units} units, flash ${r.flash}, RAM ${r.ram}`)
  if (out) { mkdirSync(out, { recursive: true }); writeFileSync(out + '/crates.elf', r.elf); writeFileSync(`${out}/crates.uf2`, r.file) }
  if (WORK && out) {
    const x = spawnSync('node', [here + '../native-compiler/run-pico.mjs', out + '/crates.elf', out + '/serial.bin', '0x60', '5'], { env: { ...process.env, LED_TIMES: '1' }, encoding: 'utf8' }), log = x.stdout + x.stderr, n = +(/(\d+) LED/.exec(log)?.[1] || 0)
    console.log(`${n >= 3 ? 'ok   ' : 'FAIL '} run in rp2040js: LED changed ${n} times in 5 s${n >= 3 ? '' : '\n' + log}`); if (n < 3) process.exitCode = 1
  }
}
