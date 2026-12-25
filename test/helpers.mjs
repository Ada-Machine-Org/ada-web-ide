// SPDX-License-Identifier: AGPL-3.0-or-later
import fs from 'node:fs'
import { importProject, analyse } from '../src/platform/project.js'
import { fullAnalysis } from '../src/ada/refactor.js'
export const library = JSON.parse(fs.readFileSync(new URL('../data/library.json', import.meta.url)))
export const CRATES = { climate_station: ['bme280'], spike1_pico: ['bme280'] }
export const NAMES = { climate_station: 'Climate_Station', blink: 'Blink', two_tasks: 'Two_Tasks', spike1_pico: 'Spike1_Pico' }
export function project(name, targets = ['pico', 'uno'], profile = 'light') {
  return { name: NAMES[name], docs: importProject(library.projects.find(p => p.name === name)), targets, profile, crates: CRATES[name] || [] }
}
export const problems = p => [...analyse(p, library).problems.values()].flat()
export const at = (p, doc, needle, offset = 0) => { const i = p.docs[doc].indexOf(needle); if (i < 0) throw new Error(`"${needle}" not in ${doc}`); return i + offset }
export { analyse, fullAnalysis }
