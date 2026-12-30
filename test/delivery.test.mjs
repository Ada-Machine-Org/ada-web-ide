// SPDX-License-Identifier: AGPL-3.0-or-later
// The files derived from a project. That alr, gprbuild and GNATprove accept them was tried by hand, see the pull request; this checks what they say.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { project, library } from './helpers.mjs'
import * as D from '../src/platform/delivery.js'
import { TARGETS } from '../src/platform/targets.js'

const files = p => D.derivedFiles(p)
const SAMPLES = [['blink', ['pico', 'uno', 'esp32c3'], 'light'], ['climate_station', ['pico', 'uno'], 'light'], ['two_tasks', ['pico', 'esp32c3'], 'light-tasking'], ['spike1_pico', ['pico'], 'light']]
const withCI = async (p, h = 'github') => { const f = await D.ciFile(p, h); return { ...p, ci: { ...p.ci, [f.path]: f.text } } }
const GH = '.github/workflows/ada-machine.yml'

test('a shared crate at the root, and one crate for each target', async () => {
  for (const [n, t, r] of SAMPLES) {
    const f = await files(project(n, t, r)); assert.deepEqual(Object.keys(f).filter(x => /alire\.toml$/.test(x)).sort(), ['alire.toml', ...t.map(x => `boards/${x}/alire.toml`)].sort(), n)
    assert.doesNotMatch(f['alire.toml'], /_hal/); assert.match(f['alire.toml'], new RegExp(`^name = "${n}"$`, 'm')); assert.ok(f[`${n}.gpr`])
    for (const x of t) { const m = f[`boards/${x}/alire.toml`]; assert.match(m, /path = "\.\.\/\.\."/); assert.ok(f[`boards/${x}/${n}_${x}.gpr`]); assert.deepEqual(m.match(/^.* = "\*"$/gm), [`${n} = "*"`], 'only the project’s own crate, next to it, goes without a version') }
  }
})
test('the compiler is the one the IDE names', async () => {
  const f = await files(project('blink', ['pico', 'uno'])); for (const id of ['pico', 'uno']) { const [c, v] = TARGETS.find(t => t.id === id).alire.compiler.split(' '); assert.ok(f[`boards/${id}/alire.toml`].includes(`${c} = "=${v}"`), id) }
})
test('crates go to the targets that support them, in a fixed version', async () => {
  const p = project('blink', ['pico', 'uno']); p.crates = ['cortex_m', 'littlefs']; const f = await files(p)
  assert.match(f['boards/pico/alire.toml'], /cortex_m = "=/); assert.doesNotMatch(f['boards/uno/alire.toml'], /^cortex_m = /m); assert.match(f['alire.toml'], /littlefs = "=1\.0\.0"/); assert.doesNotMatch(f['alire.toml'], /^cortex_m = /m)
})
test('names that Alire does not take, or that are taken, are changed', async () => {
  for (const n of ['A1', 'Machine']) { const p = project('blink', ['pico']); p.name = n; const name = /^name = "(.*)"$/m.exec((await files(p))['alire.toml'])[1]; assert.ok(name.length > 2 && name !== 'machine', name) }
})
test('Ada Machine is built in the version that the library was made from, with the changes for the Pico’s pins and the Uno’s delays', async () => {
  const sh = (await files(project('blink', ['pico'])))['ada-machine.sh'], commit = /^commit=([0-9a-f]{40})$/m.exec(sh)[1]
  assert.ok(commit.startsWith(library.source.commit), `${commit} and ${library.source.commit}`)
  for (const f of ['rp2040-gpio-reset', 'atmega328p-delays']) assert.ok(sh.includes(fs.readFileSync(new URL(`../experiments/native-compiler/${f}.patch`, import.meta.url), 'utf8').trimEnd()), f)
})
test('a CI file has one job for each target and one for GNATprove, few rights and fixed versions', async () => {
  for (const { id, path } of await D.hosters()) {
    const p = await withCI(project('blink', ['pico', 'uno']), id), s = (await files(p))[path]; assert.ok(s, path)
    for (const j of ['pico', 'uno', 'prove']) assert.match(s, new RegExp(`^ *${j}:$`, 'm'), `${id}: ${j}`)
    assert.doesNotMatch(s, /secrets\.|_TOKEN|:latest|@v\d/i, id); if (id !== 'gitlab') { assert.match(s, /^permissions:\n  contents: read$/m); for (const [, v] of s.matchAll(/uses: \S+@(\S+)/g)) assert.match(v, /^[0-9a-f]{40}$/) }
  }
})
test('a CI file follows targets and runtime until somebody edits it', async () => {
  let p = await withCI(project('blink', ['pico', 'uno'])); const first = p.ci[GH]; p = { ...p, targets: ['pico'] }
  let d = await D.derive(p); assert.doesNotMatch(d.files[GH], /^  uno:$/m); assert.deepEqual(d.edited, [])
  d = await D.derive({ ...p, profile: 'embedded' }); assert.notEqual(d.files[GH], (await D.derive(p)).files[GH]); assert.deepEqual(d.edited, [])
  d = await D.derive({ ...p, ci: { [GH]: first.replaceAll('\n', '\r\n') } }); assert.deepEqual(d.edited, [], 'line ends of a checkout on Windows are no edit'); assert.doesNotMatch(d.files[GH], /^  uno:/m)
  for (const mine of [first.replace('  uno:', '  my_uno:'), first + '# more\n', first.replace(/^(# Once .*)$/m, '$1 # more'), 'on: push\n']) { d = await D.derive({ ...p, ci: { [GH]: mine } }); assert.equal(d.files[GH], mine); assert.deepEqual(d.edited, [GH]) }
})
/** What a YAML reader makes of the values that hold a path. Only the forms that the templates use. */
const plain = v => { if (v[0] === "'") { assert.match(v, /^'(?:[^']|'')*'$/); return v.slice(1, -1).replaceAll("''", "'") } assert.doesNotMatch(v, / #|: |:$|^[-?:](?: |$)|^[,[\]{}#&*!|>"%@`]/, v); return v }
test('a folder with any name reaches the shell and the artifacts', async () => {
  for (const folder of ["it's", 'a #b', '#a', 'my project', 'a: b', "'a' $HOME `x` \"y\"\\", 'grün/a&b;(c)', '-x', '-x y/-z']) for (const { id, path } of await D.hosters()) {
    const p = { ...project('blink', ['pico']), folder }, { text } = await D.ciFile(p, id), at = `${id}: ${folder}`
    const runs = [...text.matchAll(/^ *(?:- run|script): (sh .*)$/gm)].map(m => plain(m[1])); assert.equal(runs.length, 2, at)
    runs.forEach((r, i) => assert.equal(spawnSync('sh', ['-c', `sh() { printf '%s\\n' "$@"; }; ${r}`], { encoding: 'utf8' }).stdout, `${folder[0] === '-' ? './' : ''}${folder}/ada-machine.sh\n${['pico', 'prove'][i]}\n`, at))
    const paths = [...text.matchAll(/^ *(?:path: |- )(\S.*\/boards\/.*)$/gm)].map(m => plain(m[1])); assert.deepEqual(paths, [...id === 'gitlab' ? [`${folder}/boards/pico/bin/blink.uf2`, `${folder}/boards/pico/bin/blink.elf`] : [], `${folder}/boards/*/obj/gnatprove/gnatprove.out`], at)
    const again = await D.derive({ ...p, ci: { [path]: text } }), other = await D.derive({ ...p, folder: 'b', ci: { [path]: text } }); assert.deepEqual([again.other, again.edited, other.other], [{}, [], { [path]: folder }], at)
  }
})
test('the script starts in a folder whose name begins with "-", however it is called', async () => {
  for (const folder of ['-x', '-']) {
    const top = fs.mkdtempSync(path.join(os.tmpdir(), 'folder-')), p = { ...project('blink', ['pico']), folder }, { text } = await D.ciFile(p, 'github')
    try {
      fs.mkdirSync(path.join(top, folder)); fs.writeFileSync(path.join(top, folder, 'ada-machine.sh'), (await files(p))['ada-machine.sh'].replace(/^commit=/m, 'pwd; exit\n$&'))
      for (const run of [/^ *- run: (sh .*) pico$/m.exec(text)[1], `sh -- ${folder}/ada-machine.sh`]) { const r = spawnSync('sh', ['-c', run], { cwd: top, encoding: 'utf8', env: { ...process.env, OLDPWD: '/' } }); assert.deepEqual([r.stdout, r.stderr], [`${fs.realpathSync(top)}/${folder}\n`, ''], run) }
    } finally { fs.rmSync(top, { recursive: true }) }
  }
})
test('the folder is found in a CI file of an earlier version, which put it between quotes', async () => {
  for (const folder of ["it's", 'my project']) { const ci = { [GH]: `      - run: sh '${folder}/ada-machine.sh' pico\n` }, p = { ...project('blink', ['pico']), ci }; assert.deepEqual((await D.derive({ ...p, folder })).other, {}); assert.deepEqual((await D.derive({ ...p, folder: 'b' })).other, { [GH]: folder }) }
})
test('without a CI file there is none', async () => { assert.deepEqual(Object.keys(await files(project('blink'))).filter(f => /workflows|gitlab/.test(f)), []) })
test('sources and derived files make one tree, and it fits into a .zip', async () => {
  const p = project('blink', ['pico', 'uno']), all = { ...D.sourceFiles(p), ...await files(p) }; assert.ok(all['src/main.adb'] && all['boards/pico/board.ads'])
  const z = Buffer.from(await D.zip('blink', all)), v = z.length - 22; assert.equal(z.readUInt32LE(v), 0x06054b50); assert.equal(z.readUInt16LE(v + 10), Object.keys(all).length)
  const got = {}; for (let i = 0, at = z.readUInt32LE(v + 16); i < z.readUInt16LE(v + 10); i++) { const n = z.readUInt16LE(at + 28), o = z.readUInt32LE(at + 42), size = z.readUInt32LE(at + 24), name = z.toString('utf8', at + 46, at + 46 + n), from = o + 30 + z.readUInt16LE(o + 26) + z.readUInt16LE(o + 28); got[name] = z.toString('utf8', from, from + size); at += 46 + n + z.readUInt16LE(at + 30) + z.readUInt16LE(at + 32) }
  assert.deepEqual(got, Object.fromEntries(Object.entries(all).map(([k, t]) => ['blink/' + k, t])))
})
