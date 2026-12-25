// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { project, library } from './helpers.mjs'
import { Repo, FakeGitHub, FakeGitLab, FakeFolder, install } from './fake-hosts.mjs'
import { load } from '../src/core/ada.js'
import { format } from '../src/ada/format.js'
import { lex } from '../src/ada/syntax.js'
import { Storage, merge, projects, setDerived, address, branchProblem } from '../src/storage/storage.js'
import { HOSTS, setToken } from '../src/storage/hosts.js'
import { Folder } from '../src/storage/folder.js'
import { importProject } from '../src/platform/project.js'
import { derive, derivedFiles, ciFile, crateOf } from '../src/platform/delivery.js'

const ada = await load('storage'), manifest = async p => (await derivedFiles(p))['alire.toml'], derived = f => /(^|\/)alire\.toml$|\.gpr$|\.adc$|ada-machine\.sh$|\.gitignore$/.test(f)
const three = (base, ours, theirs, choices) => { const r = ada.call('merge', { docs: [{ id: 'a#body', base, ours, theirs }], settings: { base: null, ours: { targets: ['pico'], runtime: 'light', crates: [] }, theirs: { targets: ['pico'], runtime: 'light', crates: [] } }, choices }); return { text: r.docs['a#body'], conflicts: r.conflicts, theirs: r.theirs } }
const words = s => lex(s).toks.map(t => t.s).join(' ')
/** The sample project stored in a folder, as path: text */
const stored = async (p = project('climate_station')) => { const f = new FakeFolder(); await new Storage(new Folder(f)).commit(p, null, null); return f.all() }
const opened = async place => { const s = new Storage(place), o = await s.open(); return { s, o, p: { ...o.project, docs: { ...o.project.docs } } } }

test('an address may be pasted in any usual form', async () => {
  for (const [text, host, repo, rest = ''] of [['https://github.com/a/b', 'github.com', 'a/b'], [' github.com/a/b.git ', 'github.com', 'a/b'], ['git@github.com:a/b.git', 'github.com', 'a/b'], ['a/b', 'github.com', 'a/b'], ['https://github.com/a/b/tree/main/x/y?tab=1#l', 'github.com', 'a/b', 'main/x/y'], ['https://www.github.com/a/b/issues/3', 'github.com', 'a/b'],
    ['https://gitlab.com/g/sub/p', 'gitlab.com', 'g/sub/p'], ['https://gitlab.com/g/p/-/tree/feature/x', 'gitlab.com', 'g/p', 'feature/x'], ['https://gitlab.com/g/p/-/tree/%C3%BCbung/my%20project?x=%23', 'gitlab.com', 'g/p', 'übung/my project'], ['https://github.com/a/b/tree/main/100%', 'github.com', 'a/b', 'main/100%'], ['git@gitlab.com:g/s/p.git', 'gitlab.com', 'g/s/p'],
    ['HTTPS://github.com/a/b', 'github.com', 'a/b'], ['WWW.github.com/a/b', 'github.com', 'a/b'], ['Https://Www.GitLab.com/G/p', 'gitlab.com', 'G/p'], ['Git@GitHub.com:a/b.git', 'github.com', 'a/b'], ['a/b.c', 'github.com', 'a/b.c']]) assert.deepEqual(await address(text), { host, repo, rest }, text)
  for (const bad of ['', 'x', 'https://example.org/a/b', 'https://example.org/a', 'git@example.org:a', 'example.org/a', 'www.example.org/a', 'https://github.com/a', 'https://gitlab.com/', 'https://github.com/a/b c', 'https://github.com/../..', 'https://user:secret@github.com/a/b']) assert.ok((await address(bad)).error, bad)
  for (const ok of ['main', 'feature/x-1', 'ä', 'feature/HEAD']) assert.equal(await branchProblem(ok), ''); for (const bad of ['', 'a b', '-x', 'x/', 'a..b', 'a.lock', '/x', 'x~1', '@', 'HEAD', 'a//b', '.a']) assert.ok(await branchProblem(bad), bad)
})
test('declarations that differ are merged, wherever they are', () => {
  const b = 'package body A is\n\n   X : Integer := 1;\n   Y : Integer := 2;\n\n   procedure P is\n   begin\n      X := 1;\n   end P;\n\n   procedure Q is\n   begin\n      Y := 1;\n   end Q;\n\nend A;\n'
  const r = three(b, b.replace('X : Integer := 1', 'X : Integer := 7'), b.replace('Y : Integer := 2', 'Y : Integer := 8')); assert.deepEqual(r.conflicts, []); assert.match(r.text, /X : Integer := 7;\n {3}Y : Integer := 8;/, 'neighbouring lines')
  const add = (s, n) => s.replace('\nend A;', `\n   procedure ${n} is\n   begin\n      null;\n   end ${n};\n\nend A;`), two = three(b, add(b, 'R'), add(b, 'S')); assert.deepEqual(two.conflicts, []); assert.equal(two.text, add(add(b, 'R'), 'S'), 'both added at the same place')
  const cut = b.replace(/ {3}procedure P is[^]*?end P;\n\n/, ''); assert.equal(three(b, cut, b.replace('Y := 1', 'Y := 5')).text, cut.replace('Y := 1', 'Y := 5')); assert.equal(three(b, b, cut).text, cut); assert.deepEqual(three(b, b, cut).theirs, ['a#body'])
  const swap = b.replace(/( {3}procedure P[^]*?end P;\n\n)( {3}procedure Q[^]*?end Q;\n\n)/, '$2$1'); assert.equal(three(b, b.replace('X := 1;', 'X := 3;'), swap).text, swap.replace('X := 1;', 'X := 3;')); assert.equal(three(b, swap, b.replace('X := 1;', 'X := 3;')).text, swap.replace('X := 1;', 'X := 3;'))
})
test('declarations that both sides moved are there once', () => {
  const x = v => `   X : Integer := ${v};\n`, p = '   procedure P is\n   begin\n      null;\n   end P;\n', t = '   type T is new Integer;\n', all = (...l) => `package body A is\n\n${l.join('')}\nend A;\n`, base = all(p, x(1), t)
  const r = three(base, all(x(1), p, t), all(p, t, x(8))); assert.deepEqual(r.conflicts, []); assert.equal(words(r.text), words(all(x(8), p, t)))
  const c = three(base, all(x(2), p, t), all(p, t, x(8))); assert.deepEqual(c.conflicts.map(k => k.name), ['X']); assert.equal(words(c.text), words(all(x(2), p, t)))
})
test('the same declaration changed twice is a conflict that names it, and the choice decides', () => {
  const b = 'package A is\n\n   Threshold : constant := 1;\n\n   type T is private;\n\nprivate\n\n   type T is new Integer;\n\nend A;\n', o = b.replace(':= 1', ':= 2'), t = b.replace(':= 1', ':= 3').replace('new Integer', 'new Natural')
  const r = three(b, o, t); assert.deepEqual(r.conflicts.map(c => [c.key, c.name, c.ours.trim(), c.theirs.trim()]), [['a#body/1', 'Threshold', 'Threshold : constant := 2;', 'Threshold : constant := 3;']])
  assert.equal(three(b, o, t, { 'a#body/1': 'ours' }).text, o.replace('new Integer', 'new Natural')); const x = three(b, o, t, { 'a#body/1': 'theirs' }); assert.equal(x.text, t); assert.deepEqual(x.conflicts, [])
  const gone = three(b, b.replace('   Threshold : constant := 1;\n\n', ''), t); assert.equal(gone.conflicts[0].name, 'Threshold'); assert.equal(gone.conflicts[0].ours, '')
  assert.equal(three(b, null, b).text, undefined); assert.deepEqual(three(b, null, t).conflicts.map(c => [c.key, c.ours]), [['a#body', null]]); assert.equal(three(null, null, b).text, b); assert.equal(three(null, b, b).text, b); assert.equal(three(null, o, t).conflicts.length, 1)
})
test('overloads, literals and odd shapes do not confuse the merge', () => {
  const b = `package A is\n   function "+" (L : T; R : U) return T is (L);\n   procedure P (X : Integer := Character'Pos ('('));\n   procedure P (X : Boolean);\n   Q : constant Character := '"';\n   type R (D : Boolean := (if A then B else C)) is record\n      case D is\n         when True => X : Integer;\n         when others => null;\n      end case;\n   end record;\n   generic\n      type E is private;\n      with procedure Do_It (X : E) is <>;\n   package G is\n      Z : E;\n   end G;\n   task type W;\nend A;\n`
  const o = b.replace('   procedure P (X : Boolean);\n', '   procedure P (X : Float);\n   procedure P (X : Boolean);\n'), t = b.replace("'\"'", "''''").replace('Z : E;', 'Z, Y : E;').replace('task type W;', 'task type W (N : Integer);'), r = three(b, o, t)
  assert.deepEqual(r.conflicts, []); assert.equal(words(r.text), words(t.replace('   procedure P (X : Boolean);\n', '   procedure P (X : Float);\n   procedure P (X : Boolean);\n')))
  // Statements have no names, so lines decide; a text that is no unit is compared by lines as a whole.
  const m = 'with Board;\nprocedure Main is\n   X : Integer;\nbegin\n   Board.Setup;\n   X := 1;\n   X := 2;\n   X := 3;\nend Main;\n'; const s = three(m, m.replace('Board.Setup;', 'Board.Go;').replace('with Board;', 'with Board;\nwith Data;'), m.replace('X := 3;', 'X := 4;').replace('with Board;', 'with Board;\nwith Events;')); assert.deepEqual(s.conflicts, []); assert.match(s.text, /with Data;\nwith Events;[^]*Board\.Go;[^]*X := 4;/)
  assert.equal(three(m, m.replace('X := 1', 'X := 5'), m.replace('X := 1', 'X := 6')).conflicts.length, 1); assert.equal(three('a (\nb\nc\nd', 'x (\nb\nc\nd', 'a (\nb\nc\ny').text, 'x (\nb\nc\ny'); assert.equal(three('', 'a', 'a').text, 'a')
})
test('every source of the samples and crates is cut and put together again without loss', () => {
  const all = [...library.crates.flatMap(c => Object.values(c.specs)), ...library.projects.flatMap(p => Object.values(importProject(p)))]; let cut = 0
  for (const src of all) {
    const s = format(src), note = '--  Read this first.\n' + s, end = s.replace(/\nend ([\w.]+);\n$/, '\n   Zz_New : Integer;\n\nend $1;\n'); assert.equal(three(s, note, s).text, note); assert.equal(three(s, s, note).text, note)
    if (!/^package (?!body)/m.test(s) || end === s) continue
    const r = three(s, end, end.replace('Zz_New', 'Zz_Other')); assert.equal(r.conflicts.length, 0, s.slice(0, 200)); assert.match(r.text, /Zz_New : Integer;\n[^]*Zz_Other : Integer;/); cut++
  }
  assert.ok(cut > 15, `${cut}`)
})
test('settings are merged one by one', async () => {
  const p = project('climate_station'), base = { targets: ['pico', 'uno'], runtime: 'light', crates: ['bme280'] }, theirs = { base: p.docs, settings: { targets: ['pico', 'uno', 'esp32c3'], runtime: 'light', crates: [] } }
  const r = await merge({ ...p, targets: ['pico'], profile: 'embedded', crates: ['bme280', 'cobs'] }, p.docs, base, theirs); assert.deepEqual([r.project.targets, r.project.profile, r.project.crates, r.conflicts], [['pico', 'esp32c3'], 'embedded', ['cobs'], []])
  theirs.settings.runtime = 'light-tasking'; const c = await merge({ ...p, profile: 'embedded' }, p.docs, base, theirs); assert.deepEqual(c.conflicts.map(x => [x.name, x.ours, x.theirs]), [['Runtime', 'embedded', 'light-tasking']]); assert.equal((await merge({ ...p, profile: 'embedded' }, p.docs, base, theirs, { runtime: 'theirs' })).project.profile, 'light-tasking')
})
test('a project comes back from a folder as it was, settings included', async () => {
  const p = project('climate_station'), files = await stored(p); assert.deepEqual(Object.keys(files).filter(f => !f.endsWith('.adb') && !derived(f)).sort(), ['boards/esp32c3/board.ads', 'boards/pico/board.ads', 'boards/uno/board.ads', 'src/climate-alarm.ads', 'src/climate.ads', 'src/events.ads', 'src/signals.ads'])
  const { o } = await opened(new Folder(new FakeFolder(files))); assert.deepEqual({ ...o.project, docs: 0 }, { ...p, docs: 0 }); for (const [id, t] of Object.entries(p.docs)) assert.equal(o.project.docs[id], format(t)); assert.deepEqual(o.notes, [])
  const t = { ...project('two_tasks', ['pico', 'esp32c3'], 'light-tasking'), crates: ['cobs'] }, q = (await opened(new Folder(new FakeFolder(await stored(t))))).o; assert.deepEqual([q.project.targets, q.project.profile, q.project.crates], [t.targets, t.profile, t.crates])
})
test('only what changed is written, and nothing else is touched', async () => {
  const f = new FakeFolder({ ...await stored(), 'README.md': 'mine', 'src/notes.txt': 'also mine', 'boards/pico/link.ld': 'x', '.git/config': 'x', 'obj/main.o': 'x' }), { s, o, p } = await opened(new Folder(f)), before = f.all()
  p.docs['climate.alarm#spec'] = p.docs['climate.alarm#spec'].replace('28.0', '30.0'); p.docs['climate.filter#spec'] = 'package Climate.Filter is\nend Climate.Filter;\n'; delete p.docs['signals#spec']; delete p.docs['signals#body']
  p.docs['main#body'] = p.docs['main#body'].replace(/\n/g, '\n   ')       // white space only
  const r = await s.commit(p, o.base, o.settings); assert.deepEqual(r.files.map(x => `${x.action} ${x.path}`).sort(), ['create src/climate-filter.ads', 'delete src/signals.adb', 'delete src/signals.ads', 'update src/climate-alarm.ads'])
  const after = f.all(); for (const k of Object.keys(before)) if (!/alarm\.ads|signals/.test(k)) assert.equal(after[k], before[k], k); assert.match(after['src/climate-alarm.ads'], /30\.0/); assert.equal(after['src/signals.ads'], undefined)
  assert.deepEqual((await s.commit(p, p.docs, o.settings)).files, [])
})
test('a manifest written by the IDE follows the settings, one edited by hand keeps everything else', async () => {
  const f = new FakeFolder(await stored()), a = await opened(new Folder(f)); a.p.targets = ['pico']; a.p.profile = 'light-tasking'; a.p.crates = ['bme280', 'cobs']; await a.s.commit(a.p, a.o.base, a.o.settings); assert.equal(f.all()['alire.toml'], await manifest(a.p))
  const own = '# My crate\r\nname = "climate_station"\r\nversion = "1.2.0"   # keep\r\n\r\n[[depends-on]]\r\nmachine = "*"\r\nbme280 = "~0.1"\r\n\r\n[[pins]]\r\nmachine = { path = "../machine" }\r\n'
  f.put('alire.toml', own); f.at.get('boards').at.delete('esp32c3'); const b = await opened(new Folder(f)); assert.deepEqual(b.o.settings, { targets: ['pico', 'uno'], runtime: 'light', crates: ['bme280'], ci: {}, lock: [] }, 'as far as the files tell'); assert.deepEqual((await b.s.commit(b.p, b.o.base, b.o.settings)).files.map(x => x.path), ['boards/uno/alire.toml', 'boards/uno/climate_station_uno.gpr'], 'what is missing is added')
  b.p.targets = ['pico']; b.p.profile = 'light-tasking'; b.p.crates = ['cobs']; await b.s.commit(b.p, b.o.base, b.o.settings)
  assert.equal(f.all()['alire.toml'], own.replace('bme280 = "~0.1"\r\n', 'machine_tasking = "~0.1.0-dev"\r\ncobs = "=1.1.0"\r\n') + 'machine_tasking = { path = "ada-machine/ada-machine-spikes/machine_tasking" }\r\n\r\n# Read by the IDE only\r\n# targets = ["pico"]\r\n# runtime = "light-tasking"\r\n'); assert.deepEqual((await b.s.open()).settings, { targets: ['pico'], runtime: 'light-tasking', crates: ['cobs'], ci: {}, lock: [] })
})
test('a project keeps its name, and its derived files follow it', async () => {
  const long = 'A_Name_That_Is_Really_Very_Long_For_A_Project_Of_This_Kind'
  for (const name of ['WeatherStation', 'My_Station', 'My_LED', 'Go', 'Machine', long]) for (const old of [false, true]) {
    const p = { ...project('climate_station', ['pico']), name, crates: [] }, f = new FakeFolder(await stored(p)), toml = f.all()['alire.toml']; assert.equal(/# project = /.test(toml), name !== 'My_Station', name); if (old) f.put('alire.toml', toml.replace(/# project = .*\n/, ''))      // as earlier versions wrote it
    const a = await opened(new Folder(f)); assert.equal(a.p.name, name); assert.equal(await crateOf(a.p), await crateOf(p)); a.p.crates = ['bme280']; await a.s.commit(a.p, a.o.base, a.o.settings); const { ci, ...want } = await derivedFiles(a.p); for (const [k, t] of Object.entries(want)) assert.equal(f.all()[k], t, `${name}: ${k}`)
  }
  // A name in the comment that does not fit the crate, for example after the crate was renamed, does not count.
  const f = new FakeFolder({ 'alire.toml': 'name = "lamp"\n# project = "WeatherStation"\n', 'src/main.adb': 'procedure Main is\nbegin\n   null;\nend Main;\n' }); assert.equal((await opened(new Folder(f))).p.name, 'Lamp'); assert.equal(await crateOf({ ...project('blink'), name: 'Go' }), await crateOf({ ...project('blink'), name: 'Go_App' }))
})
test('an edited manifest gets crates of Ada Machine with version and pin, and loses both', async () => {
  const f = new FakeFolder(await stored({ ...project('climate_station'), crates: [] })); f.put('alire.toml', f.all()['alire.toml'].replace('[configuration]', 'authors = ["Me"]\n\n[configuration]')); const was = f.all()['alire.toml'], a = await opened(new Folder(f)); a.p.crates = ['bme280']; await a.s.commit(a.p, a.o.base, a.o.settings)
  const now = f.all()['alire.toml']; assert.match(now, /\[\[depends-on\]\][^[]*\nbme280 = "~0\.1\.0-dev"\n/); assert.match(now, /\[\[pins\]\]\n[^[]*\nbme280 = \{ path = "ada-machine\/ada-machine-spikes\/bme280" \}\n/); assert.match(now, /authors = \["Me"\]/)
  const b = await opened(new Folder(f)); b.p.crates = []; await b.s.commit(b.p, b.o.base, b.o.settings); assert.equal(f.all()['alire.toml'], was.replace('"pico", "uno"', '"pico","uno"'))
  // A pin that somebody wrote is not touched, neither when the crate comes nor when it goes.
  const own = 'bme280 = { path = "../own" }'; f.put('alire.toml', was.replace('[[pins]]\n', `[[pins]]\n${own}\n`)); for (const crates of [['bme280'], []]) { const c = await opened(new Folder(f)); c.p.crates = crates; await c.s.commit(c.p, c.o.base, c.o.settings); assert.deepEqual(f.all()['alire.toml'].match(/^bme280 = \{.*/gm), [own]); assert.equal(/^bme280 = "/m.test(f.all()['alire.toml']), crates.length > 0) }
})
test('a manifest without the project’s name counts as derived, also if that comment ended the text', () => {
  const settings = { targets: ['pico'], runtime: 'light', crates: [] }, r = ada.call('plan', { root: '', sources: 'src', paths: {}, now: {}, base: {}, raw: {}, stored: { 'alire.toml': 'name = "x"\n' }, exists: ['alire.toml'], same: {}, needs: [], needed: [], settings, before: settings, derived: { 'alire.toml': 'new\n' }, was: { 'alire.toml': 'name = "x"\n# project = "X"' } })
  assert.match(JSON.stringify(r), /"new\\n"/)
})
test('derived files follow in a checkout with the line ends of Windows', async () => {
  const p = project('climate_station', ['pico']), ci = await ciFile(p, 'github'), f = new FakeFolder(await stored({ ...p, ci: { [ci.path]: ci.text } })); delete p.docs['board@uno#spec']; for (const [k, t] of Object.entries(f.all())) f.put(k, t.replace(/\n/g, '\r\n'))
  const a = await opened(new Folder(f)); a.p.docs['events#spec'] = a.p.docs['events#spec'].replace('end Events;', '   Zz : Integer;\nend Events;'); assert.deepEqual((await a.s.commit(a.p, a.o.base, a.o.settings)).files.map(x => x.path), ['src/events.ads'], 'line ends alone are no difference')
  const b = await opened(new Folder(f)); b.p.targets = ['pico', 'uno']; const r = await b.s.commit(b.p, b.o.base, b.o.settings), all = f.all(), want = await derivedFiles(b.p); assert.deepEqual(r.files.filter(x => x.action === 'update').map(x => x.path).sort(), [ci.path, 'ada-machine.sh', 'alire.toml'])
  assert.equal(all['ada-machine.sh'], want['ada-machine.sh'], 'sh needs LF'); for (const k of [ci.path, 'alire.toml']) assert.equal(all[k], want[k].replace(/\n/g, '\r\n'), k); assert.equal(await b.s.moved(b.p.docs, { targets: b.p.targets, runtime: b.p.profile, crates: b.p.crates, ci: r.ci }), null)
})
test('a CI file for a project in another folder stays, unless it is replaced on purpose', async () => {
  const GH = '.github/workflows/ada-machine.yml', A = { ...project('blink', ['pico']), folder: 'a' }, B = project('climate_station', ['pico']), a = await ciFile(A, 'github'), f = new FakeFolder(); await new Storage(new Folder(f), 'a').commit({ ...A, ci: { [GH]: a.text } }, null, null); await new Storage(new Folder(f), 'b').commit(B, null, null)
  const s = new Storage(new Folder(f), 'b'), o = await s.open(), p = { ...o.project, crates: [] }; assert.deepEqual((await derive(p)).other, { [GH]: 'a' }); assert.deepEqual((await derive(p)).edited, []); assert.deepEqual((await derive({ ...A, ci: { [GH]: a.text } })).other, {}); await s.commit(p, o.base, o.settings); assert.equal(f.all()[GH], a.text)
  const b = await ciFile(p, 'github'), o2 = await s.open(), r = await s.commit({ ...p, ci: { [GH]: b.text } }, o2.base, o2.settings); assert.deepEqual(r.files.map(x => `${x.action} ${x.path}`), [`update ${GH}`]); assert.match(f.all()[GH], /sh b\/ada-machine\.sh pico/); f.put(GH, a.text)
  const o3 = await s.open(); assert.deepEqual((await s.commit({ ...p, ci: {} }, o3.base, o3.settings)).files.map(x => `${x.action} ${x.path}`), [`delete ${GH}`])
  const both = a.text.replace('      - run: sh a/ada-machine.sh prove', '      - run: sh a/ada-machine.sh prove\n      - run: sh b/ada-machine.sh prove'); assert.notEqual(both, a.text); assert.deepEqual((await derive({ ...p, ci: { [GH]: both } })).other, {}, 'somebody made it build both')
  for (const [folder, from] of [['', ''], ['my project', 'my project']]) assert.deepEqual((await derive({ ...p, ci: { [GH]: (await ciFile({ ...A, folder }, 'github')).text } })).other, { [GH]: from })
})
test('further derived files are stored, unless somebody edited them', async () => {
  try {
    setDerived(async p => ({ 'alire.toml': await manifest(p), 'climate_station.gpr': `for ${p.targets}`, '/.github/workflows/build.yml': `on ${p.targets}`, ...Object.fromEntries(p.targets.map(t => [`boards/${t}/alire.toml`, `name = "${t}"`])), 'log.txt': { text: `${p.targets}`, always: true } }))
    const f = new FakeFolder(await stored()), { s, o, p } = await opened(new Folder(f)); assert.equal(f.all()['.github/workflows/build.yml'], 'on pico,uno'); f.put('climate_station.gpr', 'by hand'); f.put('log.txt', 'by hand'); p.targets = ['pico']
    const r = await s.commit(p, o.base, o.settings); assert.deepEqual(r.files.map(x => `${x.action} ${x.path}`).sort(), ['delete boards/uno/alire.toml', 'update .github/workflows/build.yml', 'update alire.toml', 'update log.txt']); assert.equal(f.all()['climate_station.gpr'], 'by hand')
  } finally { setDerived() }
})
test('crates that were not made with the IDE open too', async () => {
  const src = Object.fromEntries(Object.entries(library.projects.find(p => p.name === 'spike1_pico').src).map(([f, t]) => [`spikes/spike1_pico/src/${f}`, t])), board = library.projects.find(p => p.name === 'spike1_pico').boards.pico
  const toml = 'name = "spike1_pico"\n\n[[depends-on]]\nmachine = "*"\nbme280 = "*"\nrp2040_hal = "*"\nlight_rp2040 = "*"\n', f = new FakeFolder({ ...src, 'spikes/spike1_pico/src/board.ads': board['board.ads'], 'spikes/spike1_pico/src/board.adb': board['board.adb'], 'spikes/spike1_pico/alire.toml': toml, 'spikes/bme280/alire.toml': 'name = "bme280"\n', 'spikes/bme280/src/bme280.ads': 'package BME280 is\nend BME280;\n' })
  const place = new Folder(f); assert.deepEqual((await projects(place)).list, [{ root: 'spikes/spike1_pico', program: true }, { root: 'spikes/bme280', program: false }])
  const s = new Storage(place, 'spikes/spike1_pico'), o = await s.open(); assert.deepEqual(o.settings, { targets: ['pico'], runtime: 'light', crates: ['bme280'], ci: {}, lock: [] }); assert.equal(o.paths['board@pico#spec'], 'spikes/spike1_pico/src/board.ads'); assert.equal(o.project.name, 'Spike1_Pico')
  o.project.docs['board@pico#spec'] = o.project.docs['board@pico#spec'].replace('package Board', '--  Changed\npackage Board'); assert.deepEqual((await s.commit(o.project, o.base, o.settings)).files.map(x => x.path), ['spikes/spike1_pico/src/board.ads'], 'where it was')
  const odd = await opened(new Folder(new FakeFolder({ 'main.adb': 'procedure Main is\nbegin\n   null;\nend Main;\n', 'a/x.ads': 'package X is end X;' }, 'x'))); assert.deepEqual([Object.keys(odd.p.docs), odd.p.targets, odd.o.notes.length], [['main#body'], ['pico'], 1])
  const more = (await opened(new Folder(new FakeFolder({ ...await stored(), 'src/latin.ads': new Uint8Array([0x2d, 0x2d, 0xe4]), 'src/sub/events.ads': 'package Events is end Events;', 'boards/nucleo/board.ads': 'package Board is end Board;' })))).o; assert.equal(more.notes.length, 2); assert.match(more.notes.join(), /latin\.ads is not UTF-8.*sub\/events\.ads was not opened/); assert.equal(more.project.docs['board@nucleo#spec'], undefined)
})
test('a Board among the sources moves to its target once there are several', async () => {
  const src = { 'alire.toml': 'name = "lamp"\n\n[[depends-on]]\nmachine = "*"\n', 'src/main.adb': 'procedure Main is\nbegin\n   null;\nend Main;\n', 'src/board.ads': 'package Board is\n  X : Integer := 1;\nend Board;\n' }, uno = 'package Board is\n   X : Integer := 2;\nend Board;\n'
  const f = new FakeFolder(src), { s, o, p } = await opened(new Folder(f)); assert.deepEqual([p.targets, o.paths['board@pico#spec']], [['pico'], 'src/board.ads']); p.targets = ['pico', 'uno']; p.docs['board@uno#spec'] = uno
  const r = await s.commit(p, o.base, o.settings), settings = { targets: p.targets, runtime: p.profile, crates: p.crates }; assert.deepEqual(r.files.map(x => `${x.action} ${x.path}`).sort(), ['create boards/pico/board.ads', 'create boards/uno/board.ads', 'delete src/board.ads', 'update alire.toml']); assert.equal(f.all()['boards/pico/board.ads'], src['src/board.ads'], 'as it was')
  assert.equal(await s.moved(p.docs, settings), null); assert.deepEqual((await s.open()).notes, [])
  // Stored by an earlier version, which left it there: it belongs to the target that has none. A file in its new place is not overwritten.
  const old = new FakeFolder({ ...f.all(), 'boards/pico/alire.toml': 'x' }); old.put('boards/pico/board.ads', null); old.put('src/board.ads', src['src/board.ads']); const b = await opened(new Folder(old)); assert.deepEqual([b.o.paths['board@pico#spec'], b.o.notes], ['src/board.ads', []])
  b.p.docs['main#body'] = b.p.docs['main#body'].replace('null;', 'null; null;'); assert.deepEqual((await b.s.commit(b.p, b.o.base, b.o.settings)).files.map(x => `${x.action} ${x.path}`).sort(), ['create boards/pico/board.ads', 'delete src/board.ads', 'update src/main.adb'])
})
test('a file that is no longer UTF-8 is not taken for a removed one', async () => {
  const latin = t => new Uint8Array(Buffer.from(t + '--  \xe4\n', 'latin1'))
  for (const k of ['src/climate.ads', 'alire.toml']) {
    const f = new FakeFolder(await stored()), { s, o, p } = await opened(new Folder(f)); f.put(k, latin(f.all()[k])); const says = e => e.kind === 'unreadable' && e.message.startsWith(`${k} is not UTF-8 text.`); f.log.length = 0
    await assert.rejects(s.moved(o.base, o.settings), says); p.docs['events#spec'] = 'package Events is\nend Events;\n'; await assert.rejects(s.commit(p, o.base, o.settings), says); assert.deepEqual(f.log, [])
  }
})
test('CI files are stored at the top of the repository, come back, and follow the project', async () => {
  const GH = '.github/workflows/ada-machine.yml', ci = await ciFile(project('climate_station'), 'github'), f = new FakeFolder({ '.gitignore': 'mine\n' }), first = { ...project('climate_station'), ci: { [ci.path]: ci.text } }
  await new Storage(new Folder(f)).commit(first, null, null); assert.equal(f.all()['.gitignore'], 'mine\n'); assert.equal(f.all()[GH], ci.text); const a = await opened(new Folder(f)); assert.deepEqual(a.p.ci, { [GH]: ci.text }); assert.equal(await a.s.moved(a.o.base, a.o.settings), null)
  a.p.targets = ['pico']; const r = await a.s.commit(a.p, a.o.base, a.o.settings); assert.doesNotMatch(r.ci[GH], /^  uno:$/m); assert.equal(f.all()[GH], r.ci[GH]); assert.equal(await a.s.moved(a.p.docs, { targets: ['pico'], runtime: 'light', crates: a.p.crates, ci: r.ci }), null, 'what the IDE wrote is no change of others')
  // Somebody edits it: that version is taken over and stays.
  const b = await opened(new Folder(f)), hand = r.ci[GH] + '# mine\n'; f.put(GH, hand); b.p.profile = 'light-tasking'; const x = await b.s.commit(b.p, b.o.base, b.o.settings); assert.ok(x.moved); const m = await merge(b.p, b.o.base, b.o.settings, x.moved); assert.deepEqual(m.project.ci, { [GH]: hand })
  await b.s.commit(m.project, x.moved.base, x.moved.settings); assert.equal(f.all()[GH], hand); const c = await opened(new Folder(f)); c.p.ci = {}; await c.s.commit(c.p, c.o.base, c.o.settings); assert.equal(f.all()[GH], undefined, 'taken out of the project on purpose')
})
test('a project in a folder of a repository has its CI file at the top, with the right paths', async () => {
  for (const [name, Fake, id] of [['github.com', FakeGitHub, 'github'], ['gitlab.com', FakeGitLab, 'gitlab']]) {
    const repo = new Repo(Object.fromEntries(Object.entries(await stored()).map(([p, t]) => [`ide/station/${p}`, t]))), host = new Fake({ 'me/big': repo }, { good: { repos: { 'me/big': 'write' }, workflows: true } }); install(host); setToken(name, 'good')
    const s = new Storage(new HOSTS[name]('me/big', 'main'), 'ide/station'), o = await s.open(), ci = await ciFile(o.project, id); assert.match(ci.text, /sh ide\/station\/ada-machine\.sh pico/); assert.match(ci.text, /ide\/station\/boards\/pico\/bin/)
    const p = { ...o.project, ci: { [ci.path]: ci.text } }; assert.deepEqual((await s.commit(p, o.base, o.settings, { message: 'x' })).files.map(f => f.path), [ci.path]); const again = await s.open(); assert.deepEqual(again.project.ci, { [ci.path]: ci.text }); assert.equal(again.project.folder, 'ide/station')
  }
})
test('line ends of a file stay as they are', async () => {
  const files = await stored(), k = 'src/events.ads'; files[k] = files[k].replace(/\n/g, '\r\n'); const f = new FakeFolder(files), { s, o, p } = await opened(new Folder(f)); assert.ok(!p.docs['events#spec'].includes('\r')); assert.equal(await s.moved(o.base, o.settings), null)
  p.docs['events#spec'] = p.docs['events#spec'].replace(/end Events;/, '   Zz : Integer;\nend Events;'); await s.commit(p, o.base, o.settings); assert.ok(f.all()[k].split('\n').slice(0, -1).every(l => l.endsWith('\r')))
})
test('changes made outside are found, merged and never overwritten', async () => {
  const f = new FakeFolder(await stored()), { s, o, p } = await opened(new Folder(f)), outside = f.all()['src/climate.ads'].replace('end Climate;', '   Outside : Integer;\n\nend Climate;'); f.put('src/climate.ads', outside)
  p.docs['climate.alarm#spec'] = p.docs['climate.alarm#spec'].replace('28.0', '30.0'); f.log.length = 0; const r = await s.commit(p, o.base, o.settings); assert.ok(r.moved); assert.deepEqual(f.log, []); assert.equal(f.all()['src/climate.ads'], outside)
  const m = await merge(p, o.base, o.settings, r.moved); assert.deepEqual([m.conflicts, m.theirs], [[], ['climate#spec']]); assert.match(m.project.docs['climate#spec'], /Outside/); assert.match(m.project.docs['climate.alarm#spec'], /30\.0/); assert.deepEqual((await s.commit(m.project, r.moved.base, r.moved.settings)).files.map(x => x.path), ['src/climate-alarm.ads'])
  const none = new Storage(new Folder(new FakeFolder({ 'README.md': 'x' }))); await assert.rejects(none.commit(p, o.base, o.settings), /gone from where it is stored/)
  // White space changed by another editor is no change; a file changed between reading and writing stops everything.
  f.put('src/signals.ads', f.all()['src/signals.ads'].replace(/\n +/g, '\n ')); assert.equal(await s.moved(m.project.docs, m.project && r.moved.settings), null)
  const now = await s.open(), { files: plan } = await s.changes({ ...m.project, docs: { ...m.project.docs, 'events#spec': 'package Events is\nend Events;\n', 'signals#spec': 'package Signals is\nend Signals;\n' } }, now.base, now.settings, now); f.put('src/signals.ads', 'other'); f.log.length = 0
  await assert.rejects(new Folder(f).write(plan, {}, now.seen), e => e.kind === 'moved' && /signals\.ads/.test(e.message)); assert.deepEqual(f.log, [])
})
test('a folder in use by another project is not taken over', async () => {
  const f = new FakeFolder({ 'README.md': 'x', 'alire.toml': 'name = "other"\n' }), was = f.all(); await assert.rejects(new Storage(new Folder(f)).commit(project('blink'), null, null), /alire\.toml is there already\. Nothing was written/); assert.deepEqual(f.all(), was)
  f.put('alire.toml', null); f.put('src/main.adb', 'x'); await assert.rejects(new Storage(new Folder(f)).commit(project('blink'), null, null), /src\/main\.adb/)
  // A first attempt that failed half way can be repeated: files that hold the same already are not in the way.
  const half = new FakeFolder({ 'src/x': '' }); let n = 0; half.put('src/x', null); half.at.get('src').onWrite = () => { if (++n === 2) throw new Error('disk full') }; const again = () => new Storage(new Folder(half)).commit(project('climate_station'), null, null)
  await assert.rejects(again(), /Only .* could be written.*Try again/); await again(); assert.deepEqual(half.all(), await stored()); assert.deepEqual((await again()).files, [])
  f.put('src/main.adb', null); f.onWrite = null; await new Storage(new Folder(f)).commit(project('blink'), null, null); assert.equal(f.all()['README.md'], 'x')
  const away = new FakeFolder(); away.entries = () => { throw Object.assign(new Error('x'), { name: 'NotAllowedError' }) }; await assert.rejects(new Storage(new Folder(away)).open(), e => e.kind === 'away' && /Reconnect/.test(e.message))
})

for (const [name, Fake] of [['github.com', FakeGitHub], ['gitlab.com', FakeGitLab]]) {
  const Host = HOSTS[name], set = async (more = {}) => { const repo = new Repo({ ...await stored(), 'README.md': 'x', ...more.files }, more), host = new Fake({ 'me/station': repo }, { good: { repos: { 'me/station': 'write' }, workflows: more.workflows }, reader: { repos: { 'me/station': 'read' } } }); install(host); setToken(name, more.token ?? 'good'); return { repo, host, place: new Host('me/station', 'main') } }
  const edit = p => { p.docs['climate.alarm#spec'] = p.docs['climate.alarm#spec'].replace('28.0', '30.0') }
  test(`${name}: read without a token, commit with one`, async () => {
    const { repo, host, place } = await set({ token: '' }), { s, o, p } = await opened(place); assert.equal(p.name, 'Climate_Station'); assert.equal((await place.info()).branch, 'main'); edit(p); p.docs['new_one#spec'] = 'package New_One is\nend New_One;\n'; delete p.docs['signals#body']
    await assert.rejects(s.commit(p, o.base, o.settings, { message: 'x' }), e => e.kind === 'token' && /does not accept/.test(e.message)); setToken(name, 'good'); const was = repo.branches.main, r = await s.commit(p, o.base, o.settings, { message: 'Grüße "x"\n\nmore' })
    assert.equal(repo.branches.main, r.head); assert.equal(repo.commits[r.head].parent, was); assert.equal(repo.commits[r.head].message, 'Grüße "x"\n\nmore'); assert.match(repo.files()['src/climate-alarm.ads'], /30\.0/); assert.ok(repo.files()['src/new_one.ads']); assert.equal(repo.files()['src/signals.adb'], undefined); assert.equal(repo.files()['README.md'], 'x'); assert.equal(Object.keys(repo.files()).length, Object.keys(repo.commits[was].files).length)
    assert.ok(host.log.every(l => !/good|token/i.test(l.url)), 'no token in an address'); assert.ok(host.log.some(l => l.given === 'good'))
  })
  test(`${name}: a branch that moved is merged, also while the commit is on its way`, async () => {
    const { repo, host, place } = await set(), { s, o, p } = await opened(place); edit(p); repo.push({ 'src/climate.ads': repo.files()['src/climate.ads'].replace('end Climate;', '   Other : Integer;\n\nend Climate;') }); const r = await s.commit(p, o.base, o.settings, { message: 'x' }); assert.ok(r.moved); const m = await merge(p, o.base, o.settings, r.moved); assert.deepEqual(m.conflicts, [])
    await s.commit(m.project, r.moved.base, r.moved.settings, { message: 'Merged' }); assert.match(repo.files()['src/climate.ads'], /Other/); assert.match(repo.files()['src/climate-alarm.ads'], /30\.0/)
    // Files of others do not matter; the commit goes on top of theirs.
    const a = await opened(place); a.p.docs['main#body'] = a.p.docs['main#body'].replace('Board.Setup;', 'Board.Setup; null;'); let once = true; host.before = (m, path) => { if (once && /PATCH|POST/.test(m) && /refs|commits$/.test(path) && !/git\/commits/.test(path)) { once = false; repo.push({ 'README.md': 'theirs' }) } }
    await a.s.commit(a.p, a.o.base, a.o.settings, { message: 'On top' }); assert.equal(once, false); assert.equal(repo.files()['README.md'], 'theirs'); assert.match(repo.files()['src/main.adb'], /null;/)
    // The same file: nothing is overwritten, the other version comes back for merging.
    const b = await opened(place); b.p.docs['events#spec'] = b.p.docs['events#spec'].replace('end Events;', '   Mine : Integer;\nend Events;'); once = true; host.before = (m, path) => { if (once && /PATCH|POST/.test(m) && /refs|commits$/.test(path) && !/git\/commits/.test(path)) { once = false; repo.push({ 'src/events.ads': repo.files()['src/events.ads'].replace('end Events;', '   Yours : Integer;\nend Events;') }) } }
    const c = await b.s.commit(b.p, b.o.base, b.o.settings, { message: 'x' }); assert.ok(c.moved); assert.match(repo.files()['src/events.ads'], /Yours/); assert.doesNotMatch(repo.files()['src/events.ads'], /Mine/)
  })
  test(`${name}: new branch, first commit, many branches`, async () => {
    const { repo, place } = await set(), { s, o, p } = await opened(place), main = repo.branches.main; edit(p); await s.commit(p, o.base, o.settings, { message: 'x', branch: 'try/it' }); assert.equal(repo.branches.main, main); assert.match(repo.files('try/it')['src/climate-alarm.ads'], /30\.0/)
    await assert.rejects(s.commit(p, o.base, o.settings, { message: 'x', branch: 'try/it' }), /branch try\/it already/); for (let i = 0; i < 230; i++) repo.branches[`b${i}`] = main; assert.equal((await place.branches()).length, 232)
    const empty = new Repo(null), host = new Fake({ 'me/new': empty }, { good: { repos: { 'me/new': 'write' } } }); install(host); const n = new Storage(new Host('me/new', 'main')); assert.deepEqual((await projects(n.place)).list, []); await n.commit(project('blink'), null, null, { message: 'First' }); assert.ok(empty.files()['alire.toml'] && empty.files()['boards/uno/board.adb']); assert.deepEqual((await n.place.repositories()).map(r => r.repo), ['me/new'])
  })
  test(`${name}: what goes wrong is said plainly`, async () => {
    const { repo, host, place } = await set({ private: true, token: '' }), s = new Storage(place), says = (kind, re) => e => { assert.equal(e.kind, kind, e.stack); assert.match(e.message, re); assert.doesNotMatch(e.message, /reader|good/); return true }
    await assert.rejects(s.open(), says('missing', /no public repository me\/station.*needs an access token/)); setToken(name, 'wrong'); await assert.rejects(s.open(), says('token', /mistyped, expired or revoked/)); setToken(name, 'reader'); const o = await s.open(); edit(o.project)
    await assert.rejects(s.commit(o.project, o.base, o.settings, { message: 'x' }), says('rights', name === 'github.com' ? /Contents: Read and write/ : /scope api/)); setToken(name, 'good'); repo.protected = ['main']; await assert.rejects(s.commit(o.project, o.base, o.settings, { message: 'x' }), says('rights', /new branch/)); assert.equal(Object.values(repo.branches).length, 1)
    await assert.rejects(new Storage(new Host('me/station', 'nope')).open(), says('missing', /no branch nope/)); host.left = 0; await assert.rejects(s.open(), says('limit', name === 'github.com' ? /Try again after \d/ : /Try again in 1 min/)); globalThis.fetch = async () => { throw new TypeError('Failed to fetch') }; await assert.rejects(s.open(), says('offline', /cannot be reached/))
  })
}
test('github.com: a list of files that is cut off, and workflows', async () => {
  const files = Object.fromEntries(Object.entries(await stored()).map(([p, t]) => [`ide/station/${p}`, t])), repo = new Repo(files, { truncated: true }), host = new FakeGitHub({ 'me/big': repo }, { good: { repos: { 'me/big': 'write' } } }); install(host); setToken('github.com', 'good')
  const place = new HOSTS['github.com']('me/big', 'main'); await assert.rejects(projects(place), /too many files.*\/tree\/branch\/folder/); const s = new Storage(place, 'ide/station'), o = await s.open(); assert.equal(o.project.name, 'Climate_Station'); assert.ok(o.paths['main#body'].startsWith('ide/station/src/'))
  // Refused after the first file of an empty repository: with a better token the same store works, also if a package was edited in between.
  const empty = new Repo(null), given = { repos: { 'me/new': 'write' } }; install(new FakeGitHub({ 'me/new': empty }, { good: given })); try {
    setDerived(async p => ({ 'alire.toml': await manifest(p), '/.github/workflows/build.yml': 'x' })); const p = project('blink'), again = () => new Storage(new HOSTS['github.com']('me/new', 'main')).commit(p, null, null, { message: 'x' }); await assert.rejects(again(), /Workflows: Read and write/); assert.equal(Object.keys(empty.files()).length, 1)
    given.workflows = true; p.docs['main#body'] = p.docs['main#body'].replace('end Main;', '   --  Better\nend Main;'); for (const k of Object.keys(p.docs)) p.docs[k] = '--  Better\n' + p.docs[k]; await again(); assert.ok(empty.files()['.github/workflows/build.yml'] && empty.files()['src/main.adb'])
  } finally { setDerived(); install(host) }
  repo.truncated = false; try { setDerived(async p => ({ 'alire.toml': await manifest(p), '/.github/workflows/build.yml': 'x' })); await assert.rejects(s.commit(o.project, o.base, o.settings, { message: 'x' }), e => /Workflows: Read and write/.test(e.message)) } finally { setDerived() }
})
test('tokens stay out of storage and messages', () => {
  for (const f of ['hosts.js', 'storage.js', 'folder.js']) { const s = fs.readFileSync(new URL(`../src/storage/${f}`, import.meta.url), 'utf8'); assert.doesNotMatch(s, /localStorage|sessionStorage|console\./, f) } assert.doesNotMatch(fs.readFileSync(new URL('../src/storage/folder.js', import.meta.url), 'utf8'), /token/i)
})
