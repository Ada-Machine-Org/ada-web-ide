// SPDX-License-Identifier: AGPL-3.0-or-later
// What the published site consists of, and the list of its files with checksums, from which browsers keep a copy (src/offline/keeper.js).
// node tools/site.mjs <new folder> [--release 2026.12.27 | --beta]   writes the site there, with files.json. The list is never committed, so
// it cannot be out of date. Releases are named after their day, a second one of the same day 2026.12.27.2. The beta has the day and commit
// of the last change to the site itself, so that a change to a test or a text does not count as a new version.
import fs from 'node:fs'
import path from 'node:path'
import { createHash } from 'node:crypto'
import { execFileSync } from 'node:child_process'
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

const git = (...a) => execFileSync('git', ['-C', ROOT, ...a], { encoding: 'utf8', env: { ...process.env, TZ: 'UTC' } }).trim()
/** Why a tag cannot name a release, or '' */
export function misnamed(tag, today = new Date()) {
  const [, y, m, d, n] = /^(\d{4})\.(\d\d)\.(\d\d)(?:\.([1-9]\d*))?$/.exec(tag) || []; if (!y) return `"${tag}" is not a date such as 2026.12.27, or 2026.12.27.2 for a second release that day.`
  const day = new Date(`${y}-${m}-${d}T00:00:00Z`); if (isNaN(day) || day.toISOString().slice(0, 10) !== `${y}-${m}-${d}`) return `There is no day ${y}.${m}.${d}.`
  if (n === '1') return 'The second release of a day ends with ".2"; the first has no number.'
  return day - today > 864e5 ? `${tag} is in the future.` : ''          // a day of grace: it may be tomorrow already where the tag was made
}
/** What src/core/version.js says */
export function release(name) { const no = misnamed(name); if (no) throw new Error(no); return { channel: 'release', name, commit: git('rev-parse', 'HEAD') } }
export function beta() { const [commit, day] = git('log', '-1', '--date=format-local:%Y.%m.%d', '--format=%H %cd', '--', ...PARTS).split(' '); if (!commit) throw new Error('No commit has changed the site.'); return { channel: 'beta', name: day, commit } }

/** Writes the site into a new folder. version: as above, or null for a copy of the working tree. apart: next to a release, as an app of its own */
export function write(to, version = null, apart = false) {
  fs.mkdirSync(to); for (const p of paths()) { fs.mkdirSync(path.dirname(path.join(to, p)), { recursive: true }); fs.copyFileSync(path.join(ROOT, p), path.join(to, p)) }
  const edit = (p, f) => { const a = fs.readFileSync(path.join(to, p), 'utf8'), b = f(a); if (a === b) throw new Error(`${p}: nothing to replace`); fs.writeFileSync(path.join(to, p), b) }
  if (version) edit('src/core/version.js', t => t.replace(/^export const VERSION = .*$/m, `export const VERSION = ${JSON.stringify(version)}`))
  if (apart) edit('manifest.webmanifest', t => JSON.stringify({ ...JSON.parse(t), name: 'Ada Machine IDE Beta', short_name: 'Ada Beta' }, null, 2) + '\n')
  const l = listing(to); fs.writeFileSync(path.join(to, 'files.json'), JSON.stringify(l)); return l
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const [to, kind, name, more] = process.argv.slice(2); if (!to || to.startsWith('--') || more || !(kind === undefined || kind === '--beta' && !name || kind === '--release' && name)) { console.error('node tools/site.mjs <new folder> [--release 2026.12.27 | --beta]'); process.exit(2) }
  const version = kind === '--beta' ? beta() : kind ? release(name) : null, l = write(to, version), sum = f => (Object.entries(l.files).filter(f).reduce((n, [, [, s]]) => n + s, 0) / 1e6).toFixed(1)
  console.log(`${version ? `${version.channel} ${version.name}, ${version.commit.slice(0, 7)}, ` : ''}checksum ${l.version}: ${Object.keys(l.files).length} files, ${sum(([p]) => !l.later.includes(p))} MB kept at once, ${sum(([p]) => l.later.includes(p))} MB when used`)
}
