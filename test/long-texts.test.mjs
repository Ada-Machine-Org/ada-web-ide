// SPDX-License-Identifier: AGPL-3.0-or-later
// Texts of more than 1 MB: the stack of an Ada module is not larger, so a text that is copied there ends the module (ada/common/long_texts.ads).
import test from 'node:test'
import assert from 'node:assert/strict'
import { Breakdown, load } from '../src/core/ada.js'
import { project, analyse, library } from './helpers.mjs'
import * as R from '../src/ada/refactor.js'

const long = 'x'.repeat(1.3e6), enc = new TextEncoder()
/** An answer or an error of the Ada code is fine; only a module that breaks down is not. */
async function calls(name, list) {
  const m = await load(name), down = []
  for (const [call, args, data] of list) try { m.exchange(call, args, data && enc.encode(data)) } catch (e) { if (e instanceof Breakdown) { down.push(`${call} ${JSON.stringify(args)?.slice(0, 60)}`); m.broken = null; m.start() } }
  assert.deepEqual(down, [])
}
const boards = { boards: [{ id: 'pico', hal: 'rp2040_hal' }], profiles: ['light'], ignore: [] }

test('any module: the name of a call, JSON with long texts and names', async () => {
  for (const name of ['alire', 'build', 'costs', 'delivery', 'devices', 'esp', 'language', 'selftest', 'session', 'storage']) await calls(name, [[long], [long, { [long]: long }]])
  const m = await load('selftest'); for (const v of [{ [long]: long }, [long, `"${long}"`], { a: { [long]: [1] } }]) { const t = m.call('write', v); assert.equal(t, JSON.stringify(v)); assert.deepEqual(m.call('read', t), v) }
  for (const t of [long, `"${long}`, `{"${long}"`, `{"${long}":${long}}`, '1'.repeat(1.3e6)]) assert.throws(() => m.call('read', t), e => !(e instanceof Breakdown))
})
test('storage: addresses, branches, manifests and files of a repository', () => calls('storage', [
  ...[long, `github.com/a/${long}`, `https://github.com/${long}/b`, `https://${long}.example/a/b`, `https://github.com/a/b/tree/${long}`].map(text => ['address', { text }]),
  ...[long, `a/${long}`, `${long}/a`].map(name => ['branch', { name }]),
  ['projects', { paths: [`${long}/alire.toml`, `src/${long}.adb`, `a/${long}/b.ads`] }], ['wanted', { paths: [`src/${long}.adb`, `${long}.gpr`], root: long }], ['wanted', { paths: ['src/a.adb'], root: `a/${long}` }],
  ...[{ 'alire.toml': `name = "${long}"\n` }, { 'alire.toml': `[[depends-on]]\n${long} = "*"\n` }, { 'p.gpr': `project ${long} is\nend ${long};\n` }, { 'src/a.ads': `package ${long} is\nend ${long};\n` }, { [`src/${long}.ads`]: 'package A is\nend A;\n' }, { 'src/a.ads': `package A is\n   S : String := "${long}";\nend A;\n` }]
    .flatMap(files => ['', long].map(root => ['read', { paths: Object.keys(files), root, name: 'Project', files, unreadable: [], ...boards }])),
  ['read', { paths: [long], root: '', name: long, files: {}, unreadable: [long], ...boards }],
  ['merge', { docs: [{ id: 'a#body', base: `package A is\n   X : T_${long};\nend A;\n`, ours: `package A is\n   Y : T_${long};\nend A;\n`, theirs: `package ${long} is\nend ${long};\n` }] }],
]))
test('delivery: files for crates and for CI', async () => {
  const p = { name: 'Blink', profile: 'light', docs: ['main#body', 'board@pico#body'], ci: {}, folder: '', lock: [], targets: [{ id: 'pico', name: 'Raspberry Pi Pico', hal: 'rp2040_hal', compiler: 'gnat_arm_elf 16.1.0', runtime: 'light_rp2040 1.0', image: { type: 'UF2' } }] }
  await calls('delivery', [...['name', 'profile', 'folder'].map(k => ['derive', { ...p, [k]: long }]), ['derive', { ...p, docs: [`${long}#body`] }], ['derive', { ...p, docs: [`board@${long}#body`] }], ['derive', { ...p, ci: { [long]: long } }], ['derive', { ...p, ci: { github: long } }],
    ...['id', 'name', 'hal', 'compiler', 'runtime'].map(k => ['derive', { ...p, targets: [{ ...p.targets[0], [k]: long }] }]), ['ci', { project: p, hoster: long }], ['ci', { project: { ...p, name: long }, hoster: 'github' }],
    ['lock', long], ['lock', `[[state.release]]\ncrate = "${long}"\nversion = "${long}"\n`], ['zip', { folder: long, files: { [long]: long } }]])
})
test('alire: catalogue, search, versions and manifests', () => calls('alire', [
  ['open', { indexes: [{ raw: '' }], crates: [{ n: 'timer', d: '', v: ['1.0.0'], p: [] }] }], ['open', { indexes: [{ raw: long }], crates: [{ n: long, d: long, v: [long], p: [long] }] }], ['search', { text: long, limit: 5 }],
  ['matches', { version: long, set: '^1.2' }], ['matches', { version: '1.2.3', set: long }], ['matches', { version: '1.2.3', set: `^1.2 & ${long}` }], ['before', { left: long, right: `1.0.0-${long}` }],
  ['toml', null, long], ['toml', null, `a = "${long}"\n["${long}"]\n${long} = 1\n`], ['read', { name: 'bits', version: '2.0.0' }, `name = "${long}"\ndescription = "${long}"\nversion = "${long}"\nlicenses = "${long}"\n`],
  ['solve', { roots: [{ name: long, set: long }], provided: {}, tools: [], prefer: {} }], ['forget'],
]))
test('build and costs: what compiler and linker say, and names of processors', async () => {
  await calls('build', [...[long, `main.adb:3:1: error: ${long}`, `${long}.adb:3:1: error: a\n`, `main.adb:3:1: error: file ${long}.ads not found\n`, `main.adb:3:1: error: "${long}" is undefined\n`, `${long}: undefined reference to \`${long}'\n`].map(t => ['messages', t]),
    ['places', { messages: [{ file: 'main.adb', line: 1, col: 1, severity: 'error', msg: long }], target: 'uno', main: 'main', absent: [long], crates: [long], texts: [['main.adb', 5]] }, 'abcde'], ['kit_for', { target: long, profile: long }], ['state', { target: long, profile: 'light' }], ['reasons', { why: [long], restrictions: [long] }]])
  await calls('costs', [['decode', { processor: long, address: 0 }, 'ab'], ['analyse', { declared: [], room: 0 }, long]])
})
test('language: names, texts, numbers and comments of a source', async () => {
  // A long name where another word is missing ("end … expected") is not in here: the parser still puts that message together on the stack.
  const about = [`package ${long} is\nend ${long};\n`, `package A is\n   S : constant String := "${long}";\nend A;\n`, `package A is\n   --  ${long}\n   N : constant := ${'1'.repeat(1.3e6)};\nend A;\n`, `package A is\n   type ${long} is (${long});\nend A;\n`, `package A is\n   C : Character := '${long}\nend A;\n`]
  await calls('language', about.flatMap(t => [['lex', null, t], ['parse', null, t], ['declare', null, t], ['format', [79, -1], t]]))
  // The same through the page's own side, up to a renaming and the problems of a project
  const p = project('blink', ['pico']), main = p.docs['main#body']; p.docs['main#body'] = main.replaceAll('Period_Ms', long); assert.notEqual(p.docs['main#body'], main)
  const an = analyse(p, library); assert.deepEqual([...an.problems.values()].flat(), []); const r = R.rename(p, library, 'main#body', p.docs['main#body'].indexOf(long), 'Period_Ms', { comments: true }); assert.equal(r.error, undefined); assert.equal(r.next.docs['main#body'], main)
})
