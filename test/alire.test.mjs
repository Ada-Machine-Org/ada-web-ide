// SPDX-License-Identifier: AGPL-3.0-or-later
// Crates from Alire: the Ada module, and fetching with a pretended GitHub. No network.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { load } from '../src/core/ada.js'
import { Alire, AlireError, Store, hostOf, planned, loaded, compilers } from '../src/platform/alire.js'
import { analyse, clashes } from '../src/platform/project.js'
import { derivedFiles, readLock } from '../src/platform/delivery.js'
import { Storage, merge } from '../src/storage/storage.js'
import { Folder } from '../src/storage/folder.js'
import { FakeFolder } from './fake-hosts.mjs'
import { program, place } from '../src/platform/program.js'
import { build, CompileError } from '../src/compiler/driver.js'
import { unpack } from '../src/compiler/tools.js'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { library, project } from './helpers.mjs'
import { answer, catalogue, CRATES, sha } from './fake-github.mjs'

const m = await load('alire'), enc = new TextEncoder(), toml = t => m.exchange('toml', null, enc.encode(t)).value
const read = (name, t) => m.exchange('read', { name }, enc.encode(t)).value
const real = JSON.parse(fs.readFileSync(new URL('../data/crates.json', import.meta.url)))
class Memory extends Store { open() { return Promise.resolve(null) } }
/** change(url, answer) may replace what GitHub says. */
const github = (change = (u, a) => a, more = {}) => { const asked = [], a = new Alire({ catalogue: async () => catalogue, store: new Memory(), get: async u => { asked.push(u); const r = change(u, answer(u)); if (!r) throw new TypeError('no network'); return new Response(r.body, { status: r.status, headers: r.headers }) }, ...more }); return { a, asked } }
const fails = (p, kind, text) => assert.rejects(p, e => { assert.ok(e instanceof AlireError, e.stack); assert.equal(e.kind, kind); assert.match(e.message, text); return true })

test('TOML: values, tables, comments and strings over several lines', () => {
  assert.deepEqual(toml('a = 1 # one\nb.c = "x\\u00e9\\n"\n"q r" = \'\\n\'\n[t.u]\nv = [1, 2.5, # two\n true,]\nw = {x = 1, y = "z"}\n[[l]]\nn = 1\n[[l]]\nn = 0x1F\n[l.sub]\nk = false\n'),
    { a: 1, b: { c: 'xé\n' }, 'q r': '\\n', t: { u: { v: [1, 2.5, true], w: { x: 1, y: 'z' } } }, l: [{ n: 1 }, { n: 31, sub: { k: false } }] })
  assert.equal(toml('s = """\r\none\r\n  two \\\n   three"""\n').s, 'one\n  two three'); assert.equal(toml("s = '''a\\b''c'''").s, "a\\b''c")
  // Names with very many parts, as values with very many levels, are refused; they used to stop the module.
  const deep = n => 'a.'.repeat(n - 1) + 'a'; for (const ok of [`[${deep(100)}]`, `${deep(100)} = 1`]) toml(ok); for (const bad of [`[${deep(101)}]`, `${deep(101)} = 1`, `[${deep(100000)}]`, `${deep(100000)} = 1`, `[[${deep(100000)}]]`, `a = ${`{${deep(60)} = `.repeat(2)}1}}`]) assert.throws(() => toml(bad), /line 1: nested too deeply/)
  for (const bad of ['a = ', 'a = 1\na = 2', '[t]\n[t]', 'a = "x', 'a = [1 2]', 'a = {b = 1', 'a = 1 b = 2']) assert.throws(() => toml(bad), /line \d/, bad)
})
test('version sets mean what they mean in Alire', () => {
  const is = (v, s) => m.call('matches', { version: v, set: s })
  for (const [v, s, want] of [['1.2.3', '^1.2', true], ['2.0.0', '^1.2', false], ['1.1.9', '^1.2', false], ['0.7.0', '^0.4', true], ['1.2.9', '~1.2.3', true], ['1.3.0', '~1.2.3', false], ['2.0.4', '~2', true], ['1.0.0', '1.0', true], ['1.0.1', '1.0', false],
    ['3.0.0', '>=1 & <3', false], ['2.9.9', '>=1 & <3', true], ['5.0.0', '^1 | ^5', true], ['1.0.0', '/=1.0.0', false], ['9.9.9', '*', true], ['2.0.0-rc1', '>=2.0.0', false], ['2.0.0-rc1', '<2.0.0', true], ['1.5.0', '(^1 & /=1.5.0) | ^2', false]]) assert.equal(is(v, s), want, `${v} in ${s}`)
  assert.equal(m.call('before', { left: '1.0.0-alpha.2', right: '1.0.0-alpha.10' }), true); assert.equal(m.call('before', { left: '1.10.0', right: '1.9.0' }), false)
})
test('a manifest is read without its authors, and settled for one system', () => {
  const r = read('x', 'name = "x"\nversion = "1.0"\ndescription = "d"\nauthors = ["Jane Doe"]\nmaintainers = ["Jane Doe <jane@example.com>"]\n[[depends-on]]\na = "^1"\n[[depends-on]]\n[depends-on."case(os)"]\nlinux = { l = "*" }\nwindows = { w = "*" }\n[origin]\nurl = "git+https://github.com/a/x"\ncommit = "0123456789012345678901234567890123456789"\n')
  assert.doesNotMatch(JSON.stringify(r), /jane/i); assert.equal(r.version, '1.0.0'); assert.deepEqual(r.depends.map(d => d.name), ['a', 'l']); assert.equal(r.origin.repo, 'a/x'); assert.equal(r.origin.fixed, true)
})
test('all licences are named, provided names are in lower case, and a case without a branch leaves nothing behind', () => {
  const r = read('x', 'name = "x"\nversion = "1.0.0"\nlicenses = ["MIT", "ISC", "Zlib"]\nprovides = ["Clock=1.0.0"]\nproject-files = ["x.gpr", {"case(os)" = {windows = "w.gpr"}}, {"case(os)" = {linux = "l.gpr"}}]\n')
  assert.equal(r.licenses, 'MIT, ISC, Zlib'); assert.deepEqual(r.provides, [{ name: 'clock', version: '1.0.0' }]); assert.deepEqual(r.projects, ['x.gpr', 'l.gpr'])
})
test('the catalogue has no names or addresses of people and finds the crates of the start list', () => {
  assert.doesNotMatch(JSON.stringify(real), /[\w.]+@[\w-]+\.\w/); m.call('open', real)
  for (const n of ['atomic', 'bbqueue', 'cobs', 'cortex_m', 'geste', 'littlefs', 'tiny_text', 'usb_embedded']) assert.equal(m.call('search', { text: n, limit: 1 }).crates[0].name, n)
  const r = m.call('search', { text: 'sha', limit: 5 }); assert.equal(r.crates.length, 5); assert.ok(r.found > 5); assert.equal(m.call('search', { text: 'zzzqqq', limit: 5 }).found, 0)
})
test('licences are found as they are written', () => {
  m.call('open', { indexes: [], crates: [{ n: 'one', d: '', v: ['1.0.0'], l: 'Apache-2.0 OR GPL-3.0-or-later' }] })
  for (const text of ['apache-2.0', 'GPL-3.0', 'apache']) assert.equal(m.call('search', { text, limit: 5 }).found, 1, text)
})

test('the newest versions that fit are taken, and stay when a crate is added', async () => {
  const { a } = github(); let r = await a.solve(['bits']); assert.deepEqual(r.map(x => x.version), ['2.0.0'])
  r = await a.solve(['littlefs', 'bits']); assert.deepEqual(r.map(x => `${x.name} ${x.version}`), ['bits 1.2.0', 'littlefs 1.0.0'])
  const lock = { crates: r.map(x => x.name === 'bits' ? read('bits', answer(catalogue.indexes[0].raw + 'index/bi/bits/bits-1.0.0.toml').body) : x) }
  assert.deepEqual((await a.solve(['littlefs', 'streamer'], lock)).find(x => x.name === 'bits').version, '1.0.0')
  await fails(a.solve(['littlefs', 'old_friend']), 'conflict', /bits/); await fails(a.solve(['littlefs', 'old_friend']), 'conflict', /old_friend|littlefs/i)
})
test('the compiler is given: another version of it is a reason, a prover is not needed', () => {
  const crate = (name, depends) => m.call('known', { ...read(name, answer(catalogue.indexes[0].raw + 'index/bi/bits/bits-1.0.0.toml').body.replace('name = "bits"', `name = "${name}"`)), depends })
  const solve = set => { m.call('open', { ...catalogue, crates: [{ n: 'one', d: '', v: ['1.0.0'] }] }); crate('one', [{ name: 'gnat', set }, { name: 'gnatprove', set: '^12' }]); return m.call('solve', { roots: [{ name: 'one', set: '*' }], provided: compilers, tools: ['gnatprove'], prefer: {} }) }
  assert.equal(solve('>=14').crates.length, 1); assert.match(solve('^13').why, /gnat \^13.*16\.1\.0/)
})
test('a crate in use that provides a name is taken for it, in another version if need be', () => {
  /** crates: { name: { version: [depends, provides] } }, "name set" and "name=version" */
  const solve = (crates, ...roots) => {
    m.call('open', { indexes: [{ raw: '' }], crates: Object.entries(crates).map(([n, v]) => ({ n, d: '', v: Object.keys(v), p: Object.values(v).flatMap(([, p]) => p ? [p.split('=')[0]] : []) })) })
    for (const [name, v] of Object.entries(crates)) for (const [version, [d, p]] of Object.entries(v)) m.call('known', { name, version, depends: d ? [{ name: d.split(' ')[0], set: d.split(' ')[1] || '*' }] : [], provides: p ? [{ name: p.split('=')[0], version: p.split('=')[1] }] : [], forbids: [], available: true, origin: {} })
    const r = m.call('solve', { roots: roots.map(name => ({ name, set: '*' })), provided: {}, tools: [], prefer: {} }); return r.why || r.crates.map(c => `${c.name} ${c.version}`).sort().join(', ')
  }
  const esp = { '1.0.0': ['', 'clock=1.0.0'] }, arm = { '2.0.0': ['', 'clock=2.0.0'], '1.0.0': ['', 'clock=1.0.0'] }
  assert.equal(solve({ esp, arm, timer: { '1.0.0': ['clock'] } }, 'arm', 'timer'), 'arm 2.0.0, timer 1.0.0'); assert.equal(solve({ esp, arm, timer: { '1.0.0': ['clock'] } }, 'timer', 'arm'), 'arm 2.0.0, timer 1.0.0')
  assert.equal(solve({ arm, timer: { '1.0.0': ['clock'] } }, 'arm', 'timer'), 'arm 2.0.0, timer 1.0.0'); assert.equal(solve({ arm, timer: { '1.0.0': ['clock ^1'] } }, 'arm', 'timer'), 'arm 1.0.0, timer 1.0.0')
  assert.match(solve({ arm, timer: { '1.0.0': ['clock ^3'] } }, 'arm', 'timer'), /^timer 1\.0\.0 needs clock \^3, but no crate that provides it fits\.$/); assert.match(solve({ timer: { '1.0.0': ['clock'] } }, 'timer'), /clock, which is not in the index/)
})
test('what a crate forbids holds in whatever order the crates are looked at', () => {
  /** crates: { name: { version: { depends, provides, forbids } } }: names, and "name=version" for provides */
  const solve = (crates, roots, provided = {}) => {
    m.call('open', { indexes: [{ raw: '' }], crates: Object.entries(crates).map(([n, v]) => ({ n, d: '', v: Object.keys(v), p: Object.values(v).flatMap(r => (r.provides || []).map(p => p.split('=')[0])) })) })
    const any = l => (l || []).map(name => ({ name, set: '*' })); for (const [name, v] of Object.entries(crates)) for (const [version, r] of Object.entries(v)) m.call('known', { name, version, depends: any(r.depends), forbids: any(r.forbids), provides: (r.provides || []).map(p => ({ name: p.split('=')[0], version: p.split('=')[1] })), available: true, origin: {} })
    const r = m.call('solve', { roots: any(roots), provided, tools: [], prefer: {} }); return r.why || r.crates.map(c => `${c.name} ${c.version}`).sort().join(', ')
  }
  const both = (crates, a, b, provided) => [solve(crates, [a, b], provided), solve(crates, [b, a], provided)], one = r => ({ '1.0.0': r }), arm = one({ provides: ['clock=1.0.0'] }), timer = one({ depends: ['clock'] })
  // A crate that comes in only because it provides something is forbidden by its own name, and by the names it provides.
  for (const why of both({ x: one({ forbids: ['arm'] }), arm, timer }, 'x', 'timer')) assert.match(why, /x 1\.0\.0 cannot be used together with arm/)
  for (const got of both({ x: one({ forbids: ['arm'] }), arm, esp: arm, timer }, 'x', 'timer')) assert.equal(got, 'esp 1.0.0, timer 1.0.0, x 1.0.0')
  for (const why of both({ x: one({ forbids: ['clock'] }), arm }, 'x', 'arm')) assert.match(why, /cannot be used together with/)
  // The same for what is there already; a version that does without it is the way out.
  const x = one({ forbids: ['gnat'] }), gnat = { gnat: '16.1.0' }
  for (const why of both({ x, y: one({ depends: ['gnat'] }) }, 'x', 'y', gnat)) assert.match(why, /x 1\.0\.0 cannot be used together with gnat/)
  for (const got of both({ x, y: { '2.0.0': { depends: ['gnat'] }, '1.0.0': {} }, z: one({ depends: ['x'] }) }, 'y', 'z', gnat)) assert.equal(got, 'x 1.0.0, y 1.0.0, z 1.0.0')
  // Who provides and forbids a name wants to be the only one with it, as in Alire.
  const only = one({ provides: ['clock=1.0.0'], forbids: ['clock'] }); for (const got of both({ only, timer }, 'only', 'timer')) assert.equal(got, 'only 1.0.0, timer 1.0.0')
  for (const why of both({ only, arm }, 'only', 'arm')) assert.match(why, /cannot be used together with/)
  // A crate cannot come in while another one stands for its name, so that one has to go.
  const roots = ['esp', 'arm', 'clock'], esp = one({ provides: ['arm=1.0.0'] }); for (const l of [roots, [...roots].reverse()]) assert.equal(solve({ esp, arm }, l), 'arm 1.0.0, esp 1.0.0')
})

/** The plan for one crate from its files. */
const plan = (files, more = '', taken = {}) => {
  const r = read('x', `name = "x"\nversion = "1.0.0"\ndescription = "d"\n${more}\n[origin]\nurl = "git+https://github.com/a/x"\ncommit = "0123456789012345678901234567890123456789"\n`), tree = Object.entries(files).map(([path, t]) => t === null ? { path, type: 'commit', sha: '0' } : { path, type: 'blob', sha: sha(t), size: t.length })
  for (let have = {}; ;) { const p = m.call('plan', { release: r, releases: [r], tree, files: have, taken }); if (!p.need) return p; for (const f of p.need) have[f] = files[f] }
}
const names = p => (assert.equal(p.refuse, undefined), p.files.map(f => f.file).sort())
test('project files: folders, scenario variables, names and settings', () => {
  const x = 'package X is\nend X;\n'
  assert.deepEqual(names(plan({ 'x.gpr': 'project X is\n type T is ("a", "b");\n V : T := external ("X_V", "b");\n case V is when "a" => for Source_Dirs use ("one"); when "b" => for Source_Dirs use ("src/**"); end case;\n package Compiler is for Default_Switches ("Ada") use ("-gnatp", "-O3", "-g"); end Compiler;\nend X;', 'one/no.ads': x, 'src/x.ads': x, 'src/deep/x-y.ads': x, 'other/z.ads': x })), ['x-y.ads', 'x.ads'])
  assert.deepEqual(names(plan({ 'x.gpr': 'project X is\n for Source_Dirs use ("src");\n for Excluded_Source_Files use ("b.ads");\n package Naming is\n for Spec ("X") use "x_board.ads";\n end Naming;\nend X;', 'src/x_board.ads': x, 'src/b.ads': x })), ['x.ads'])
  const p = plan({ 'x.gpr': 'with "config/x_config.gpr";\nproject X is\n for Source_Dirs use ("src", "config");\nend X;', 'src/x.ads': x }, '[configuration.variables]\nSize = {type = "Integer", first = 1, last = 9, default = 4}\nMode = {type = "Enum", values = ["fast", "small"], default = "small"}\n[configuration.values]\nx.Size = 7\n')
  assert.deepEqual(names(p), ['x.ads']); assert.match(p.generated['x_config.ads'], /Size : constant := 7;/); assert.match(p.generated['x_config.ads'], /type Mode_Kind is \(fast, small\);\s+Mode : constant Mode_Kind := small;/i)
})
test('settings with fractions keep their value and are real literals of Ada', () => {
  const x = 'package X is\nend X;\n', literal = (value, more = '') => /^ {3}R : constant := (.*);$/m.exec(plan({ 'x.gpr': 'project X is\nend X;', 'x.ads': x }, `[configuration.variables]\nR = {type = "Real", default = ${value}${more}}\n`).generated['x_config.ads'])[1]
  for (const [v, want] of [['0.30000000000000004', '0.30000000000000004'], ['0.1', '0.1'], ['-2.5', '-2.5'], ['5.0', '5.0'], ['-7', '-7.0'], ['0.0', '0.0'], ['1234.5678', '1234.5678'], ['0.001', '0.001'], ['1e100', '1.0E+100'], ['6.02214076e23', '6.02214076E+23'], ['1.7976931348623157e308', '1.7976931348623157E+308'], ['1.5e-9', '1.5E-9'], ['9007199254740993.0', '9007199254740992.0'], ['123456789012345678.0', '1.2345678901234568E+17']]) { assert.equal(literal(v), want, v); assert.equal(+want, +v) }
  assert.equal(literal('1.5', ', first = 0.30000000000000004'), '1.5')
})
test('project files: names without dots, folders left out, folders of other projects and separators', () => {
  const x = 'package X is\nend X;\n', g = b => `project X is\n${b}\nend X;`, src = { 'src/x.ads': x, 'src/a/y.ads': x, 'src/a/b/z.ads': x }
  assert.deepEqual(names(plan({ 'x.gpr': g('package Naming is\n for Dot_Replacement use "";\nend Naming;'), 'x.ads': x })), ['x.ads'])
  assert.deepEqual(names(plan({ 'x.gpr': g('for Source_Dirs use ("src/**");\nfor Excluded_Source_Dirs use ("src/*");'), ...src })), ['x.ads', 'z.ads'])
  assert.deepEqual(names(plan({ 'x.gpr': g('for Source_Dirs use ("src/*");'), ...src })), ['y.ads'])
  // The folder of a project stays the same wherever it is used, also in its variables.
  const s = { 'sub/s.gpr': 'project S is\n Here := Project\'Project_Dir & "src";\n for Source_Files use ();\nend S;', 'sub/src/x.ads': x, 'src/no.ads': x }
  for (const dir of ["S'Project_Dir & \"src\"", "S'Project_Dir & \"/src\"", 'S.Here', "Project'Project_Dir & \"sub/src\""]) assert.deepEqual(names(plan({ 'x.gpr': 'with "sub/s.gpr";\n' + g(`for Source_Dirs use (${dir});`), ...s })), ['x.ads'], dir)
  assert.match(plan({ 'x.gpr': g('for Source_Dirs use (Project\'Project_Dir & "../src");'), ...src }).refuse, /outside the crate/)
  assert.deepEqual(names(plan({ 'x.gpr': g('for Source_Dirs use (Project\'Project_Dir & "*");'), ...src })), ['x.ads'])
  assert.deepEqual(names(plan({ 'x.gpr': g('for Source_Dirs use Split ("src-, src-a", ", ");'), 'src-/x.ads': x, 'src-a/y.ads': x })), ['x.ads', 'y.ads'])
  assert.deepEqual(names(plan({ 'x.gpr': g('for Source_Dirs use External_As_List ("DIRS", "::");'), 'one/x.ads': x, 'two/y.ads': x }, '[gpr-set-externals]\nDIRS = "::one::two"\n')), ['x.ads', 'y.ads'])
})
test('what cannot be compiled here is refused with the reason', () => {
  const x = 'package X is\nend X;\n', g = b => `project X is\n${b}\nend X;`
  for (const [files, why, more, taken] of [
    [{ 'x.gpr': g('for Languages use ("Ada", "C");\nfor Source_Dirs use ("src");'), 'src/x.ads': x, 'src/y.c': 'int y;' }, /C or assembler \(y\.c\)/],
    [{ 'x.gpr': 'project X extends "y.gpr" is\nend X;', 'x.ads': x }, /extends another project/],
    [{ 'x.gpr': 'aggregate project X is\n for Project_Files use ("a.gpr");\nend X;', 'x.ads': x }, /combines several/],
    [{ 'x.gpr': g('for Source_Dirs use ("lib");'), lib: null }, /git submodule/],
    [{ 'x.gpr': g('case external ("SECRET") is when "a" => for Source_Dirs use ("a"); when others => for Source_Dirs use ("b"); end case;'), 'a/x.ads': x }, /not known|SECRET/],
    [{ 'x.gpr': g('for Source_Dirs use ("src");'), 'src/x.ads': x }, /crate y has a file with the same name/, '', { 'x.ads': 'y' }],
    [{ 'x.gpr': g('for Source_Dirs use ("src");'), 'src/x.ads': x }, /script/, '[[actions]]\ntype = "pre-build"\ncommand = ["sh", "x.sh"]\n'],
    [{ 'x.gpr': g('for Source_Dirs use ("**");\nfor Excluded_Source_Dirs use (external ("Q"));'), 'src/x.ads': x }, /takes the folders it leaves out from a setting that is not known/],
    ...[['first = 1.5', /expected a whole number/], ['last = 9223372036854775807', /too large to be kept exactly/], ['last = 9007199254740993', /too large to be kept exactly/]].map(([b, why]) => [{ 'x.gpr': g(''), 'x.ads': x }, why, `[configuration.variables]\nSize = {type = "Integer", default = 4, ${b}}\n`]),
    [{ 'x.gpr': g('for Source_Dirs use ("../src");'), 'src/x.ads': x }, /outside the crate/], [{ 'readme.md': '' }, /x\.gpr is missing/]]) assert.match(plan(files, more, taken).refuse || 'accepted', why)
})
test('the checksum of a file is the one Git gives it', () => { for (const t of ['', 'x', 'é\r\n', 'a'.repeat(55), 'b'.repeat(64), 'c'.repeat(100000)]) assert.equal(m.exchange('blob', null, enc.encode(t)).value, sha(t)) })

test('nothing is fetched before a crate is added; a second time nothing is fetched at all', async () => {
  const { a, asked } = github(); await a.search('bits'); assert.deepEqual(asked, [])
  const { lock, crates } = await a.add('littlefs', [], null, {}); assert.deepEqual(crates.map(c => `${c.name} ${c.version}`), ['bits 1.2.0', 'littlefs 1.0.0']); assert.deepEqual(Object.keys(crates[1].files).filter(f => !/_config/.test(f)).sort(), ['littlefs.adb', 'littlefs.ads'])
  assert.ok(asked.every(u => /^https:\/\/(raw\.githubusercontent|api\.github)\.com\//.test(u))); assert.ok(!asked.some(u => /README|tests/.test(u))); assert.doesNotMatch(JSON.stringify(lock), /jane/i); assert.doesNotMatch(JSON.stringify([...a.store.memory]), /jane/i)
  const n = asked.length; await a.add('littlefs', [], lock, {}); assert.equal(asked.length, n); assert.equal((await a.sources(lock.crates, {}, { online: false })).length, 2)
  await fails(github().a.sources(lock.crates, {}, { online: false }), 'missing', /not in this browser/)
})
test('trouble with GitHub is said in words, and nothing half-loaded is used', async () => {
  await fails(github(() => null).a.add('bits', [], null, {}), 'offline', /cannot be reached/)
  await fails(github((u, a) => /api\./.test(u) ? { status: 403, body: '', headers: { 'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1700000000' } } : a).a.add('bits', [], null, {}), 'limit', /60.*Try again after \d\d:\d\d/)
  await fails(github((u, a) => /api\./.test(u) ? { status: 404, body: '' } : a).a.add('bits', [], null, {}), 'gone', /does not have/)
  await fails(github((u, a) => /bits\.ads$/.test(u) ? { status: 200, body: a.body + ' ' } : a).a.add('bits', [], null, {}), 'changed', /bits\.ads.*not used/)
  await fails(github().a.add('with_c', [], null, {}), 'refused', /with_c 1\.0\.0 cannot be compiled here.*helper\.c/); await fails(github().a.add('bits', [], null, { 'bits.ads': 'machine' }), 'refused', /machine/)
  const { a } = github(), { lock } = await a.add('bits', [], null, {}); lock.crates[0].sum = sha('other'); await fails(a.sources(lock.crates), 'changed', /have changed/)
})
test('crates on gitlab.com are loaded with the same checks', async () => {
  const only = change => github((u, a) => /^https:\/\/gitlab\.com\//.test(u) ? change(u, a) : a).a.add('framing', [], null, {})
  const { a, asked } = github(), { lock, crates } = await a.add('framing', [], null, {}); assert.deepEqual(crates.map(c => c.name), ['bits', 'framing']); assert.match(crates[1].specs['framing.ads'], /Limit/)
  const mine = asked.filter(u => /gitlab/.test(u)); assert.ok(mine.every(u => u.startsWith('https://gitlab.com/api/v4/projects/made-up%2Fsmall%2Fcrates%2Fframing/repository/'))); assert.equal(mine.filter(u => /\/tree\?/.test(u)).length, 3, 'three pages of the list'); assert.equal(mine.length, 5, 'the project file and one source, nothing else')
  assert.deepEqual([hostOf(lock.crates[0]), hostOf(lock.crates[1]), crates[1].web, crates[1].fixed], ['GitHub', 'gitlab.com', `https://gitlab.com/made-up/small/crates/framing/-/tree/${lock.crates[1].origin.ref}`, true]); assert.deepEqual(await readLock(JSON.stringify(lock)), lock.crates)
  const n = asked.length; await a.add('framing', [], lock, {}); assert.equal(asked.length, n); assert.equal((await a.sources(lock.crates, {}, { online: false })).length, 2)
  await fails(only(() => null), 'offline', /^gitlab\.com cannot be reached/); await fails(only(() => ({ status: 429, body: '' })), 'limit', /^gitlab\.com .*in an hour/); await fails(only(() => ({ status: 404, body: '' })), 'gone', /^gitlab\.com does not have/)
  await fails(only((u, a) => /blobs/.test(u) ? { ...a, body: a.body + ' ' } : a), 'changed', /not used/); await fails(only((u, a) => /tree/.test(u) ? { status: 200, body: '{}' } : a), 'offline', /^gitlab\.com sent an answer that cannot be read/)
  // GitLab names no sizes, so these are counted as the files arrive. A list that never ends is given up.
  const big = 'x'.repeat(6_000_001), name = sha(big); await fails(only((u, a) => /blobs/.test(u) && u.includes(name) ? { status: 200, body: big } : /tree/.test(u) ? { ...a, body: a.body.replace(sha(CRATES.framing['1.0.0'].files['src/framing.ads']), name) } : a), 'refused', /too large/)
  let pages = 0; await fails(only((u, a) => /tree/.test(u) ? (pages++, { status: 200, body: JSON.stringify(Array(100).fill({ id: '0', type: 'blob', path: 'x' })) }) : a), 'refused', /too many files/); assert.equal(pages, 100)
  // A lock cannot lead elsewhere on that host, nor mix the two.
  const o = lock.crates[1].origin, bad = change => readLock(JSON.stringify({ crates: [{ ...lock.crates[1], origin: { ...o, ...change } }] }))
  for (const change of [{ raw: 'https://gitlab.com/api/v4/projects/other%2Fname/repository/blobs/' }, { tree: o.tree + '&page=2' }, { web: 'https://gitlab.com/other/name' }, { host: 'github.com' }, { host: 'example.org' }, { host: undefined }, { repo: 'made-up' }, { repo: 'a/-/b' }, { ref: 'main' }]) assert.deepEqual(await bad(change), [], JSON.stringify(change)); assert.equal((await bad({})).length, 1)
})
test('addresses that the page can read, and those it cannot', () => {
  const at = (url, commit = '') => read('x', `name = "x"\nversion = "1.0.0"\ndescription = "d"\n[origin]\nurl = "${url}"\n${commit && `commit = "${commit}"\n`}`).origin, c = 'a'.repeat(40), api = 'https://gitlab.com/api/v4/projects/'
  for (const url of ['git+https://gitlab.com/a/x.git', 'git+https://www.gitlab.com/a/x', 'https://gitlab.com/a/x/']) { const o = at(url, c); assert.deepEqual([o.host, o.repo, o.ref, o.fixed, o.raw, o.tree, o.web], ['gitlab.com', 'a/x', c, true, `${api}a%2Fx/repository/blobs/`, `${api}a%2Fx/repository/tree?recursive=true&per_page=100&ref=${c}`, `https://gitlab.com/a/x/-/tree/${c}`], url) }
  assert.equal(at('git+https://gitlab.com/a/b/c/x.git', c).repo, 'a/b/c/x'); const o = at('https://gitlab.com/a/x/-/archive/v1.0+b/x-v1.0+b.tar.gz'); assert.deepEqual([o.repo, o.ref, o.fixed], ['a/x', 'v1.0+b', false]); assert.match(o.tree, /&ref=v1\.0%2Bb$/)
  for (const url of ['https://gitlab.com/a/x', 'https://gitlab.com/x', 'https://gitlab.com/a/x/-/releases/v1/downloads/x.tgz', 'https://gitlab.com/../x/-/archive/v1/x.zip']) assert.match(at(url).refuse || url, /address is unusual/)
  for (const h of ['codeberg.org', 'gitlab.example.org', 'gitlab.com.example.org', 'sourceforge.net']) assert.match(at(`git+https://${h}/a/x.git`, c).refuse, new RegExp(`its sources are at ${h.replaceAll('.', '\\.')}; the page can only read crates from GitHub and gitlab\\.com`))
})
/** The same plan as somebody else may have written it: other sources under the same names and versions. */
const forked = lock => JSON.parse(JSON.stringify({ crates: lock.crates.map(({ sum, ...r }) => r) }).replaceAll('made-up/', 'fork/'))
test('what the lock of another project says stays with that project', async () => {
  const { a } = github(), own = await a.add('bits', [], null, {}), lock = forked(own.lock), of = (lock, crates) => loaded({ crates: ['bits'], lock }, { crates }).length
  assert.equal((await readLock(JSON.stringify(lock))).length, 1); const other = await a.add('bits', ['bits'], lock, {}); assert.match(other.crates[0].specs['bits.ads'], /Forked/); assert.match(other.lock.crates[0].origin.web, /fork/)
  assert.deepEqual([of(own.lock, own.crates), of(other.lock, other.crates), of(own.lock, other.crates), of(other.lock, own.crates), of(lock, own.crates)], [1, 1, 0, 0, 0]); assert.notEqual(own.crates[0].id, other.crates[0].id)
  const next = await a.add('bits', [], null, {}); assert.match(next.lock.crates[0].origin.web, /made-up/); assert.doesNotMatch(next.crates[0].specs['bits.ads'], /Forked/)
  // The same sources with other settings, from the release or from a crate next to it, are not the same crate.
  const set = structuredClone(own.lock); set.crates[0].ada_version = ['-gnat95']; assert.equal(of(set, own.crates), 0)
  const near = structuredClone(own.lock); near.crates.push({ ...structuredClone(near.crates[0]), name: 'near', config: { values: { bits: { Size: 7 } } } }); assert.equal(loaded({ crates: ['bits', 'near'], lock: near }, own).length, 0)
})

const dir = fileURLToPath(new URL('../compiler', import.meta.url)); let kit
const compiler = () => kit ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/pico.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map), 2), units: new Map() } })()
after(async () => { (await kit)?.close() })
/** The blink sample with a crate, whose main program also does what is given. */
async function using(name, line, withs = name) {
  const { a } = github(), { lock, crates } = await a.add(name, [], null, {}), p = { ...project('blink', ['pico']), crates: [name], lock }, lib = { ...library, crates: [...library.crates, ...crates] }, id = Object.keys(p.docs).find(d => /^(main|blink)#body/.test(d))
  p.docs[id] = p.docs[id].replace(/^with /m, `with ${withs};\nwith `).replace(/\bbegin\b/, `Extra : Integer := 1000 with Volatile;\nbegin\n   ${line}\n`); return { p, lib, id }
}
const problemsOf = (p, lib) => [...analyse(p, lib).problems.values()].flat().filter(x => x.severity === 'error').map(x => x.msg)
const compile = async (p, lib) => { const { library, exec, units } = await compiler(), prog = program(p, 'pico', lib); return { prog, r: await build({ kit: 'pico', ...prog, library, exec, units }) } }

test('the IDE knows a loaded crate and what it needs, and the manifest names its version', async () => {
  const { p, lib } = await using('littlefs', 'Extra := Littlefs.Blocks (Extra);'); assert.deepEqual(problemsOf(p, lib), []); assert.deepEqual(planned(p).map(r => r.name), ['bits', 'littlefs']); assert.equal(loaded(p, lib).length, 2)
  const q = { ...p, docs: { ...p.docs, 'bits#spec': 'package Bits is\n   X : constant := 1;\nend Bits;\n' } }; assert.deepEqual(clashes(q, loaded(q, lib)), [{ doc: 'bits#spec', crate: 'bits', fixed: false }]); assert.match(problemsOf(q, lib).join(), /crate bits has a unit with this name too; rename this one with F2/)
  assert.match(problemsOf({ ...p, docs: Object.fromEntries(Object.entries(p.docs).map(([d, t]) => [d, t.replace('Littlefs.Blocks', 'Littlefs.Blokcs')])) }, lib).join(), /Blokcs/i)
  const toml = (await derivedFiles(p))['alire.toml']; assert.match(toml, /littlefs = "=1\.0\.0"/); assert.doesNotMatch(toml, /bits =/)
})
test('a crate is compiled with the project; one the runtime cannot carry is reported at its with clause', async () => {
  const { p, lib } = await using('littlefs', 'Extra := Littlefs.Blocks (Extra);'), { r } = await compile(p, lib); assert.deepEqual(r.problems, []); assert.ok(r.units > 17)
  const s = await using('streamer', 'null;')
  await assert.rejects(compile(s.p, s.lib), e => { assert.ok(e instanceof CompileError, e.stack); const q = place(program(s.p, 'pico', s.lib), e.problems.find(x => x.severity === 'error'), 'pico'); assert.equal(q.crate, 'streamer'); assert.match(q.msg, /^crate streamer: the runtime of this board has no Ada\.Streams/); assert.equal(q.doc, s.id); return true })
  const q = { ...s.p, crates: ['with_c'], lock: null }; await assert.rejects(compile(q, library), e => { assert.match(place(program(q, 'pico', library), e.problems[0], 'pico').msg, /streamer\.ads" not found\. The sources of with_c are not here/); return true })
})
test('a crate that provides what another one needs is planned, stored and compiled', async () => {
  const files = (n, f, t) => ({ [`${n.toLowerCase()}.gpr`]: `project ${n} is\n   for Source_Dirs use ("src");\nend ${n};\n`, [`src/${f}.ads`]: t })
  CRATES.ticks = { '1.0.0': { more: '[[depends-on]]\nclock = "*"\n', files: files('Ticks', 'ticks', 'with Clock;\npackage Ticks is\n   function Get return Integer is (Clock.Now);\nend Ticks;\n') } }; CRATES.arm_clock = { '1.0.0': { more: 'provides = ["clock=1.0.0"]\n', files: files('Arm_Clock', 'clock', 'package Clock is\n   function Now return Integer is (1);\nend Clock;\n') } }
  try {
    const { a } = github(undefined, { catalogue: async () => ({ ...catalogue, crates: [...catalogue.crates, { n: 'arm_clock', d: '', v: ['1.0.0'], p: ['clock'] }, { n: 'ticks', d: '', v: ['1.0.0'] }] }) }), { lock, crates } = await a.add('ticks', [], null, {}), p = { ...project('blink', ['pico']), crates: ['ticks'], lock }, lib = { ...library, crates: [...library.crates, ...crates] }, id = Object.keys(p.docs).find(d => /^(main|blink)#body/.test(d))
    p.docs[id] = p.docs[id].replace(/^with /m, 'with Ticks;\nwith ').replace(/\bbegin\b/, 'Extra : Integer := 1 with Volatile;\nbegin\n   Extra := Ticks.Get;\n'); assert.deepEqual(planned(p).map(r => r.name), ['arm_clock', 'ticks']); assert.deepEqual(await readLock((await derivedFiles(p))['ada-machine.lock']), planned(p)); const { r } = await compile(p, lib); assert.deepEqual(r.problems, [])
    // A crate of the project itself goes before one that is only left over from earlier.
    const mine = { ...structuredClone(lock.crates.find(r => r.name === 'arm_clock')), name: 'my_clock' }; assert.deepEqual(planned({ crates: ['ticks', 'my_clock'], lock: { crates: [...lock.crates, mine] } }).map(r => r.name), ['ticks', 'my_clock'])
  } finally { delete CRATES.ticks; delete CRATES.arm_clock }
})

test('the plan of the crates is stored with the project, and one that leads elsewhere is not trusted', async () => {
  const { p } = await using('littlefs', 'Extra := Littlefs.Blocks (Extra);'), f = new FakeFolder(), s = new Storage(new Folder(f)); await s.commit(p, null, null); const text = f.all()['ada-machine.lock'], o = await s.open()
  assert.deepEqual(o.project.lock, { crates: planned(p) }); assert.deepEqual(o.project.crates, ['littlefs']); assert.equal(await s.moved(o.base, o.settings), null); assert.equal(text.split('\n').length, 6); assert.doesNotMatch(text, /jane/i)
  const others = change => { const l = JSON.parse(text); change(l.crates[0]); return readLock(JSON.stringify(l)) }
  const to = 'a'.repeat(40); for (const bad of [r => { r.origin.raw = r.origin.raw.replace(r.origin.ref, to) }, r => { r.origin.tree = r.origin.tree.replace(r.origin.ref, to) }, r => { r.origin.web = r.origin.web.replace(r.origin.ref, to) }, r => { r.origin.ref = 'main' }, r => { r.origin.fixed = false }, r => { r.name = 'littlefs' }, r => { r.provides = 'x' }, r => { r.provides = [1] }, r => { r.sum = 1 }, r => { r.origin.raw = 'https://example.org/x/' }, r => { r.origin.tree = 'https://api.github.com/user' }, r => { r.origin.repo = '../..' }, r => { r.name = 'a b' }, r => { r.depends = 1 }, r => { delete r.origin }, r => { r.origin.raw = 'https://raw.githubusercontent.com.example.org/' + r.origin.repo + '/' }]) assert.equal((await others(bad)).length, 1, `${bad}`)
  for (const bad of ['', 'x', '[]', '{"crates": 1}', '{"crates": [1, null, "a"]}']) assert.deepEqual(await readLock(bad), [])
  // Somebody else moves to another version of a crate: that one is taken over.
  const l = JSON.parse(text); l.crates[0].version = '9.9.9'; f.put('ada-machine.lock', JSON.stringify(l)); const theirs = await s.moved(o.base, o.settings); assert.ok(theirs); assert.equal((await merge(o.project, o.base, o.settings, theirs)).project.lock.crates[0].version, '9.9.9')
  f.put('ada-machine.lock', text); const q = await s.open(); q.project.crates = []; await s.commit(q.project, q.base, q.settings); assert.equal(f.all()['ada-machine.lock'], undefined)
})
