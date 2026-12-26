// SPDX-License-Identifier: AGPL-3.0-or-later
// What the published site consists of, and the list of its files with checksums, from which browsers keep a copy (src/offline/keeper.js).
// node tools/site.mjs <new folder>   writes the site there, with files.json. The list is never committed, so it cannot be out of date.
import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { fileURLToPath } from 'node:url'

export const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
export const PARTS = ['index.html', 'styles.css', 'sw.js', 'manifest.webmanifest', 'LICENSE.txt', 'LICENSING.md', 'assets', 'data', 'fonts', 'src', 'vendor', 'compiler', 'wasm']
/** Not part of the copy: the browser looks after the service worker itself. */
const APART = ['sw.js'], NOT = ['wasm/selftest.wasm']
/** Too large to be kept unasked: the compiler and its libraries. Kept once they were used. */
const LATER = /^compiler\/[^/]+\.gz$/
const sha = b => createHash('sha256').update(b).digest('hex')

/** Paths of the site, with / on every system. Hidden files are left out, because the upload to GitHub Pages leaves them out too. */
export const paths = (root = ROOT) => PARTS.flatMap(p => fs.statSync(path.join(root, p)).isFile() ? [p] : fs.readdirSync(path.join(root, p), { recursive: true, withFileTypes: true }).filter(e => e.isFile()).map(e => path.relative(root, path.join(e.parentPath, e.name)).split(path.sep).join('/'))).filter(p => !NOT.includes(p) && !p.split('/').some(x => x.startsWith('.'))).sort()
/** What files.json says: { format, version, files: { path: [SHA-256, bytes] }, later: [path] }. read(path) -> bytes */
export function listing(root = ROOT, read = p => fs.readFileSync(path.join(root, p))) {
  const files = Object.fromEntries(paths(root).filter(p => !APART.includes(p)).map(p => { const b = read(p); return [p, [sha(b), b.length]] }))
  return { format: 1, version: sha(JSON.stringify(files)).slice(0, 12), files, later: Object.keys(files).filter(p => LATER.test(p)) }
}
/** The same for a site that wants no copies: browsers that have one offer to remove it. */
export const NONE = { format: 1, version: null }

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const to = process.argv[2]; if (!to) { console.error('node tools/site.mjs <new folder>'); process.exit(2) }
  fs.mkdirSync(to); for (const p of paths()) { fs.mkdirSync(path.dirname(path.join(to, p)), { recursive: true }); fs.copyFileSync(path.join(ROOT, p), path.join(to, p)) }
  const l = listing(to), sum = f => (Object.entries(l.files).filter(f).reduce((n, [, [, s]]) => n + s, 0) / 1e6).toFixed(1)
  fs.writeFileSync(path.join(to, 'files.json'), JSON.stringify(l)); console.log(`Version ${l.version}: ${Object.keys(l.files).length} files, ${sum(([p]) => !l.later.includes(p))} MB kept at once, ${sum(([p]) => l.later.includes(p))} MB when used`)
}
