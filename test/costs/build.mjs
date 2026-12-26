// SPDX-License-Identifier: AGPL-3.0-or-later
// Builds the programs in this folder with the compiler of the IDE, for check.mjs: shapes for the ESP32-C3 and the Pico, tasks for the Pico.
//   node test/costs/build.mjs FOLDER      -> FOLDER/<name>/main.elf, and tasks.json with what the IDE says about the stacks of tasks
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { analyse, library as data } from '../helpers.mjs'
import { program as project } from './programs.mjs'
import { pool } from '../../experiments/browser-compiler/node-pool.mjs'
import { build, kitFor } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { program } from '../../src/platform/program.js'
import { measure } from '../../src/platform/costs.js'

const out = process.argv[2], dir = fileURLToPath(new URL('../../compiler', import.meta.url)); if (!out) { console.error('usage: node test/costs/build.mjs FOLDER'); process.exit(2) }
for (const [name, tid, profile] of [['shapes', 'esp32c3', 'light'], ['shapes', 'pico', 'light'], ['turns', 'pico', 'light-tasking'], ['jobs', 'pico', 'light-tasking']]) {
  const kit = kitFor(tid, profile), library = unpack(gunzipSync(fs.readFileSync(`${dir}/${kit}.pack.gz`))), { exec, close } = await pool(dir, Object.fromEntries(library.map), 2), p = project(name, tid, profile), prog = program(p, tid)
  const r = await build({ kit, ...prog, library, exec }), m = await measure(r.elf, analyse(p, data).worlds.get(tid), prog, r.stack ?? 0), to = `${out}/${name}-${tid}`; close()
  fs.mkdirSync(to, { recursive: true }); fs.writeFileSync(to + '/main.elf', r.elf)
  if (r.tasks) fs.writeFileSync(to + '/tasks.json', JSON.stringify([...m.of.values()].flatMap(d => d.task?.stacks.map(s => ({ ...s, total: d.task.total, atLeast: d.task.atLeast })) || []), null, 1))
  console.log(to, r.flash)
}
