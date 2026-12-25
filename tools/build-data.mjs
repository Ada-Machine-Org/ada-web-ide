// SPDX-License-Identifier: AGPL-3.0-or-later
// Collects crate specs from an Ada Machine checkout and the sample projects into data/library.json.
// Usage: node tools/build-data.mjs <path to ada-machine checkout>
import fs from 'node:fs'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { format } from '../src/ada/format.js'

const am = process.argv[2]
if (!am) { console.error('usage: node tools/build-data.mjs <ada-machine checkout>'); process.exit(1) }
const here = path.resolve(import.meta.dirname, '..'), spikes = path.join(am, 'ada-machine-spikes')
const read = f => fs.readFileSync(f, 'utf8')
const dir = (d, re) => Object.fromEntries(fs.readdirSync(d).filter(f => re.test(f)).sort().map(f => [f, format(read(path.join(d, f)))]))

// What a crate lacks and the IDE brings along, see data/crates
const added = name => { const d = path.join(here, 'data/crates', name); return fs.existsSync(d) ? dir(d, /^(?!.*_pac).*\.ads$/) : {} }

const crates = ['machine', 'machine_blocking', 'machine_async', 'machine_tasking', 'machine_regmap', 'bme280',
  'rp2040_hal', 'atmega328p_hal', 'esp32c3_hal'].map(name => ({
  name, description: /^description = "(.*)"/m.exec(read(path.join(spikes, name, 'alire.toml')))[1], specs: { ...dir(path.join(spikes, name, 'src'), /\.ads$/), ...added(name) } }))

const P = path.join(here, 'data/projects')
const projects = fs.readdirSync(P).sort().map(name => ({
  name, src: dir(path.join(P, name, 'src'), /\.ad[sb]$/),
  boards: Object.fromEntries(fs.readdirSync(path.join(P, name, 'boards')).map(b => [b, dir(path.join(P, name, 'boards', b), /\.ad[sb]$/)])) }))

// The repository's own first spike, as an example of opening an existing project.
const s1 = path.join(spikes, 'spike1_pico'), src = dir(path.join(s1, 'src'), /\.ad[sb]$/)
const board = Object.fromEntries(Object.entries(src).filter(([f]) => /^board\./.test(f)))
for (const f in board) delete src[f]
projects.push({ name: 'spike1_pico', src: { ...src, ...dir(path.join(s1, 'test_off'), /\.ads$/) }, boards: { pico: board } })

const commit = execFileSync('git', ['-C', am, 'rev-parse', '--short', 'HEAD']).toString().trim()
const out = { source: { repository: 'https://github.com/Ada-Machine-Org/ada-machine', commit, license: 'Apache-2.0 WITH LLVM-exception' }, crates, projects }
fs.writeFileSync(path.join(here, 'data/library.json'), JSON.stringify(out, null, 1) + '\n')
console.log(`library.json: ${crates.length} crates, ${projects.length} projects, ${(fs.statSync(path.join(here, 'data/library.json')).size / 1024).toFixed(0)} KB`)
