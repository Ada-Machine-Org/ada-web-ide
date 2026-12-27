// SPDX-License-Identifier: AGPL-3.0-or-later
// Names of releases, and what is published: the last release at the root, the newest state as beta next to it.
import { test } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { ROOT, listing, misnamed, write } from '../tools/site.mjs'
import { assemble, checked } from '../tools/pages.mjs'
import { named, other, SPACE, APART } from '../src/core/edition.js'

const RELEASE = { channel: 'release', name: '2026.12.27', commit: 'a'.repeat(40) }, BETA = { channel: 'beta', name: '2026.12.28', commit: 'b'.repeat(40) }
const inside = f => { const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'pages-')); try { return f(...['release', 'site'].map(n => path.join(dir, n))) } finally { fs.rmSync(dir, { recursive: true }) } }
const json = (...p) => JSON.parse(fs.readFileSync(path.join(...p), 'utf8')), version = d => JSON.parse(fs.readFileSync(path.join(d, 'src/core/version.js'), 'utf8').match(/^export const VERSION = (.*)$/m)[1])

test('a release is named after a day that exists and is not to come', () => {
  const now = new Date('2026-12-27T12:00:00Z'), ok = t => misnamed(t, now) === ''
  for (const t of ['2026.12.27', '2026.12.27.2', '2026.12.27.12', '2026.12.28', '2024.02.29', '2026.01.05']) assert.ok(ok(t), t)
  for (const t of ['', undefined, 'v2026.12.27', '2026.12', '2026.1.5', '2026.12.27.0', '2026.12.27.1', '2026.12.27.02', '2026.12.27-beta', '2026.02.29', '2026.13.01', '2026.00.10', '2026.12.30', '2026.12.27\n', '2026.12.27 $(id)']) assert.ok(!ok(t), String(t))
})
test('the release stays as it was made, and the beta next to it is an app of its own', () => inside((from, to) => {
  write(from, RELEASE); assemble(to, from, BETA)
  assert.deepEqual(version(to), RELEASE); assert.deepEqual(version(path.join(to, 'beta')), BETA)
  assert.deepEqual(json(to, 'files.json'), json(from, 'files.json'))
  assert.ok(!Object.keys(json(to, 'files.json').files).some(p => p.startsWith('beta/')), 'the copy of the release leaves the beta alone')
  assert.equal(json(to, 'manifest.webmanifest').name, 'Ada Machine IDE'); assert.equal(json(to, 'beta/manifest.webmanifest').name, 'Ada Machine IDE Beta'); assert.equal(json(to, 'beta/manifest.webmanifest').start_url, './')
  assert.throws(() => assemble(to, from, BETA))
  // What is the same in both is there once, and every address a page uses leads to a file.
  const a = json(to, 'files.json'), b = json(to, 'beta/files.json'), shared = l => Object.entries(l.files).filter(([, f]) => f[2]); assert.ok(shared(a).length > 25)
  for (const [p, [hash, , at]] of shared(a)) { assert.equal(at, `files/${hash.slice(0, 16)}/${path.basename(p)}`); assert.equal(b.files[p][2], '../' + at); assert.ok(!fs.existsSync(path.join(to, p)) && !fs.existsSync(path.join(to, 'beta', p)), p) }
  assert.ok(!fs.existsSync(path.join(to, 'beta/files')))
  for (const d of ['', 'beta']) {
    const text = p => fs.readFileSync(path.join(to, d, p), 'utf8'), links = [...text('styles.css').matchAll(/url\(([^)]+)\)/g)].map(m => [m[1], '.']), table = JSON.parse(text('src/core/version.js').match(/^export const FILES = (.*)$/m)[1])
    for (const p of Object.keys(json(to, d, 'files.json').files).filter(p => /^src\/.*\.js$/.test(p))) for (const m of text(p).matchAll(/(?:from |import\()'(\.[^']+)'/g)) links.push([m[1], path.dirname(p)])
    assert.ok(links.length > 100); for (const [u, base] of links) assert.ok(fs.existsSync(path.join(to, d, base, u)), `${d}: ${u}`); for (const u of Object.values(table)) assert.ok(fs.existsSync(path.join(to, d, u)), u)
    // Nothing else names a shared file by its path; that would not be found.
    for (const p of Object.keys(json(to, d, 'files.json').files).filter(p => /^(src\/.*\.js|styles\.css|index\.html|manifest\.webmanifest)$/.test(p))) for (const m of text(p).matchAll(/["'(](?:\.\.\/)*((?:compiler|wasm|data|vendor|fonts)\/[^"'()]+)["')]/g)) assert.ok(!table[m[1]] || /^src\/(ui\/(offline|crates)|core\/version)\.js$/.test(p), `${p}: ${m[1]}`)
  }
}))
test('without a release the beta is at the root too', () => inside((_, to) => {
  assemble(to, null, BETA); for (const d of [to, path.join(to, 'beta')]) assert.deepEqual(version(d), BETA)
  fs.rmSync(path.join(to, 'beta'), { recursive: true }); checked(to); assert.equal(json(to, 'manifest.webmanifest').name, 'Ada Machine IDE')
}))
test('a release whose files do not fit its list is not published', () => inside(from => {
  const l = write(from, RELEASE), file = path.join(from, 'styles.css'), was = fs.readFileSync(file); checked(from)
  fs.appendFileSync(file, ' '); assert.throws(() => checked(from), /another styles\.css/); fs.rmSync(file); assert.throws(() => checked(from), /lacks styles\.css/); fs.writeFileSync(file, was)
  fs.writeFileSync(path.join(from, 'more.js'), ''); assert.throws(() => checked(from), /not in its list: more\.js/); fs.rmSync(path.join(from, 'more.js')); assert.equal(checked(from).version, l.version)
}))
test('the working copy says what it is, and names itself like the published ones', () => {
  assert.equal(APART, false); assert.equal(SPACE, 'ada-web-ide'); assert.equal(named(), 'Development version'); assert.equal(other(), null)
  assert.equal(named(RELEASE), '2026.12.27'); assert.equal(named(BETA), 'Beta 2026.12.28 (bbbbbbb)')
  assert.match(other(RELEASE).url, /\/beta\/$/); assert.equal(other(BETA, false), null, 'without a release there is no other one'); assert.equal(other(BETA, true).name, 'release')
  assert.ok(listing().files['src/core/version.js'])
})
test('the workflow makes releases from tags only after tests and proofs, and publishes from main only', () => {
  const w = fs.readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8'), job = n => w.match(new RegExp(`^  ${n}:\\n(?:    .*\\n|\\n)+`, 'm'))[0]
  for (const n of ['release', 'deploy']) assert.match(job(n), /needs: \[build, prove\]/); assert.match(job('release'), /github\.ref_type == 'tag'/); assert.match(job('deploy'), /github\.ref_name == 'main' && github\.ref_type == 'branch'/)
  assert.match(w, /node tools\/site\.mjs _release --release "\$GITHUB_REF_NAME"/); assert.match(w, /node tools\/pages\.mjs _site \$from\n/)
  for (const m of w.matchAll(/run: ?\|?\n?((?: {10}.*\n)+|.*\n)/g)) assert.ok(!/\$\{\{ *github\.(ref|head|event)/.test(m[1]), 'names of tags and branches reach the shell only as variables')
})

// The shell steps of the workflow with a pretended gh, which keeps releases in a file and follows the documented defaults.
const GH = `#!/usr/bin/env node
const fs = require('fs'), { execFileSync } = require('child_process'), db = process.env.DB, s = JSON.parse(fs.readFileSync(db)), [, , , cmd, ...a] = process.argv, has = f => a.includes(f), tag = a[0], r = s.find(x => x.tagName === tag)
const out = v => { const i = a.indexOf('--jq'); process.stdout.write(execFileSync('jq', ['-r', a[i + 1]], { input: JSON.stringify(v) })) }, save = () => fs.writeFileSync(db, JSON.stringify(s)); if (process.env.DOWN) { console.error('HTTP 502'); process.exit(1) }
if (cmd === 'list') out(s.filter(x => !x.isDraft)); else if (cmd === 'view') { if (!r) { console.error('release not found'); process.exit(1) } out(r) }
else if (cmd === 'delete') { s.splice(s.indexOf(r), 1); save() } else if (cmd === 'upload') { r.assets.push({ name: a[1] }); save() } else if (cmd === 'download') { if (!r.assets.length) process.exit(1); fs.writeFileSync('downloaded', tag) }
else if (cmd === 'create') { if (r) process.exit(1); const l = !has('--latest=false'); if (l) for (const x of s) x.isLatest = false; s.unshift({ tagName: tag, isLatest: l, isDraft: false, assets: [{ name: a[1] }] }); save() } else process.exit(2)`
const step = (name, releases, env = {}) => {
  const w = fs.readFileSync(path.join(ROOT, '.github/workflows/pages.yml'), 'utf8'), at = w.indexOf(`name: ${name}\n`), run = /run: \|\n((?: {10}.*\n)+)/.exec(w.slice(at))[1].replace(/^ {10}/gm, ''), dir = fs.mkdtempSync(path.join(os.tmpdir(), 'gh-')), f = (n, t) => { fs.writeFileSync(path.join(dir, n), t, { mode: 0o755 }) }
  try {
    f('gh', GH); f('tar', '#!/bin/sh\n'); f('node', `#!/bin/sh\ncase "$1" in tools/*) echo "$@" > built;; *) exec '${process.execPath}' "$@";; esac\n`); f('db', JSON.stringify(releases))
    const r = spawnSync('bash', ['-e', '-c', run], { cwd: dir, encoding: 'utf8', env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, DB: path.join(dir, 'db'), ...env } }), text = n => { try { return fs.readFileSync(path.join(dir, n), 'utf8').trim() } catch { return null } }
    return { ok: r.status === 0, all: JSON.parse(text('db')), built: text('built'), from: text('downloaded'), says: r.stdout }
  } finally { fs.rmSync(dir, { recursive: true }) }
}
const rel = (tagName, o = {}) => ({ tagName, isLatest: false, isDraft: false, assets: [{ name: 'site.tar.gz' }], ...o })

test('a tag becomes one complete release, and the newest name is the latest one whatever the order', () => {
  const make = (tag, was) => { const r = step('Make the release', was, { GITHUB_REF_NAME: tag }); assert.ok(r.ok); return r.all }, latest = l => l.filter(x => x.isLatest).map(x => x.tagName)
  let l = make('2026.12.27', []); assert.deepEqual(latest(l), ['2026.12.27']); l = make('2026.12.27.10', l); l = make('2026.12.27.2', l); assert.deepEqual(latest(l), ['2026.12.27.10']); l = make('2026.12.28', l); assert.deepEqual(latest(l), ['2026.12.28']); assert.deepEqual(make('2026.12.28', l), l, 'a second run changes nothing')
  assert.deepEqual(make('2026.12.28', [rel('2026.12.28', { isDraft: true, assets: [] })]), [rel('2026.12.28', { isLatest: true })], 'the draft of an interrupted run is replaced')
  assert.deepEqual(make('2026.12.28', [rel('2026.12.28', { assets: [] })])[0].assets, [{ name: 'site.tar.gz' }], 'a release made by hand gets the files')
})
test('the latest release with files is published; without an answer nothing is', () => {
  const get = (l, env) => step('Collect the last release and the beta', l, env)
  let r = get([]); assert.ok(r.ok); assert.equal(r.built, 'tools/pages.mjs _site')
  r = get([rel('2026.12.28'), rel('2026.12.27', { isLatest: true })]); assert.equal(r.from, '2026.12.27', 'an older one marked as latest: the way back'); assert.equal(r.built, 'tools/pages.mjs _site _release')
  r = get([rel('2026.12.29', { isLatest: true, assets: [] }), rel('2026.12.28')]); assert.equal(r.from, '2026.12.28'); assert.match(r.says, /::warning::The release 2026\.12\.29/)
  r = get([rel('2026.12.28', { isLatest: true })], { DOWN: '1' }); assert.ok(!r.ok); assert.equal(r.built, null)
})
