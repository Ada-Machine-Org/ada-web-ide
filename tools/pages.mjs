// SPDX-License-Identifier: AGPL-3.0-or-later
// What GitHub Pages serves: the last release at the root and the state of this checkout as beta under beta/.
// node tools/pages.mjs <new folder> [folder with the files of the release]
// Both use the files with a checksum in their address together, under files/. Without a release the beta is at the root too. The files of a release are never built again, only checked against their list.
import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'
import { beta, write } from './site.mjs'

/** Throws unless the folder has exactly the files of a release. -> its list */
export function checked(dir) {
  const l = JSON.parse(fs.readFileSync(path.join(dir, 'files.json'), 'utf8')), there = fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter(e => !e.isDirectory()).map(e => path.relative(dir, path.join(e.parentPath, e.name)).split(path.sep).join('/')), where = p => l.files[p][2] ?? p, wanted = new Set([...Object.keys(l.files).map(where), 'files.json', 'sw.js'])
  for (const p of there) if (!wanted.has(p)) throw new Error(`The release has a file that is not in its list: ${p}`)
  for (const p of wanted) if (!there.includes(p)) throw new Error(`The release lacks ${p}`)
  for (const [p, [hash]] of Object.entries(l.files)) if (createHash('sha256').update(fs.readFileSync(path.join(dir, where(p)))).digest('hex') !== hash) throw new Error(`The release has another ${p} than its list says`)
  if (Object.keys(l.files).some(p => p.split('/')[0] === 'beta')) throw new Error('The release has a folder "beta", where the beta belongs'); return l
}
export function assemble(to, from = null, version = beta()) {
  if (from) { checked(from); fs.cpSync(from, to, { recursive: true, errorOnExist: true, force: false }) } else write(to, version)
  write(path.join(to, 'beta'), version, true)
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [to, from] = process.argv.slice(2); if (!to) { console.error('node tools/pages.mjs <new folder> [folder of the release]'); process.exit(2) }
  if (fs.existsSync(to)) throw new Error(`${to} exists already`)
  assemble(to, from); const v = d => fs.readFileSync(path.join(to, d, 'src/core/version.js'), 'utf8').match(/^export const VERSION = (.*)$/m)[1]; console.log(`/      ${v('')}\n/beta/ ${v('beta')}`)
}
