// SPDX-License-Identifier: AGPL-3.0-or-later
// The projects whose costs are checked: Blink with the packages of this folder. For costs.test.mjs and build.mjs.
import fs from 'node:fs'
import { project } from '../helpers.mjs'

const source = f => fs.readFileSync(new URL(f, import.meta.url), 'utf8')
const add = (p, ...units) => { for (const u of units) for (const [part, end] of [['spec', '.ads'], ['body', '.adb']]) p.docs[`${u}#${part}`] = source(u.replace('.', '-') + end) }
/** Main calls first(s) at the start of each round. */
const first = (p, unit, call) => { p.docs['main#body'] = p.docs['main#body'].replace('with Figures.Child;', `with Figures.Child;\nwith ${unit};`).replace('   loop', `   loop\n      ${call}`) }
/** name: figures (overloads, nested ones, recursion), shapes (also what is special on RISC-V), turns (with a task and a protected object), jobs (many tasks) */
export function program(name, tid, profile = 'light') {
  const p = project('blink', [tid], profile)
  if (name === 'jobs') { add(p, 'jobs'); p.docs['main#body'] = source('jobs-main.adb'); return p }
  add(p, 'figures', 'figures.child'); p.docs['main#body'] = source('main.adb')
  if (name === 'shapes') { add(p, 'shapes'); first(p, 'Shapes', 'Shapes.All_Of_Them (Sink mod 1000);') }
  if (name === 'turns') { add(p, 'turns'); first(p, 'Turns', 'Turns.Guard.Set (Sink);') }
  return p
}
