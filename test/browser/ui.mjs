// SPDX-License-Identifier: AGPL-3.0-or-later
// Clicks through every requirement in Chromium. node test/browser/ui.mjs [screenshot folder]   PART=1/3 runs every third scene, ONLY=pico those whose name matches, PORT=8200 uses other ports
import { createRequire } from 'node:module'
import { spawn } from 'node:child_process'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
import { lex } from '../../src/ada/syntax.js'
import { FakeGitHub, FakeGitLab, Repo } from '../fake-hosts.mjs'
import { answer, catalogue } from '../fake-github.mjs'
const { chromium } = createRequire(import.meta.url)('playwright')
const shots = process.argv[2], [part, parts] = (process.env.PART || '1/1').split('/').map(Number), PORT = (+process.env.PORT || 8138) + part, root = fileURLToPath(new URL('../..', import.meta.url))
const server = spawn('node', ['tools/serve.mjs', PORT], { cwd: root, stdio: ['ignore', 'pipe', 'inherit'] }); await new Promise(r => server.stdout.once('data', r))
const browser = await chromium.launch({ args: ['--host-resolver-rules=MAP insecure.test 127.0.0.1'] }), results = []
const words = s => lex(s).toks.map(t => t.s).join(' ')

async function scene(name, { quiet, ...opt }, f) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, ...opt }), page = await ctx.newPage(), bad = []
  page.setDefaultTimeout(90000)                    // several scenes compile at the same time
  page.on('pageerror', e => bad.push(e.stack.slice(0, 500))); page.on('console', m => m.type() === 'error' && !quiet?.test(m.text()) && bad.push(m.text()))
  const t = {
    page, key: k => page.keyboard.press(k), wait: ms => page.waitForTimeout(ms), text: () => page.evaluate(() => adaIde.app.editor.text), doc: () => page.evaluate(() => adaIde.app.doc),
    app: (f, a) => page.evaluate(f, a), toast: () => page.locator('#toast').innerText(), shot: n => shots && page.screenshot({ path: `${shots}/${n}.png` }),
    cursor: (doc, needle, off = 0, len = 0) => page.evaluate(([doc, needle, off, len]) => { const a = adaIde.app; if (doc) a.open(doc); const i = a.editor.text.indexOf(needle); if (i < 0) throw new Error('not found: ' + needle); a.editor.select(i + off, i + off + len) }, [doc, needle, off, len]),
    sel: () => page.evaluate(() => { const s = adaIde.app.editor.view.state; return s.sliceDoc(s.selection.main.from, s.selection.main.to) }),
    built: () => page.waitForFunction(() => { const b = [...adaIde.app.builds.values()]; return b.length === adaIde.app.project.targets.length && b.every(x => x.state !== 'run') }, null, { timeout: 90000 }),
    watch: g => { g.on('pageerror', e => bad.push('guest: ' + e.stack.slice(0, 500))); g.on('console', m => m.type() === 'error' && !quiet?.test(m.text()) && bad.push('guest: ' + m.text())) },
    clean: async () => assert.deepEqual(await page.evaluate(() => adaIde.app.errors().map(p => p.doc + ': ' + p.msg)), []),
  }
  try { await page.goto(`http://localhost:${PORT}/`); await page.waitForFunction(() => window.adaIde); await t.app(() => adaIde.setSpeed(0.1)); await t.wait(150); await f(t, page); assert.deepEqual(bad, []); results.push(['ok', name]) } catch (e) { results.push(['FAIL', name, (e.stack || e).toString().slice(0, 900), ...bad]); await page.screenshot({ path: `${shots || '/tmp'}/fail-${name.replace(/\W+/g, '-').slice(0, 40)}.png` }).catch(() => {}) }
  await ctx.close()
}

/** Puts a pretended Pico where the page looks for USB devices. chosen: what Chrome's dialog returns; present: already allowed and plugged in. */
const fakePico = (p, o = {}) => p.evaluate(async o => {
  const { FakePico } = await import('/test/fake-pico.js'), real = navigator.usb, w = window.fake = { pico: null, asked: 0, plug(t) { w.pico = new FakePico(t); w.allowed = true; real.dispatchEvent(Object.assign(new Event('connect'), { device: w.pico })) } }
  if (o.present) { w.pico = new FakePico(o.present); w.allowed = true }
  const usb = { getDevices: async () => w.allowed && w.pico?.present ? [w.pico] : [], requestDevice: async () => { w.asked++; if (o.none) throw Object.assign(new Error('No device selected.'), { name: 'NotFoundError' }); w.pico ||= new FakePico(o.trouble); w.allowed = true; return w.pico } }
  Object.defineProperty(navigator, 'usb', { value: usb, configurable: true })
}, o)
/** Puts pretended serial ports where the page looks for them. fakeSerial.uno, .adapter; allowed: ports the page may use; pick: what Chrome's dialog returns. */
const fakeSerial = (p, o = {}) => p.evaluate(async o => {
  const { FakePort, FakeUno, event } = await import('/test/fake-uno.js'), real = navigator.serial, w = window.ports = { event, asked: 0, uno: new FakeUno(o.uno), adapter: new FakePort(), allowed: [], pick: o.pick ?? 'uno',
    async plug(port) { port.present = true; real.dispatchEvent(Object.defineProperty(new Event('connect'), 'target', { value: port })) } }
  w.uno.program = u => { if (u.rate === 9600) for (const v of [2508, 2512, 2790, 2801]) u.say(event(0x1000, v)); u.say(event(0x1002)) }
  if (o.allowed) w.allowed.push(w.uno)
  Object.defineProperty(navigator, 'serial', { configurable: true, value: { getPorts: async () => w.allowed.filter(x => x.present), requestPort: async () => { w.asked++; const x = w[w.pick]; if (!x) throw Object.assign(new Error('No port selected by the user.'), { name: 'NotFoundError' }); if (!w.allowed.includes(x)) w.allowed.push(x); return x } } })
}, o)
/** The same for an ESP32-C3 on a serial port. */
const fakeEsp = (p, o = {}) => p.evaluate(async o => {
  const { FakeEsp } = await import('/test/fake-esp.js'), w = window.fakeEsp = { board: new FakeEsp(o.trouble), allowed: !!o.present, asked: 0 }
  Object.defineProperty(navigator, 'serial', { configurable: true, value: { getPorts: async () => w.allowed ? [w.board] : [], requestPort: async () => { w.asked++; if (o.none) throw Object.assign(new Error('No port selected by the user.'), { name: 'NotFoundError' }); w.allowed = true; return w.board } } })
}, o)
/** Imitations of GitHub and GitLab answer instead of the real ones. repos: { 'owner/name': Repo } -> the host */
const fakeHost = async (p, repos, Fake = FakeGitHub) => {
  const all = Object.fromEntries(Object.keys(repos).map(r => [r, 'write'])), host = new Fake(repos, { 'secret-1': { repos: all } })
  await p.context().route(host.api + '/**', async r => { const q = r.request(); await r.fulfill(host.handle(q.method(), q.url(), await q.allHeaders(), q.postData() || '')) }); return host
}
const openRepo = async (t, p, url = 'https://github.com/me/station') => { await p.click('#project'); await p.locator('text=Open from Git').click(); await p.locator('#git-repo').fill(url); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }) }
const typeOn = async (t, p) => { await t.app(() => { const a = adaIde.app; a.open(a.mainDoc()); a.editor.select(0, 0); a.editor.view.focus() }); await p.keyboard.type('--  typed later'); await t.key('Enter') }, typed = t => t.app(() => Object.values(adaIde.app.project.docs).some(x => x.includes('typed later')))
/** The files a sample project is stored as */
const filesOf = (t, name) => t.app(async name => { const { Storage } = await import('/src/storage/storage.js'), files = {}; await new Storage({ list: async () => ({ paths: [] }), read: async () => ({ files: {}, unreadable: [] }), write: async l => { for (const f of l) files[f.path] = f.text; return {} } }).commit(adaIde.app.sample(name), null, null); return files }, name)
/** Chrome's folder dialog cannot be clicked by a test: it is replaced by a folder of the page's private file system, with real handles and files. */
const fakeFolder = (p, name) => p.evaluate(name => { window.showDirectoryPicker = async () => (await navigator.storage.getDirectory()).getDirectoryHandle(name, { create: true }) }, name)
const disk = (p, name, path, text) => p.evaluate(async ([name, path, text]) => {
  let d = await (await navigator.storage.getDirectory()).getDirectoryHandle(name, { create: true }); const parts = path.split('/'), f = parts.pop(); for (const x of parts) d = await d.getDirectoryHandle(x, { create: true })
  if (text === undefined) return (await (await d.getFileHandle(f)).getFile()).text(); const w = await (await d.getFileHandle(f, { create: true })).createWritable(); await w.write(text); await w.close()
}, [name, path, text])
/** Puts a pretended GitHub and a small index in the place of the real ones. -> { asked: [address], down } */
async function fakeGitHub(p) {
  const g = { asked: [], down: false, slow: 0 }
  await p.route('**/data/crates.json', r => r.fulfill({ json: catalogue }))
  await p.route(/^https:/, async r => { const u = r.request().url(); g.asked.push(u); if (g.slow) await new Promise(ok => setTimeout(ok, g.slow)); if (g.down) return r.abort(); const a = answer(u); return r.fulfill({ status: a.status, body: a.body, headers: { 'access-control-allow-origin': '*' } }) }); return g
}
const adding = (p, name, how = 'Add') => p.getByRole('button', { name: `${how} ${name}`, exact: true })
/** Shared sessions: the page p shares its project, each guest is a browser of its own. The browsers connect over WebRTC, on this machine. */
const button = (p, name) => p.locator('dialog[open] footer button', { hasText: name }).last().click()
async function share(t, p, name = 'Ada') { await p.click('#more'); await p.locator('text=Share session…').click(); await p.fill('#share-name', name); await button(p, 'Start session'); await p.waitForSelector('#share-link') }
async function visit(t, link, name, width = 1280) {
  const ctx = await browser.newContext({ viewport: { width, height: 800 }, permissions: ['clipboard-read', 'clipboard-write'] }), g = await ctx.newPage(); t.watch(g); g.done = () => ctx.close(); await g.goto(link); await g.waitForSelector('#share-name'); g.text = await g.locator('dialog').innerText()
  if (name) { await g.fill('#share-name', name); await button(g, 'Join'); await g.waitForSelector('#share-code') } return g
}
async function connect(t, p, name, { width, may = 'edit' } = {}) {
  if (!await p.locator('#share-link').count()) { await p.click('#session'); await p.locator('.pop button', { hasText: 'Invite' }).click(); await p.waitForSelector('#share-link') }
  const g = await visit(t, await p.inputValue('#share-link'), name, width); await p.fill('#share-reply', await g.inputValue('#share-code')); await p.selectOption('#share-may', may); await button(p, 'Connect'); await p.locator('h2', { hasText: `${name} wants to join` }).waitFor()
  await g.waitForSelector('.code'); g.code = await g.locator('.code').innerText(); assert.match(g.code, /^\w{4}-\w{4}-\w{4}$/); assert.equal(await p.locator('.code').innerText(), g.code, 'both see the same code'); return g
}
const admit = async (p, g) => { await button(p, 'Let in'); await g.waitForFunction(() => adaIde.app.session?.s) }
const stored = p => p.evaluate(() => JSON.stringify(adaIde.app.canonicalProject().docs)), put = (p, doc, needle, off = 0) => p.evaluate(([doc, needle, off]) => { const a = adaIde.app; a.open(doc); const i = a.editor.text.indexOf(needle); if (i < 0) throw new Error('not found: ' + needle); a.editor.select(i + off) }, [doc, needle, off])
async function agree(...pages) { let l; for (let i = 0; i < 40; i++) { l = await Promise.all(pages.map(stored)); if (l.every(x => x === l[0])) { await pages[0].waitForTimeout(350); l = await Promise.all(pages.map(stored)); if (l.every(x => x === l[0])) return JSON.parse(l[0]) } await pages[0].waitForTimeout(150) } for (const x of l) assert.deepEqual(JSON.parse(x), JSON.parse(l[0])) }

const scenes = [
  ['ESP32-C3: a program without tasks is compiled, saved and uploaded', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['esp32c3']; a.load(P, { kind: 'browser' }) }); await fakeEsp(p); await t.clean(); await t.key('Control+u'); await t.wait(60); await t.built(); const body = () => p.locator('#panel-body').innerText()
    assert.match(await body(), /ESP32-C3 DevKit\s+Compiled, waiting for the board\s+Save BIN\s+Connect ESP32-C3[^]*light-rv32im/); assert.doesNotMatch(await body(), /Simulated:|invented/); await t.shot('esp-wait')
    const [d] = await Promise.all([p.waitForEvent('download'), p.click('text=Save BIN')]); assert.equal(d.suggestedFilename(), 'blink.bin'); assert.match(await t.toast(), /esptool --chip esp32c3 write-flash 0x0 blink\.bin/)
    await p.click('text=Connect ESP32-C3'); await p.waitForFunction(() => adaIde.app.builds.get('esp32c3')?.real); assert.match(await body(), /Written, started on the ESP32-C3/); await t.shot('esp-done')
    assert.ok(await t.app(() => fakeEsp.board.flash[0] === 0xe9 && fakeEsp.asked === 1)); await t.key('Control+u'); await t.wait(100); await p.waitForFunction(() => adaIde.app.builds.get('esp32c3')?.real); assert.equal(await t.app(() => fakeEsp.asked), 1)
    await t.key('Control+Shift+m'); assert.match(await body(), /ESP32-C3 runs your program/)
  }],
  ['ESP32-C3: what goes wrong is said, and tried again', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['esp32c3']; a.load(P, { kind: 'browser' }) }); await fakeEsp(p, { trouble: 'chip' }); await t.key('Control+u'); await t.wait(60); await t.built(); const body = () => p.locator('#panel-body').innerText()
    await p.click('text=Connect ESP32-C3'); await p.locator('text=Try again').waitFor(); assert.match(await body(), /This is not an ESP32-C3\s[^]*Nothing was written/); await t.shot('esp-failed')
    await t.app(() => { fakeEsp.board.trouble = null }); await p.click('text=Try again'); await p.waitForFunction(() => adaIde.app.builds.get('esp32c3')?.state === 'wait'); assert.equal(await t.app(() => fakeEsp.asked), 1, 'the wrong board is not taken again by itself'); await p.click('text=Connect ESP32-C3'); await p.waitForFunction(() => adaIde.app.builds.get('esp32c3')?.real)
    await fakeEsp(p, { none: true }); await t.key('Control+u'); await t.wait(60); await t.built(); await p.click('text=Connect ESP32-C3'); await t.wait(100); assert.match(await body(), /No board chosen/)
    await t.app(() => Object.defineProperty(navigator, 'serial', { configurable: true, value: undefined })); await t.key('Control+u'); await t.wait(60); await t.built(); assert.match(await body(), /cannot reach serial ports/)
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['esp32c3']; P.docs['worker#spec'] = 'package Worker is\n   task T;\nend Worker;\n'; P.docs['worker#body'] = 'package body Worker is\n   task body T is\n   begin\n      null;\n   end T;\nend Worker;\n'; P.profile = 'light-tasking'; a.load(P, { kind: 'browser' }) })
    await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await body(), /Simulated\s[^]*does not cover ESP32-C3 programs with tasks/); assert.equal(await p.locator('text=Save BIN').count(), 0); await t.shot('esp-tasks')
  }],
  ['source follows the width of the view, storage does not', {}, async (t, p) => {
    await t.cursor('board@pico#body', 'RP2040.I2C0.Enable'); const a = await t.text(), saved = await t.app(() => adaIde.app.canonicalProject().docs['board@pico#body'])
    const b = await p.locator('#split').boundingBox(); await p.mouse.move(b.x + 3, 300); await p.mouse.down(); await p.mouse.move(860, 300, { steps: 6 }); await p.mouse.up(); await t.wait(250)
    const c = await t.text(), w = await t.app(() => adaIde.app.editor.width)
    assert.ok(w < 50); assert.notEqual(a, c); assert.equal(words(a), words(c)); assert.ok(c.split('\n').every(l => l.length <= w), 'every line fits'); await t.shot('narrow')
    assert.equal(await t.app(() => adaIde.app.canonicalProject().docs['board@pico#body']), saved); assert.equal(await t.app(() => adaIde.app.changes().length), 0)
    assert.match(await p.locator('#status').innerText(), new RegExp(`${w} columns`)); assert.equal(await t.app(() => adaIde.app.hasUndo), false)
    assert.equal(await t.app(() => { const s = adaIde.app.editor; return s.text.slice(s.pos, s.pos + 6) }), 'RP2040')
  }],
  ['typing formats itself and closes blocks', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('if Healthy then'); await t.key('Escape'); await t.key('Enter'); await t.wait(250)
    assert.match(await t.text(), /if Healthy then\n\s+(null;)?\n\s+end if;/); await p.keyboard.type('Climate.Start(Healthy=>Healthy);'); await t.wait(250)
    assert.match(await t.text(), /Climate\.Start \(Healthy => Healthy\);/); await t.clean()
    for (let i = 0; i < 12 && await t.app(() => adaIde.app.changes().length); i++) await t.key('Control+z'); assert.equal(await t.app(() => adaIde.app.changes().length), 0)
  }],
  ['completion offers what is visible', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Signals.'); await p.waitForSelector('.cm-tooltip-autocomplete'); assert.match(await p.locator('.cm-tooltip-autocomplete').innerText(), /Blink/); await t.shot('complete')
    await t.wait(120); await t.key('Enter'); await p.keyboard.type(' (2);'); await t.wait(300); assert.match(await t.text(), /Signals\.Blink \(2\);/); await t.clean()
  }],
  ['rename with F2, preview and project-wide undo', {}, async (t, p) => {
    await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('Flash'); await t.wait(400); assert.match(await p.locator('.ask .out').innerText(), /\d+ places in 2 packages/); await t.shot('rename'); await t.key('Enter'); await t.wait(200)
    assert.match(await t.app(() => adaIde.app.project.docs['signals#spec']), /procedure Flash/); assert.match(await t.text(), /Signals\.Flash/); await t.clean()
    await t.key('Control+z'); await t.wait(200); assert.match(await t.app(() => adaIde.app.project.docs['signals#spec']), /procedure Blink/); assert.match(await t.text(), /Signals\.Blink/)
    await t.key('Control+y'); await t.wait(200); assert.match(await t.text(), /Signals\.Flash/)
    await t.key('Control+z'); await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('loop'); await t.wait(300); assert.match(await p.locator('.ask .out').innerText(), /reserved/); assert.ok(await p.locator('.ask button.primary').isDisabled())
  }],
  ['extract, move and constant by keyboard', {}, async (t, p) => {
    await t.app(() => { const e = adaIde.app.editor, s = e.text, a = s.indexOf('if Healthy then'), b = s.indexOf('Board.Delays'); e.select(a, b); e.view.dispatch({ selection: { anchor: a, head: b } }) }); await t.key('Control+Shift+E'); await p.locator('#ask').fill('Cycle'); await t.wait(350); await t.shot('extract'); await t.key('Enter'); await t.wait(200)
    assert.match(await t.text(), /procedure Cycle/); await t.clean()
    await t.cursor('main#body', '(500)', 1); await t.key('Control+Shift+K'); await p.locator('#ask').fill('Pause_Ms'); await t.wait(300); await t.key('Enter'); await t.wait(200); assert.match(await t.text(), /Pause_Ms : constant := 500;/); await t.clean()
    await t.cursor('climate#spec', 'Centi_Degrees'); await t.key('F6'); await p.locator('#ask').fill('Units'); await t.wait(400); await t.key('Enter'); await t.wait(300); assert.match(await t.app(() => adaIde.app.project.docs['units#spec']), /Centi_Degrees/); await t.clean()
    await t.key('Control+z'); await t.wait(200); await t.key('Control+z'); await t.wait(200); await t.key('Control+z'); await t.wait(200); assert.equal(await t.app(() => adaIde.app.changes().length), 0)
  }],
  ['navigation by symbols', {}, async (t, p) => {
    await t.cursor('main#body', 'Climate.Measure', 9); await t.key('F12'); await t.wait(100); assert.equal(await t.doc(), 'climate#spec'); assert.equal(await t.sel(), 'Measure')
    await t.key('F12'); await t.wait(100); assert.equal(await t.doc(), 'climate#body'); await t.key('Control+F12'); await t.wait(100); assert.equal(await t.doc(), 'climate#spec'); assert.equal(await t.sel(), 'Measure')
    await t.key('Alt+ArrowLeft'); await t.wait(80); await t.key('Alt+ArrowLeft'); await t.wait(80); await t.key('Alt+ArrowLeft'); await t.wait(80); assert.equal(await t.doc(), 'main#body')
    await t.key('Control+p'); await p.keyboard.type('alarm.upd'); await t.wait(100); await t.shot('palette'); await t.key('Enter'); await t.wait(150); assert.equal(await t.doc(), 'climate.alarm#body'); assert.equal(await t.sel(), 'Update')
    await t.key('Shift+F12'); await t.wait(150); assert.match(await p.locator('#panel-body').innerText(), /Main/); await t.shot('refs')
    await t.key('Alt+ArrowUp'); await t.wait(80); assert.equal(await t.sel(), 'Is_Active')
    await t.cursor('board@uno#spec', 'Machine.Blocking.Delays', 18); await t.key('F12'); await t.wait(150); assert.match(await t.doc(), /^crate:machine/); assert.match(await p.locator('#crumb').innerText(), /read only/)
    await p.locator('#tree [data-key="p:climate"]').focus(); await t.key('ArrowDown'); await t.key('ArrowRight'); await t.key('ArrowDown'); await t.key('Enter'); await t.wait(100); assert.match(await t.doc(), /climate\.alarm/)
  }],
  ['targets limit the runtime', {}, async (t, p) => {
    await p.click('#runtime'); assert.ok(await p.locator('#rt-embedded').isDisabled()); assert.match(await p.locator('.pop').innerText(), /Not on Uno: AVR has no tasking runtime/); await t.shot('runtime'); await t.key('Escape')
    await p.click('#targets'); await p.click('#target-uno'); await p.click('#target-esp32c3'); await t.shot('targets'); await t.key('Escape'); await p.click('#runtime'); assert.ok(await p.locator('#rt-embedded').isDisabled()); await p.click('#rt-light-tasking'); await t.wait(100); assert.match(await p.locator('#runtime').innerText(), /light-tasking/)
    await p.click('#targets'); await p.click('#target-uno'); await t.wait(100); assert.match(await t.toast(), /lowered to light/); await t.key('Escape'); await t.app(() => { const a = adaIde.app, d = 'board@esp32c3#spec'; a.change('Break one variant', { ...a.project.docs, [d]: a.project.docs[d].replace(/\bReport\b/g, 'Tell') }) }); await t.wait(200); assert.match(await p.locator('#st-problems').innerText(), /error/)
    await p.click('#st-problems'); assert.match(await p.locator('#panel-body').innerText(), /ESP32-C3 only/); await t.shot('problems')
    await t.key('Control+r'); await t.built(); const b = await p.locator('#panel-body').innerText(); assert.match(b, /ESP32-C3 DevKit\s+\d+ error/); assert.match(b, /Raspberry Pi Pico\s+Compiled/); await t.shot('build-mixed')
  }],
  ['upload to two boards, monitor leads back to the source', {}, async (t, p) => {
    await fakePico(p); await fakeSerial(p); await t.key('Control+u'); await p.locator('text=Connect Pico').click(); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real); await t.shot('uno-wait'); await p.locator('text=Connect Uno').click()
    await p.waitForSelector('#log tbody tr:nth-child(5)', { timeout: 8000 }); const m = await p.locator('#log').innerText(), body = await p.locator('#panel-body').innerText(); assert.doesNotMatch(m, /Pico|imulated/, 'no invented readings from a real board'); assert.match(m, /Uno\s+Events\.Measured\s+2508[^]*Events\.Alarm_Raised/); assert.match(body, /Pico runs your program/); assert.match(body, /Reading at 9,600 baud/); assert.doesNotMatch(body, /imulated/); await t.shot('monitor')
    await p.locator('#log td button').first().click(); await t.wait(100); assert.equal(await t.doc(), 'events#spec'); assert.equal(await t.sel(), 'Measured')
  }],
  ['problems offer fixes', {}, async (t, p) => {
    await t.cursor('main#body', 'Signals.Blink (Times => 5)', 8, 5); await p.keyboard.type('Blnk'); await t.wait(400); await p.click('#st-problems'); assert.match(await p.locator('#panel-body').innerText(), /Change to "Blink"/); await t.shot('fix'); await p.locator('.fix').first().click(); await t.wait(200); await t.clean()
  }],
  ['one procedure, everything else in packages', {}, async (t, p) => {
    await p.click('#add-package'); await p.locator('#ask').fill('Main'); await t.wait(200); await t.key('Enter'); assert.match(await t.toast(), /reserved for the project's one procedure/)
    await p.click('#add-package'); await p.locator('#ask').fill('Climate.Filter'); await t.wait(200); await t.key('Enter'); await t.wait(150); assert.equal(await t.doc(), 'climate.filter#spec'); await t.clean()
    await t.app(() => { const v = adaIde.app.editor.view; v.dispatch({ changes: { from: 0, to: v.state.doc.length, insert: 'procedure Second is\nbegin\n   null;\nend Second;\n' }, userEvent: 'input.paste' }) }); await t.wait(400); assert.match((await t.app(() => adaIde.app.errors().map(e => e.msg))).join(), /only packages may be added/)
    await p.click('#project'); await p.locator('text=New project').click(); await p.locator('text=Discard changes').click(); await p.locator('#new-name').fill('Blinky'); await p.locator('dialog button.primary').click(); await t.wait(200); assert.equal(await p.locator('#project-name').innerText(), 'Blinky'); await t.clean()
    await t.cursor('main#body', 'procedure Main', 11); await t.key('F2'); await p.locator('#ask').fill('Blinky'); await t.wait(300); await t.key('Enter'); await t.wait(200); assert.equal(await t.doc(), 'blinky#body'); await t.clean(); assert.match(await p.locator('#tree').innerText(), /Blinky\s+starts here/)
  }],
  ['a dialog that is closed while it stores or opens loses nothing', { quiet: /status of 409/ }, async (t, p) => {
    const repo = new Repo(null), other = new Repo({ 'alire.toml': 'name = "other"\n', 'src/main.adb': 'procedure Main is\nbegin\n   null;\nend Main;\n' }), late = new Repo(null), host = await fakeHost(p, { 'me/new': repo, 'me/other': other, 'me/late': late })
    // The host answers what matches `hold` only when it is let go.
    let hold = null, go = null; await p.context().route(host.api + '/**', async r => { if (hold?.test(`${r.request().method()} ${r.request().url()}`)) { hold = null; await new Promise(f => { go = f }) } await r.fallback() }); const held = async () => { for (let i = 0; !go && i < 100; i++) await t.wait(20); assert.ok(go, 'the host was asked'); return () => { go(); go = null } }
    const store = async name => { await t.key('Control+s'); await p.locator('input[value=git]').check(); await p.locator('#store-repo').fill(`https://github.com/me/${name}`); await p.locator('#git-token').fill('secret-1'); await p.locator('dialog button.primary').click() }
    // Before anything is written, closing cancels.
    hold = /GET .*me.late$/; await store('late'); let on = await held(); await t.key('Escape'); await t.wait(50); on(); await t.wait(500); assert.deepEqual(late.commits, {}); assert.equal(await t.app(() => adaIde.app.storage.kind), 'browser')
    // Later it goes on, says so, and stores what was there when it began.
    hold = /POST .*git.trees/; await store('new'); on = await held(); await t.key('Escape'); await t.wait(50); assert.match(await t.toast(), /^Storing Climate_Station in me\/new, branch main goes on\./); await typeOn(t, p); on(); await p.waitForFunction(() => adaIde.app.storage.kind === 'git'); assert.match(await t.toast(), /Climate_Station is stored/)
    assert.equal(await t.app(() => adaIde.app.changeText()), '1 package'); assert.ok(await typed(t)); await p.click('#project'); await p.locator('text=Get changes of others').click(); await p.locator('#toast', { hasText: 'Nothing new' }).waitFor(); assert.ok(await typed(t))
    // Opening: closed, nothing happens; changed without closing, for example by a guest, the question comes again.
    const ask = async () => { await p.click('#project'); await p.locator('text=Open from Git').click(); await p.locator('text=Discard changes').click(); await p.locator('#git-repo').fill('https://github.com/me/other'); hold = /GET .*git.blobs/; await p.locator('dialog button.primary').click(); return held() }
    on = await ask(); await p.locator('dialog button', { hasText: 'Cancel' }).click(); on(); await t.wait(500); assert.equal(await p.locator('dialog').count(), 0); assert.equal(await p.locator('#project-name').innerText(), 'Climate_Station'); assert.ok(await typed(t))
    on = await ask(); await t.app(() => { const a = adaIde.app; a.edited('events#spec', a.project.docs['events#spec'] + '--  by a guest\n') }); on(); await p.locator('text=Leave this project?').waitFor(); assert.match(await p.locator('dialog').innerText(), /2 packages changed/); await p.locator('text=Discard changes').click(); await t.wait(200); assert.equal(await p.locator('#project-name').innerText(), 'Other'); await p.locator('dialog', { hasText: 'Other is open' }).waitFor(); await t.key('Escape')
    // Another project opened while a store goes on is not touched by it.
    await t.app(() => { const a = adaIde.app; a.load(a.sample('blink'), { kind: 'browser' }) }); hold = /POST .*git.trees/; await store('late'); on = await held(); await t.key('Escape'); await t.app(() => { const a = adaIde.app; a.load(a.sample('two_tasks'), { kind: 'browser' }) }); on(); await p.locator('#toast', { hasText: 'Blink is stored in me/late' }).waitFor()
    await t.wait(200); assert.match(late.files()['alire.toml'], /name = "blink"/); assert.deepEqual(await t.app(() => [adaIde.app.project.name, adaIde.app.storage.kind]), ['Two_Tasks', 'browser'])
  }],
  ['two tabs: neither writes over the draft of the other without a question', {}, async (t, p) => {
    await t.wait(500); const q = await p.context().newPage(), text = x => x.evaluate(() => adaIde.app.project.docs['climate.alarm#spec']), kept = () => p.evaluate(() => JSON.parse(localStorage.getItem('ada-web-ide/1')).project.docs['climate.alarm#spec']), dlg = x => x.locator('dialog', { hasText: 'Another tab changed the draft' })
    await q.goto(p.url()); await q.waitForFunction(() => window.adaIde); const edit = (x, a, b) => x.evaluate(([a, b]) => { const A = adaIde.app; A.open('climate.alarm#spec'); const i = A.editor.text.indexOf(a); A.editor.select(i, i + a.length); A.editor.view.dispatch(A.editor.view.state.replaceSelection(b)) }, [a, b]), click = x => x.evaluate(() => adaIde.app.open('signals#spec'))
    await click(q); await t.wait(600); await click(p); await t.wait(600); assert.equal(await dlg(p).count() + await dlg(q).count(), 0, 'looking around is no change')
    await edit(p, '28.0', '30.0'); await t.wait(600); assert.match(await kept(), /30\.0/); await click(q); await dlg(q).waitFor(); assert.match(await kept(), /30\.0/); assert.match(await q.locator('#st-saved').innerText(), /Not saved: another tab/)
    await q.keyboard.press('Escape'); await t.wait(600); assert.equal(await dlg(q).count(), 0, 'asked once'); await edit(q, '28.0', '31.0'); await dlg(q).waitFor(); assert.match(await kept(), /30\.0/); await dlg(q).locator('button', { hasText: 'of the other tab' }).click(); await t.wait(700); assert.match(await text(q), /30\.0/); assert.match(await q.locator('#st-saved').innerText(), /Draft kept/); assert.equal(await dlg(q).count(), 0)
    await edit(q, '30.0', '32.0'); await t.wait(600); assert.match(await kept(), /32\.0/); await edit(p, '30.0', '33.0'); await dlg(p).waitFor(); await t.shot('two-tabs'); await dlg(p).locator('button', { hasText: 'of this tab' }).click(); await t.wait(100); assert.match(await kept(), /33\.0/); assert.equal(await dlg(p).count(), 0)
  }],
  ['Git: open, commit by package and symbol, reload keeps the draft but not the token', { quiet: /status of 401/ }, async (t, p) => {
    const repo = new Repo({ ...await filesOf(t, 'climate_station'), 'README.md': 'mine' }), host = await fakeHost(p, { 'me/station': repo }); await openRepo(t, p); await t.clean(); assert.match(await p.locator('#st-storage').innerText(), /github\.com\/me\/station \(main\)\s*up to date/); assert.ok(await p.locator('#commit').isDisabled())
    await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(700); await t.key('Control+s'); const d = await p.locator('dialog').innerText(); assert.match(d, /Climate\.Alarm\s+Threshold/); assert.match(d, /name and e-mail address[^]*public repository/); assert.match(d, /Contents: Read and write/); await t.shot('commit')
    await p.locator('dialog button.primary').click(); await t.wait(100); assert.match(await p.locator('dialog .bad').innerText(), /access token is needed/); await p.locator('#git-token').fill('wrong'); await p.locator('dialog button.primary').click(); await t.wait(200); assert.match(await p.locator('dialog .bad').innerText(), /does not accept the access token/); await t.shot('commit-refused'); await t.key('Escape')
    await p.reload(); await p.waitForFunction(() => window.adaIde); await t.wait(200); assert.match(await t.text(), /30\.0/); await t.key('Control+s'); await p.locator('#commit-msg').fill('Warmer'); await p.locator('#git-token').fill('secret-1'); await t.key('Enter'); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(await t.toast(), /1 package committed to main/); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
    assert.equal(repo.commits[repo.branches.main].message, 'Warmer'); assert.match(repo.files()['src/climate-alarm.ads'], /30\.0/); assert.equal(repo.files()['README.md'], 'mine'); assert.ok(await t.app(() => !JSON.stringify([{ ...localStorage }, { ...sessionStorage }, location.href]).includes('secret'))); assert.ok(host.log.every(l => !l.url.includes('secret')))
    await t.cursor('climate.alarm#spec', '30.0', 0, 4); await p.keyboard.type('31.0'); await t.wait(300); await t.key('Control+s'); assert.equal(await p.locator('#git-token').isVisible(), false, 'asked once'); await p.locator('#commit-branch').fill('try'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(repo.files('try')['src/climate-alarm.ads'], /31\.0/); assert.match(repo.files()['src/climate-alarm.ads'], /30\.0/); assert.match(await p.locator('#st-storage').innerText(), /\(try\)/)
  }],
  ['Git: a commit of somebody else is merged, a conflict is decided by the person', {}, async (t, p) => {
    const repo = new Repo(await filesOf(t, 'climate_station')); await fakeHost(p, { 'me/station': repo }); await openRepo(t, p); const push = (f, a, b) => repo.push({ [f]: repo.files()[f].replace(a, b) }), commit = async () => { await t.key('Control+s'); if (await p.locator('#git-token').isVisible()) await p.locator('#git-token').fill('secret-1'); await p.locator('dialog button.primary').click() }
    push('src/climate.ads', 'end Climate;', '   Other : constant := 1;\n\nend Climate;'); await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(300); await commit(); await p.locator('dialog').waitFor({ state: 'detached' }); await t.wait(200)
    assert.match(repo.files()['src/climate.ads'], /Other/); assert.match(repo.files()['src/climate-alarm.ads'], /30\.0/); assert.match(await t.app(() => adaIde.app.project.docs['climate#spec']), /Other/); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
    push('src/climate-alarm.ads', '30.0', '35.0'); push('src/events.ads', 'end Events;', '   Extra : constant := 1;\nend Events;'); await t.cursor('climate.alarm#spec', '30.0', 0, 4); await p.keyboard.type('20.0'); await t.wait(300); await commit(); await p.locator('.conflict').waitFor()
    const d = await p.locator('dialog').innerText(); assert.match(d, /Climate\.Alarm: Threshold/); assert.match(d, /Yours[^]*20\.0[^]*In the repository[^]*35\.0/); await p.locator('dialog button.primary').click(); assert.match(await p.locator('dialog .bad').innerText(), /Choose a version for Threshold/); await t.shot('conflict'); assert.match(repo.files()['src/climate-alarm.ads'], /35\.0/)
    await p.locator('.conflict input[value=ours]').check(); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); await p.waitForFunction(() => !adaIde.app.changeText()); assert.match(repo.files()['src/climate-alarm.ads'], /20\.0/); assert.match(repo.files()['src/events.ads'], /Extra/); await t.clean()
    // Merged, but it does not fit: nothing is committed until the person has looked.
    push('src/signals.ads', /\bBlink\b/g, 'Flash'); push('src/signals.adb', /\bBlink\b/g, 'Flash'); const head = repo.branches.main; await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Signals.Blink (1);'); await t.wait(300); await commit(); await t.wait(400); assert.match(await t.toast(), /do not fit together/); assert.equal(repo.branches.main, head); assert.notDeepEqual(await t.app(() => adaIde.app.errors()), [])
  }],
  ['Git: branches, several projects, own repositories, GitLab', { quiet: /status of 404/ }, async (t, p) => {
    const a = await filesOf(t, 'blink'), b = await filesOf(t, 'two_tasks'), at = (d, o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [`${d}/${k}`, v])), repo = new Repo({ ...at('ada/blink', a), ...at('ada/two_tasks', b) }); repo.branches.old = repo.commit({ 'ada/blink/alire.toml': null, ...Object.fromEntries(Object.keys(at('ada/blink', a)).map(k => [k, null])) }, 'x', repo.branches.main)
    await fakeHost(p, { 'group/sub/many': repo, 'me/empty': new Repo(null) }, FakeGitLab); const ask = async s => { await p.click('#project'); await p.locator('text=Open from Git').click(); await p.locator('#git-repo').fill(s) }
    await ask('nonsense'); await t.key('Enter'); await p.locator('dialog .bad').waitFor(); assert.match(await p.locator('dialog .bad').innerText(), /github\.com or gitlab\.com/); await p.locator('#git-repo').fill('https://gitlab.com/group/sub/none'); await t.key('Enter'); await t.wait(200); assert.match(await p.locator('dialog .bad').innerText(), /no public repository/)
    await p.locator('dialog summary').click(); assert.match(await p.locator('dialog').innerText(), /scope api[^]*personal data[^]*only to gitlab\.com/); await p.locator('#git-token').fill('secret-1'); await p.locator('text=List my repositories').click(); await p.locator('dialog .card').first().waitFor(); await t.shot('open-git'); await p.locator('.card', { hasText: 'me/empty' }).click(); await p.locator('dialog button.primary').click(); await t.wait(200); assert.match(await p.locator('dialog .bad').innerText(), /still empty/)
    await p.locator('.card', { hasText: 'group/sub/many' }).click(); await p.locator('dialog button.primary').click(); await p.locator('#git-branch').waitFor(); await t.shot('open-choose'); assert.equal(await p.locator('.card').count(), 2); await p.locator('#git-branch').selectOption('old'); await t.wait(250); assert.equal(await p.locator('.card').count(), 1); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' })
    assert.equal(await p.locator('#project-name').innerText(), 'Two_Tasks'); assert.equal(await t.app(() => adaIde.app.project.profile), 'light-tasking'); assert.match(await p.locator('#st-storage').innerText(), /gitlab\.com\/group\/sub\/many \(old\)/); await t.clean()
    await ask('https://gitlab.com/group/sub/many/-/tree/main/ada/blink'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.equal(await p.locator('#project-name').innerText(), 'Blink'); await t.cursor('main#body', '500', 0, 3); await p.keyboard.type('250'); await t.wait(300); await t.key('Control+s'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(repo.files()['ada/blink/src/main.adb'], /250/)
    await p.click('#project'); await p.locator('text=New project').click(); await p.locator('#new-name').fill('Fresh'); await p.locator('dialog button.primary').click(); await t.wait(200); await t.key('Control+s'); await p.locator('.card', { hasText: 'Git repository' }).click(); await p.locator('#store-repo').fill('gitlab.com/me/empty'); await t.shot('store'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(await t.toast(), /Fresh is stored in me\/empty, branch main/); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
  }],
  ['folder: store, save, changes made outside, reconnect after a reload', {}, async (t, p) => {
    await fakeFolder(p, 'station'); await disk(p, 'station', 'notes.txt', 'mine'); await t.key('Control+s'); await t.shot('store-folder'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(await t.toast(), /stored in the folder station/); assert.match(await disk(p, 'station', 'alire.toml'), /# targets = \["pico", "uno"\]/)
    await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(300); assert.equal(await p.locator('#commit').innerText(), 'Save'); await t.key('Control+s'); await p.waitForFunction(() => !adaIde.app.changeText()); assert.match(await disk(p, 'station', 'src/climate-alarm.ads'), /30\.0/); assert.equal(await disk(p, 'station', 'notes.txt'), 'mine')
    const outside = async (f, a, b) => { await disk(p, 'station', f, (await disk(p, 'station', f)).replace(a, b)); await t.app(() => dispatchEvent(new Event('focus'))) }
    await outside('src/climate.ads', 'end Climate;', '   Other : constant := 1;\n\nend Climate;'); await p.waitForFunction(() => /Other/.test(adaIde.app.project.docs['climate#spec'])); assert.match(await t.toast(), /Climate changed in the folder station/); assert.equal(await t.app(() => adaIde.app.changeText()), '')
    const was = await disk(p, 'station', 'src/climate.ads'); await p.evaluate(async t => { const d = await (await navigator.storage.getDirectory()).getDirectoryHandle('station'), w = await (await (await d.getDirectoryHandle('src')).getFileHandle('climate.ads')).createWritable(); await w.write(Uint8Array.from(t + '--  \xe4\n', c => c.charCodeAt(0))); await w.close(); dispatchEvent(new Event('focus')) }, was)
    await p.locator('#toast', { hasText: 'src/climate.ads is not UTF-8 text.' }).waitFor(); assert.ok(await t.app(() => adaIde.app.project.docs['climate#spec'])); await t.clean(); await disk(p, 'station', 'src/climate.ads', was)
    await t.cursor('climate.alarm#spec', '30.0', 0, 4); await p.keyboard.type('20.0'); await t.wait(300); await outside('src/climate-alarm.ads', '30.0', '35.0'); await p.locator('#toast button').waitFor(); assert.match(await t.toast(), /Another program changed files/); await p.locator('#toast button').click(); await p.locator('.conflict').waitFor(); await p.locator('.conflict input[value=theirs]').check(); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); await t.wait(150); assert.match(await t.app(() => adaIde.app.project.docs['climate.alarm#spec']), /35\.0/); assert.equal(await t.app(() => adaIde.app.changeText()), '')
    // Chrome forgets the permission with the page; the handle stays.
    await p.addInitScript(() => { let ok = false; const P = FileSystemHandle.prototype; P.queryPermission = async () => ok ? 'granted' : 'prompt'; P.requestPermission = async () => { window.asked = (window.asked || 0) + 1; if (window.refuse) return 'denied'; ok = true; return 'granted' } })
    await t.cursor('climate.alarm#spec', '35.0', 0, 4); await p.keyboard.type('36.0'); await t.wait(700); await p.reload(); await p.waitForFunction(() => window.adaIde?.app.away); await t.wait(100); assert.match(await p.locator('#st-storage').innerText(), /station, not connected/); assert.equal(await p.locator('#commit').innerText(), 'Reconnect'); await t.shot('reconnect')
    await t.app(() => { refuse = true }); await p.click('#commit'); await t.wait(150); assert.match(await t.toast(), /Without permission/); await t.app(() => { refuse = false }); await p.click('#commit'); await p.waitForFunction(() => !adaIde.app.away); assert.match(await t.toast(), /is connected/); await p.click('#commit'); await p.waitForFunction(() => !adaIde.app.changeText()); assert.match(await disk(p, 'station', 'src/climate-alarm.ads'), /36\.0/)
  }],
  ['folder: open an existing crate, and what cannot be opened', {}, async (t, p) => {
    const files = await filesOf(t, 'two_tasks'), menu = async () => { await p.click('#project'); await p.locator('text=Open folder').click() }; await fakeFolder(p, 'nothing'); await menu(); await t.wait(200); assert.match(await t.toast(), /No Ada project was found here/)
    for (const [f, x] of Object.entries(files)) await disk(p, 'tasks', f, x); await disk(p, 'tasks', 'src/sub/heartbeat.ads', 'package Heartbeat is\nend Heartbeat;\n'); await fakeFolder(p, 'tasks'); await menu(); await p.locator('dialog').waitFor(); assert.match(await p.locator('dialog').innerText(), /sub\/heartbeat\.ads was not opened/); await t.shot('open-notes'); await t.key('Escape'); assert.equal(await p.locator('#project-name').innerText(), 'Two_Tasks'); assert.deepEqual(await t.app(() => [adaIde.app.project.targets, adaIde.app.project.profile, adaIde.app.changeText()]), [['pico', 'esp32c3'], 'light-tasking', ''])
    await p.click('#project'); await p.locator('text=New project').click(); await p.locator('dialog button.primary').click(); await t.wait(150); await t.key('Control+s'); await p.locator('dialog button.primary').click(); await p.locator('dialog .bad').waitFor(); assert.match(await p.locator('dialog .bad').innerText(), /there already\. Nothing was written/); await t.key('Escape')
    await t.app(() => { delete window.showDirectoryPicker; delete Window.prototype.showDirectoryPicker }); await p.click('#project'); await p.locator('text=Open folder').click(); await p.locator('text=Discard changes').click(); await t.wait(150); assert.match(await t.toast(), /cannot open folders\. Use Chrome or Edge/)
  }],
  ['a draft from the time of the simulated storage is not stored anywhere', {}, async (t, p) => {
    await p.addInitScript(() => { const k = 'ada-web-ide/1', s = JSON.parse(localStorage.getItem(k)); if (s) { s.storage = { kind: 'git', repo: 'https://github.com/example/climate-station', branch: 'main' }; localStorage.setItem(k, JSON.stringify(s)) } }); await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(700); await p.reload(); await p.waitForFunction(() => window.adaIde); assert.match(await p.locator('#st-storage').innerText(), /Not stored yet/); assert.match(await t.text(), /30\.0/)
  }],
  ['crates from Alire', {}, async (t, p) => {
    const g = await fakeGitHub(p); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico', 'uno']; a.load(P, { kind: 'browser' }) }); await p.click('#add-crate'); await adding(p, 'littlefs').waitFor(); assert.match(await p.locator('dialog').innerText(), /Not for Uno: Cortex-M only/); assert.match(await p.locator('dialog').innerText(), /GitHub then sees your IP address/)
    await p.locator('#crate-q').fill('with'); await adding(p, 'with_c').waitFor(); assert.deepEqual(g.asked, [], 'searching asks nobody'); await p.locator('#crate-q').fill('littl'); await adding(p, 'littlefs').click(); await adding(p, 'littlefs', 'Added').waitFor(); await t.shot('crates'); assert.ok(g.asked.every(u => /^https:\/\/(raw\.githubusercontent|api\.github)\.com\//.test(u)) && g.asked.length); await t.key('Escape')
    await t.wait(100); assert.match(await p.locator('#crates').innerText(), /littlefs[^]*bits\s+for littlefs/)
    const main = await t.app(() => adaIde.app.mainDoc()); await t.cursor(main, 'with Board;'); await p.keyboard.type('with Littlefs;'); await t.key('Enter'); await t.wait(200); await t.cursor(main, 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Littlefs.'); await p.waitForSelector('.cm-tooltip-autocomplete'); assert.match(await p.locator('.cm-tooltip-autocomplete').innerText(), /Blocks/); await t.shot('crate-complete')
    await t.key('Escape'); for (let i = 0; i < 9; i++) await t.key('Backspace'); await p.keyboard.type('pragma Assert (Littlefs.Blocks (513) = 2);'); await t.wait(300); await t.clean()
    await t.cursor(main, 'Blocks', 2); await t.key('F12'); await t.wait(200); assert.match(await t.doc(), /^crate:littlefs/); assert.match(await t.text(), /Counts the blocks/); await t.shot('crate-spec')
    await t.app(d => adaIde.app.open(d), main); await t.key('Control+r'); await t.built(); assert.deepEqual(await t.app(() => [...adaIde.app.builds.values()].map(b => b.state)), ['done', 'done'], await p.locator('#panel-body').innerText()); await t.shot('crate-built')
    await p.click('#project'); await p.locator('text=Derived files').click(); await p.waitForSelector('dialog .file .pre'); await p.locator('summary', { hasText: 'Crates from Alire' }).click(); const files = await p.locator('dialog').innerText(); assert.match(files, /littlefs = "=1\.0\.0"/); assert.match(files, /bits 1\.2\.0\s+https:\/\/github\.com\/made-up\/bits/); await p.locator('summary', { hasText: 'Crates from Alire' }).scrollIntoViewIfNeeded(); await t.shot('crate-plan'); await t.key('Escape')
    g.down = true; const n = g.asked.length; await p.reload(); await p.waitForFunction(() => window.adaIde); await p.waitForFunction(() => adaIde.app.library.crates.filter(c => c.index).length === 2); await t.wait(200); assert.equal(g.asked.length, n, 'kept in this browser'); assert.doesNotMatch(await p.locator('#crates').innerText(), /no sources/); await t.clean()
    await p.locator('#crates button', { hasText: 'littlefs' }).click(); assert.match(await p.locator('.menu').innerText(), /Version 1\.0\.0, MIT/); await t.shot('crate-menu'); await p.locator('.menu >> text=Remove crate').click(); await t.wait(200); assert.doesNotMatch(await p.locator('#crates').innerText(), /littlefs|bits/); await t.app(() => adaIde.app.undoProject()); await t.wait(200); assert.match(await p.locator('#crates').innerText(), /littlefs[^]*bits/); await t.clean()
  }],
  ['sources of another project are never taken for those of this one', {}, async (t, p) => {
    const g = await fakeGitHub(p), blink = o => t.app(o => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load({ ...P, ...o }, { kind: 'browser' }) }, o), add = async () => { await p.click('#add-crate'); await p.locator('#crate-q').fill('bits'); await adding(p, 'bits').click(); await adding(p, 'bits', 'Added').waitFor(); await t.key('Escape') }
    const used = () => t.app(async () => { const { loaded } = await import('/src/platform/alire.js'), a = adaIde.app; return [a.project.lock.crates[0].origin.repo, ...loaded(a.project, a.library).map(c => `${c.web.split('/')[3]} ${/Forked/.test(c.specs['bits.ads'])}`), a.library.crates.filter(c => c.index).length] })
    await blink(); await add(); const own = await t.app(() => adaIde.app.project.lock), other = JSON.parse(JSON.stringify(own).replaceAll('made-up/', 'fork/')); delete other.crates[0].sum; assert.deepEqual(await used(), ['made-up/bits', 'made-up false', 1])
    // Same name, same version, another repository
    await blink({ crates: ['bits'], lock: other }); await t.wait(300); assert.match(await p.locator('#crates').innerText(), /bits\s+no sources/); assert.deepEqual(await used(), ['fork/bits', 0]); await p.locator('#crates button', { hasText: 'bits' }).click(); await p.locator('text=Load sources from GitHub').click(); await p.locator('#toast', { hasText: 'The sources are here' }).waitFor(); assert.deepEqual(await used(), ['fork/bits', 'fork true', 1])
    g.down = true; await blink({ crates: ['bits'], lock: own }); await t.wait(400); assert.deepEqual(await used(), ['made-up/bits', 'made-up false', 1]); assert.doesNotMatch(await p.locator('#crates').innerText(), /no sources/)
    // A project without a lock gets what the index says, whatever was open before.
    g.down = false; await blink({ crates: ['bits'], lock: other }); await t.wait(400); assert.deepEqual(await used(), ['fork/bits', 'fork true', 1]); await blink(); await add(); assert.deepEqual(await used(), ['made-up/bits', 'made-up false', 1])
  }],
  ['crates come, go and come back together with their versions', {}, async (t, p) => {
    const g = await fakeGitHub(p), blink = o => t.app(o => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; P.docs = { ...P.docs, ...o?.docs }; a.load({ ...P, ...o, docs: P.docs }, { kind: 'browser' }) }, o)
    const add = async (n, how = 'Added') => { await p.click('#add-crate'); await p.locator('#crate-q').fill(n); await adding(p, n).click(); if (how) await adding(p, n, how).waitFor(); else await p.locator('.card .bad').first().waitFor(); const text = await p.locator('dialog').innerText(); await t.key('Escape'); return text }, remove = async n => { await p.locator('#crates button', { hasText: n }).first().click(); await p.locator('.menu >> text=Remove crate').click(); await t.wait(200) }
    const now = () => t.app(async () => { const { planned, loaded } = await import('/src/platform/alire.js'), a = adaIde.app, l = planned(a.project); return [a.project.crates.join(), l.map(r => `${r.name} ${r.version}`).join(), loaded(a.project, a.library).length === l.length] }), both = ['littlefs', 'bits 1.2.0,littlefs 1.0.0', true], friend = ['old_friend', 'bits 2.0.0,old_friend 1.0.0', true], none = ['', '', true]
    const step = async (back, want, text) => { await t.app(back => back ? adaIde.app.undoProject() : adaIde.app.redoProject(), back); assert.match(await t.toast(), text); await t.wait(300); assert.deepEqual(await now(), want); await t.clean() }
    await blink(); await add('littlefs'); assert.match(await t.toast(), /^littlefs added, with 1 crate it needs/); assert.deepEqual(await now(), both); await remove('littlefs'); assert.match(await t.toast(), /^Remove crate littlefs\.(?! Changes)/); await add('old_friend'); assert.deepEqual(await now(), friend)
    await step(true, none, /Undone: Add crate old_friend/); await step(true, both, /Undone: Remove crate littlefs/); await step(true, none, /Undone: Add crate littlefs/); await step(false, both, /Redone: Add crate littlefs/); await step(false, none, /Redone: Remove crate littlefs/); await step(false, friend, /Redone: Add crate old_friend/)
    // Undoing a change of the source leaves crates alone.
    await t.app(() => adaIde.app.newPackage('Helpers')); await step(true, friend, /Undone: New package Helpers/)
    // A crate that is removed while its sources load stays away.
    const lock = await t.app(() => adaIde.app.project.lock), empty = () => t.app(() => new Promise((ok, no) => { const r = indexedDB.open('ada-web-ide-crates'); r.onerror = no; r.onsuccess = () => { const x = r.result.transaction('files', 'readwrite'); x.objectStore('files').clear(); x.oncomplete = ok } }))
    await blink({ crates: ['old_friend'], lock }); await t.wait(700); await empty(); await p.reload(); await p.waitForFunction(() => window.adaIde); await t.wait(300); assert.match(await p.locator('#crates').innerText(), /no sources/); g.slow = 400; await p.locator('#crates button', { hasText: 'old_friend' }).click(); await p.locator('text=Load sources from GitHub').click(); await t.wait(200); await remove('old_friend'); await t.wait(2500); assert.deepEqual(await now(), none); assert.doesNotMatch(await t.toast(), /sources are here|changed while/)
    // So does what others changed meanwhile.
    await t.app(() => adaIde.app.undoProject()); await empty(); await t.app(() => location.reload()); await t.wait(500); await p.waitForFunction(() => window.adaIde); await t.wait(300); await p.locator('#crates button', { hasText: 'old_friend' }).click(); await p.locator('text=Load sources from GitHub').click(); await t.wait(200); await t.app(() => { const a = adaIde.app; a.project.lock = structuredClone(a.project.lock); a.project.lock.crates[1].description = 'theirs'; a.emit('project') }); await p.locator('#toast', { hasText: 'The crates of this project changed while old_friend was loading. Try again.' }).waitFor(); assert.equal(await t.app(() => adaIde.app.project.lock.crates[1].description), 'theirs'); g.slow = 0
    // The project's own package would take the place of the crate's.
    await blink({ docs: { 'bits#spec': 'package Bits is\n   X : constant Integer := 1;\nend Bits;\n' } }); assert.match(await add('littlefs', null), /This project has a package Bits, and so has crate bits\. Rename yours first\./); assert.deepEqual(await now(), none)
  }],
  ['a crate that arrives while somebody types leaves the text and the cursor alone', { quiet: /ERR_FAILED/ }, async (t, p) => {
    const g = await fakeGitHub(p); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); const crates = () => t.app(() => adaIde.app.project.crates.join()), has = async w => (await t.text()).includes(w)
    const start = async n => { await p.click('#add-crate'); await p.locator('#crate-q').fill(n); await adding(p, n).click(); await t.wait(50); await t.key('Escape') }, word = 'Counter_Of_Everything_That_Was_Typed_While_It_Was_Loading'
    await t.cursor('main#body', 'Period_Ms'); await p.locator('.cm-content').focus(); await p.keyboard.type('Early_'); g.slow = 200; await start('littlefs'); await t.cursor(null, 'begin'); await p.keyboard.type(word, { delay: 60 }); await t.wait(700); assert.equal(await crates(), 'littlefs'); assert.ok(await has(word + 'begin')); assert.ok(await has('Early_Period_Ms'))
    // Undo takes back what was typed since, then the crate, then what was typed before it; Redo the other way round.
    const back = async (key, done) => { for (let i = 0; i < 40 && !await done(); i++) await t.key(key); assert.ok(await done(), key) }
    await t.app(() => adaIde.app.editor.select(0, 0, true)); await t.wait(600); await p.keyboard.type('--  late'); await t.key('Control+z'); assert.ok(!await has('late')); assert.equal(await crates(), 'littlefs'); await back('Control+z', async () => await crates() === ''); assert.ok(await has('Early_Period_Ms')); await back('Control+z', async () => !await has('Early_')); assert.equal(await crates(), ''); await back('Control+y', async () => await crates() === 'littlefs'); assert.ok(await has('Early_Period_Ms'))
    // Reading a crate goes on when another one comes, and ends when this one goes.
    g.slow = 0; await t.app(() => adaIde.app.open('crate:littlefs/littlefs.ads')); await start('streamer'); await p.locator('#toast', { hasText: 'streamer added' }).waitFor(); assert.equal(await t.doc(), 'crate:littlefs/littlefs.ads'); await t.key('Control+z'); assert.equal(await crates(), 'littlefs'); await p.locator('#crates button', { hasText: 'littlefs' }).click(); await p.locator('.menu >> text=Remove crate').click(); await t.wait(200); assert.equal(await t.doc(), 'main#body')
    // The names of a crate that is gone are free, and a crate that fails says so when its dialog is closed.
    assert.equal(await t.app(() => adaIde.app.newPackage('Bits')), null); g.slow = 300; await start('old_friend'); await p.locator('#toast', { hasText: 'This project has a package Bits, and so has crate bits.' }).waitFor()
  }],
  ['crates that cannot be used say why', { quiet: /ERR_FAILED/ }, async (t, p) => {
    const g = await fakeGitHub(p); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await p.click('#add-crate'); g.down = true
    await p.locator('#crate-q').fill('with_c'); await adding(p, 'with_c').click(); await p.locator('text=GitHub cannot be reached').waitFor(); g.down = false; await p.locator('.card button', { hasText: 'Try again' }).or(adding(p, 'with_c')).first().click(); await p.locator('text=parts in C or assembler').waitFor(); await t.shot('crate-refused')
    await p.getByRole('button', { name: 'Add with_c by name only' }).focus(); await t.key('Enter'); await t.wait(100); assert.match(await t.toast(), /by name only/); await p.locator('#crate-q').fill('old'); await adding(p, 'old_friend').click(); await adding(p, 'old_friend', 'Added').waitFor(); await p.locator('#crate-q').fill('littlefs'); await adding(p, 'littlefs').click(); await p.locator('.card .bad', { hasText: 'bits' }).waitFor(); await t.shot('crate-conflict')
    await p.locator('#crate-q').fill('streamer'); await adding(p, 'streamer').click(); await adding(p, 'streamer', 'Added').waitFor(); await t.key('Escape'); await t.wait(100); assert.match(await p.locator('#crates').innerText(), /with_c\s+no sources/)
    const main = await t.app(() => adaIde.app.mainDoc()); await t.cursor(main, 'with Board;'); await p.keyboard.type('with Streamer;'); await t.key('Enter'); await t.wait(200); await t.clean(); await t.key('Control+r'); await t.built(); await t.wait(200); assert.match(await p.locator('#crates').innerText(), /streamer\s+fails on Pico/)
    await p.locator('#panel button', { hasText: 'Show' }).first().click(); await t.wait(200); assert.match(await p.locator('#panel-body').innerText(), /crate streamer: the runtime of this board has no Ada\.Streams/i); await t.shot('crate-fails')
  }],
  ['sources that are gone from the browser are loaded again after a click', {}, async (t, p) => {
    const g = await fakeGitHub(p); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await p.click('#add-crate'); await p.locator('#crate-q').fill('bits'); await adding(p, 'bits').click(); await adding(p, 'bits', 'Added').waitFor(); await t.wait(600); const n = g.asked.length
    await p.goto(`http://localhost:${PORT}/data/library.json`); await p.evaluate(() => new Promise((ok, no) => { const r = indexedDB.deleteDatabase('ada-web-ide-crates'); r.onsuccess = ok; r.onerror = r.onblocked = no })); await p.goto(`http://localhost:${PORT}/`); await p.waitForFunction(() => window.adaIde); await t.wait(400); assert.match(await p.locator('#crates').innerText(), /bits\s+no sources/); assert.equal(g.asked.length, n)
    await t.key('Control+r'); assert.match(await t.toast(), /not in this browser.*IP address/s); await t.shot('crate-missing'); await p.locator('#toast button', { hasText: 'Load from GitHub' }).click(); await t.built(); assert.ok(g.asked.length > n); assert.deepEqual(await t.app(() => [...adaIde.app.builds.values()].map(b => b.state)), ['done'])
  }],
  ['ligatures: symbols are joined, text and widths stay', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['uno']; P.docs['main#body'] = '--  a <= b => c, T ≤ 5 → Größe ≠ Ω·µ ─ Ж\nwith Board;\nprocedure Main is\n   type A is array (1 .. 3) of Integer;\n   X : A := (1 => 2 ** 2, others => 0);\nbegin\n   Board.Setup;\n   if X (1) <= 2 and then X (2) /= 0 then\n      X (3) := 1;\n   end if;\nend Main;\n'; a.load(P, { kind: 'browser' }) }); await t.wait(300); await p.evaluate(() => document.fonts.ready); await t.wait(200)
    const look = () => p.evaluate(() => { const v = adaIde.app.editor.view, cols = e => +(e.getBoundingClientRect().width / v.defaultCharacterWidth).toFixed(2), c = document.querySelector('.a-com'); return { text: v.state.doc.toString(), ops: [...document.querySelectorAll('.a-op')].map(e => [e.textContent, cols(e)]), com: [[...c.textContent].length, cols(c), getComputedStyle(c).fontFamily.split(',')[0], getComputedStyle(c).fontVariantLigatures], lines: [...document.querySelectorAll('.cm-line')].map(l => +l.getBoundingClientRect().height.toFixed(2)) } })
    const shot = s => p.locator('.a-op', { hasText: s }).first().screenshot().then(b => b.toString('base64')), syms = [':=', '=>', '<=', '/=', '..', '**'], shots = async () => { const o = []; for (const s of syms) o.push(await shot(s)); return o }, a = await look(), joined = await shots()
    assert.deepEqual([...new Set(a.ops.map(o => o[0]))].sort(), [...syms].sort()); assert.ok(a.ops.every(o => o[1] === 2), JSON.stringify(a.ops)); assert.equal(new Set(a.lines).size, 1, a.lines.join())
    assert.equal(a.com[0], a.com[1], 'every character of the comment has the usual width'); assert.match(a.com[2], /JetBrains/); assert.equal(a.com[3], 'none'); await t.shot('ligatures')
    await p.click('#more'); await p.locator('text=Turn ligatures off').click(); const b = await look(); assert.deepEqual(b, a); (await shots()).forEach((x, i) => assert.notEqual(x, joined[i], syms[i]))
    await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Compiled/); await t.clean()
    await p.reload(); await p.waitForFunction(() => window.adaIde?.app.doc); assert.ok(await p.evaluate(() => document.documentElement.classList.contains('plain-symbols')))
    await p.click('#more'); await p.locator('text=Turn ligatures on').click(); await p.evaluate(() => document.fonts.ready); await t.wait(200); assert.deepEqual(await shots(), joined)
  }],
  ['exponents are raised without taking other room', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['uno']; P.docs['main#body'] = `procedure Main is\n   N : Integer := 3;\n   A : Integer := 2 ** 10 + N;\n   B : Integer := N ** (N - 1) * 2;\n   C : Integer := 2 ** Integer'Max (N, 4) - 1;\nbegin\n   null;\nend Main;\n`; a.load(P, { kind: 'browser' }) }); await p.evaluate(() => document.fonts.ready); await t.wait(300)
    const look = () => p.evaluate(() => { const v = adaIde.app.editor.view, text = v.state.doc.toString(), lines = [...document.querySelectorAll('.cm-line')], ends = []; for (let n = 1; n <= v.state.doc.lines; n++) { const l = v.state.doc.line(n); ends.push(+((v.coordsAtPos(l.to, -1).right - v.coordsAtPos(l.from, 1).left) / v.defaultCharacterWidth - l.length).toFixed(1) + 0) } const y = e => e.getBoundingClientRect().top; return { text, ends, heights: lines.map(l => +l.getBoundingClientRect().height.toFixed(2)), exp: lines.map(l => [...l.querySelectorAll('.a-exp')].map(e => e.textContent).join('')).filter(Boolean), raised: getComputedStyle(document.querySelector('.a-exp')).top } })
    const a = await look(); assert.deepEqual(a.exp, ['10', '(N - 1)', "Integer'Max (N, 4)"]); assert.ok(a.ends.every(x => Math.abs(x) <= 0.1), a.ends.join()); assert.equal(new Set(a.heights).size, 1); assert.match(a.raised, /^-/); await t.shot('exponents')
    await p.click('#more'); await p.locator('text=Turn ligatures off').click(); const b = await look(); assert.equal(b.raised, 'auto'); assert.equal(b.text, a.text)
  }],
  ['a real Pico: connect once, then plugging in is enough', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await fakePico(p); await t.key('Control+u'); await t.wait(60); await t.built(); const body = () => p.locator('#panel-body').innerText()
    assert.match(await body(), /waiting for the board[^]*Hold BOOTSEL/); await t.shot('pico-wait'); await p.locator('text=Connect Pico').click(); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real); assert.match(await body(), /Written, running on the Pico/); await t.shot('pico-done')
    const [d] = await Promise.all([p.waitForEvent('download'), p.locator('text=Save UF2').click()]), u = fs.readFileSync(await d.path()), n = u.length / 512, image = Buffer.concat(Array.from({ length: n }, (_, i) => u.subarray(512 * i + 32, 512 * i + 288))), used = image.findLastIndex(b => b) + 1      // what follows only fills the page
    assert.ok(used > 1000); assert.deepEqual(Buffer.from(await t.app(n => [...fake.pico.flash.slice(0, n)], used)), image.subarray(0, used), 'the same bytes as in the UF2 file'); assert.ok(await t.app(() => fake.pico.rebooted && !adaIde.app.live.size)); await p.click('#tab-monitor'); assert.match(await body(), /Pico runs your program[^]*cannot read yet/)
    await t.key('Control+u'); await t.wait(60); await t.built(); assert.match(await body(), /waiting for the board/); await t.app(() => fake.plug()); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real); assert.equal(await t.app(() => fake.asked), 1, 'the dialog came once')
    await t.app(() => fake.plug()); await t.wait(100); assert.match(await body(), /in its bootloader again[^]*BOOTSEL was still held/); await t.app(() => fake.plug()); await t.wait(300); assert.equal(await t.app(() => fake.pico.log.length), 0, 'without Upload nothing is written')
    await t.app(() => { fake.pico = null }); await t.key('Control+u'); await t.wait(60); await t.built(); await t.cursor('main#body', '500', 0, 3); await p.keyboard.type('250'); await t.wait(300); await t.app(() => fake.plug()); await t.wait(200); assert.match(await body(), /Not uploaded[^]*has changed/); assert.equal(await t.app(() => fake.pico.log.length), 0, 'an old build is not written')
    await t.key('Control+u'); await t.wait(60); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real); assert.equal(await t.app(() => fake.asked), 1, 'one that is already there is used at once')
  }],
  ['a real Pico: what goes wrong is said, and can be tried again', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await fakePico(p, { none: true }); await t.key('Control+u'); await t.wait(60); await t.built(); const body = () => p.locator('#panel-body').innerText()
    await p.locator('text=Connect Pico').click(); await t.wait(100); assert.match(await body(), /No Pico chosen/); await t.app(() => fake.plug({ deny: true })); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.state === 'failed'); assert.match(await body(), /No access to the Pico[^]*UF2/); await t.shot('pico-access')
    await t.app(() => fake.plug({ unplugAt: 3 })); await p.waitForFunction(() => /stopped/.test(adaIde.app.builds.get('pico')?.step)); assert.match(await body(), /Hold BOOTSEL/); await t.app(() => { fake.pico = null }); await p.locator('text=Try again').click(); await t.wait(100); assert.match(await body(), /waiting for the board/)
    await t.app(() => fake.plug()); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real)
    await p.evaluate(() => Object.defineProperty(navigator, 'usb', { value: undefined, configurable: true })); await t.key('Control+u'); await t.wait(60); await t.built(); assert.match(await body(), /this browser cannot reach USB devices[^]*UF2/)
  }],
  ['a page without https says why USB is missing', {}, async (t, p) => {
    await p.goto(`http://insecure.test:${PORT}/`); await p.waitForFunction(() => window.adaIde); assert.equal(await t.app(() => isSecureContext), false)
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await t.key('Control+u'); await t.wait(60); await t.built()
    assert.match(await p.locator('#panel-body').innerText(), /USB needs a secure connection[^]*https:\/\/insecure\.test[^]*UF2/); await t.shot('insecure')
  }],
  ['a real Uno: the port is asked for once, and monitor and upload share it', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('climate_station'); P.targets = ['uno']; a.load(P, { kind: 'browser' }) }); await fakeSerial(p); const body = () => p.locator('#panel-body').innerText(), done = () => p.waitForFunction(() => adaIde.app.builds.get('uno')?.real && ports.uno.rate === 9600 && ports.uno.isOpen)
    await t.key('Control+u'); await t.wait(60); await t.built(); assert.match(await body(), /waiting for the board[^]*Plug in the Uno/); await p.locator('text=Connect Uno').click(); await done(); await p.waitForSelector('#log'); await p.click('#tab-build'); const [d] = await Promise.all([p.waitForEvent('download'), p.locator('text=Save HEX').click()])
    const image = Buffer.concat(fs.readFileSync(await d.path(), 'latin1').split('\r\n').filter(l => /^:..(....)00/.test(l)).map(l => Buffer.from(l.slice(9, -2), 'hex'))); assert.ok(image.length > 3000); assert.deepEqual(Buffer.from(await t.app(n => [...ports.uno.flash.slice(0, n)], image.length)), image, 'the same bytes as in the HEX file'); assert.equal(await t.app(() => ports.uno.runs), 2, 'once after the upload, once because opening the port resets it')
    await t.key('Control+u'); await t.wait(60); await p.waitForFunction(() => ports.uno.log.filter(c => c === 'Q').length === 2); await done(); assert.equal(await t.app(() => ports.asked), 1, 'the port is known now'); assert.equal(await t.app(() => adaIde.app.live.size), 0)
    await t.key('Control+Shift+m'); await p.locator('#log td button').last().click(); await t.wait(100); assert.equal(await t.sel(), 'Alarm_Raised')
    await t.app(() => ports.uno.say([...new TextEncoder().encode('Hello, 21 °C\r\n'), 0xff, 0xfe, 10], ports.event(0x4242, -5, 0), ports.event(1, 0x58))); await t.wait(200); assert.match(await body(), /Hello, 21 °C[^]*FF FE 0A[^]*Error\s*Event 16#4242#\s+-5[^]*BME280\.Ev_Wrong_Id\s+88/); await t.shot('monitor-mixed')
    await p.selectOption('#show-as', 'hex'); await t.app(() => ports.uno.say(ports.event(0x1000, 1))); await t.wait(200); assert.match(await body(), /02 10 00 00 00 00 01/); await p.selectOption('#show-as', 'events'); await p.selectOption('#rate-uno', '19200'); await p.waitForFunction(() => ports.uno.rate === 19200); await t.wait(50); assert.match(await body(), /19,200 baud/)
    await t.app(() => { for (let i = 0; i < 3; i++) setTimeout(() => ports.uno.noise(), 20 * i); setTimeout(() => ports.uno.say(ports.event(0x1000, 7)), 80) }); await t.wait(250); assert.match(await body(), /arrive damaged/); await t.app(() => ports.uno.unplug()); await t.wait(100); assert.match(await body(), /Unplugged/); await t.shot('monitor-gone'); await t.app(() => ports.plug(ports.uno)); await p.waitForFunction(() => ports.uno.isOpen); await t.wait(50); assert.match(await body(), /Reading at 19,200/)
    await p.locator('text=Disconnect Uno').click(); await t.wait(50); assert.equal(await t.app(() => ports.uno.isOpen), false); assert.match(await body(), /Not connected/); await p.locator('text=Connect Uno').click(); await p.waitForFunction(() => ports.uno.isOpen)
    await t.app(() => { const a = adaIde.app; a.load(a.sample('blink'), { kind: 'browser' }) }); await t.wait(100); assert.equal(await t.app(() => ports.uno.isOpen), false, 'another project gives the port back')
  }],
  ['a real Uno: what goes wrong is said, and can be tried again', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['uno']; a.load(P, { kind: 'browser' }) }); await fakeSerial(p, { pick: 'none' }); const body = () => p.locator('#panel-body').innerText(), failed = () => p.waitForFunction(() => adaIde.app.builds.get('uno')?.state === 'failed'), again = () => p.locator('button', { hasText: 'Try again' }).click()
    await t.key('Control+u'); await t.wait(60); await t.built(); await p.locator('text=Connect Uno').click(); await t.wait(100); assert.match(await body(), /No port chosen/); await t.app(() => { ports.pick = 'uno'; ports.uno.busy = 1 }); await p.locator('text=Connect Uno').click(); await failed(); assert.match(await body(), /could not be opened[^]*Another program/); await t.shot('uno-failed')
    await t.app(() => { ports.uno.trouble.chip = [0x1e, 0x98, 0x01] }); await again(); await p.waitForFunction(() => /not an Uno/.test(adaIde.app.builds.get('uno')?.step)); await t.app(() => { delete ports.uno.trouble.chip; ports.uno.trouble.unplugAt = ports.uno.log.length + 8 }); await again(); await p.waitForFunction(() => /broke off/.test(adaIde.app.builds.get('uno')?.step)); assert.equal(await t.app(() => ports.uno.flash[1]), 0xcf)
    await t.app(() => { delete ports.uno.trouble.unplugAt; ports.uno.isOpen = false; ports.uno.present = true }); await again(); await p.waitForFunction(() => adaIde.app.builds.get('uno')?.real); assert.equal(await t.app(() => adaIde.app.live.size), 0); assert.equal(await p.locator('#tab-build').getAttribute('aria-selected'), 'true', 'a program without events leaves the monitor alone')
    await p.evaluate(() => Object.defineProperty(navigator, 'serial', { value: undefined, configurable: true })); await t.key('Control+u'); await t.wait(60); await t.built(); assert.match(await body(), /cannot reach serial ports[^]*HEX/); await p.click('#tab-monitor'); assert.match(await body(), /cannot reach serial ports/)
  }],
  ['simulated readings are called that, next to real ones', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('climate_station'); P.targets = ['uno', 'esp32c3']; a.load(P, { kind: 'browser' }) }); await fakeSerial(p, { allowed: true }); await t.key('Control+u'); await p.locator('text=Connect ESP32-C3').click(); await p.locator('dialog button.primary').click()
    await p.waitForFunction(() => adaIde.app.builds.get('uno')?.real && adaIde.app.live.size === 1); await p.click('#tab-monitor'); await p.waitForFunction(() => /ESP32-C3 \(simulated\)/.test(document.querySelector('#log')?.innerText)); const log = await p.locator('#log').innerText(); assert.match(log, /Uno\s+Events/); assert.doesNotMatch(log, /Uno \(/); assert.match(await p.locator('#panel-body').innerText(), /ESP32-C3: simulated readings/); assert.equal(await t.app(() => ports.asked), 0, 'the only Arduino is used without asking'); await t.shot('monitor-both')
  }],
  ['the Pico is read through an adapter', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = a.sample('climate_station'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await fakeSerial(p, { pick: 'adapter' }); await t.key('Control+Shift+m'); const body = () => p.locator('#panel-body').innerText(); assert.match(await body(), /GP0 and GP1[^]*3\.3 V/); await t.shot('pico-adapter')
    await p.locator('text=Connect adapter').click(); await p.waitForFunction(() => ports.adapter.isOpen); assert.equal(await t.app(() => ports.adapter.rate), 115200); await t.app(() => ports.adapter.say(ports.event(0x1000, 2508).slice(3), ports.event(0x1000, 2509))); await p.waitForSelector('#log tbody tr:nth-child(2)'); assert.match(await body(), /00 00 09 CC[^]*Events\.Measured\s+2509/); await t.shot('pico-monitor')
    // Another program on the Pico: the adapter stays connected, the names are those of the new source
    const edit = (doc, ...pairs) => t.app(([doc, pairs]) => { const a = adaIde.app; let s = a.project.docs[doc]; for (const [x, y] of pairs) { if (!s.includes(x)) throw new Error(x); s = s.replace(x, y) } a.change('Edit', { ...a.project.docs, [doc]: s }) }, [doc, pairs]), upload = async () => { await t.key('Control+u'); await t.wait(60); await t.built(); await p.waitForFunction(() => adaIde.app.builds.get('pico')?.real); await t.wait(100) }
    await fakePico(p, { present: {} }); await edit('events#spec', ['16#1000#', '16#1009#'], ['16#1001#', '16#1000#'], ['16#1009#', '16#1001#']); await upload(); assert.equal(await t.app(() => ports.adapter.opens.length), 1, 'nothing is missed by opening it again')
    await t.app(() => ports.adapter.say(ports.event(0x1001, 2600))); await t.wait(200); await p.click('#tab-monitor'); assert.match(await body(), /Events\.Measured\s+2600/); assert.doesNotMatch(await body(), /Sensor_Lost/)
    await edit('board@pico#body', ['115_200', '57_600']); await t.app(() => fake.plug()); await upload(); assert.deepEqual(await t.app(() => [ports.adapter.isOpen, ports.adapter.rate]), [true, 57600]); await t.app(() => fake.plug()); await t.wait(100); await p.click('#tab-build'); assert.match(await body(), /in its bootloader again/)
  }],
  ['a page without https says why serial ports are missing', {}, async (t, p) => {
    await p.goto(`http://insecure.test:${PORT}/`); await p.waitForFunction(() => window.adaIde); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['uno']; a.load(P, { kind: 'browser' }) }); await t.key('Control+u'); await t.wait(60); await t.built()
    assert.match(await p.locator('#panel-body').innerText(), /serial ports need a secure connection[^]*https:\/\/insecure\.test[^]*HEX/); await p.click('#tab-monitor'); assert.match(await p.locator('#panel-body').innerText(), /opened with http/)
  }],
  ['shortcut sheet and about', {}, async (t, p) => { await t.key('Control+Shift+?'); await p.waitForSelector('.keys'); await t.shot('keys'); await t.key('Escape'); await p.click('#about'); await t.shot('about') }],
  ['dark', { colorScheme: 'dark' }, async (t, p) => { await p.click('#tree [data-key="p:board"]'); await t.wait(200); await t.shot('dark'); await t.key('Control+.'); await t.wait(150); await t.shot('dark-menu') }],
  ...[[400, 780], [700, 900]].map(([w, h]) => [`fits ${w} px`, { viewport: { width: w, height: h }, deviceScaleFactor: 2 }, async (t, p) => {
    const fits = async () => assert.ok(await p.evaluate(() => document.documentElement.scrollWidth <= innerWidth && document.body.scrollWidth <= innerWidth), 'no sideways scroll'); await fits(); await t.shot('w' + w)
    await p.click('#nav-toggle'); await t.wait(250); await t.shot(`w${w}-side`); await p.click('#tree [data-key="p:board"]'); await t.wait(300); await t.shot(`w${w}-board`); await fits(); await p.click('#check'); await t.wait(1200); await t.shot(`w${w}-build`); await fits(); await p.click('#targets'); await t.shot(`w${w}-targets`); await fits()
  }]),
  // ---- found in review ----
  ['a refactoring in a narrow window hits the name under the cursor', { viewport: { width: 860, height: 800 } }, async (t, p) => {
    await t.cursor('board@pico#body', 'Set_LED'); await t.key('F2'); await p.locator('#ask').fill('Set_Light'); await t.wait(400); await t.key('Enter'); await t.wait(250); assert.match(await t.app(() => adaIde.app.project.docs['board@uno#spec']), /Set_Light/); await t.clean()
    await t.cursor('climate#body', 'Average'); await t.key('F2'); assert.equal(await p.locator('#ask').inputValue(), 'Average')
  }],
  ['a broken unit neither blocks the others nor costs the draft', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Climate.Start (Healthy);'); await t.wait(200)
    await t.cursor('board@pico#body', 'end Set_LED;', 12); await t.key('Backspace'); await t.wait(400); assert.match(await p.locator('#st-problems').innerText(), /error/)
    await p.click('#tree [data-key="p:signals"]'); await t.wait(200); assert.match(await t.doc(), /signals/); await p.reload(); await p.waitForFunction(() => window.adaIde)
    assert.equal(await t.app(() => adaIde.app.project.docs['main#body'].split('Climate.Start').length), await t.app(() => adaIde.app.base['main#body'].split('Climate.Start').length + 1))
  }],
  ['typing just before a reload is kept', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Board.Setup; Board.Setup;'); await p.reload(); await p.waitForFunction(() => window.adaIde); assert.equal((await t.text()).split('Board.Setup;').length, 4)
  }],
  ['tab keeps the selection, quotes stay as typed', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 0, 12); const a = await t.text(); await t.key('Tab'); assert.equal(await t.text(), a)
    await t.cursor('main#body', 'Healthy : Boolean', 0); await t.key('End'); await t.key('Enter'); await p.keyboard.type(`Q : constant Character := '"';`); await t.key('Enter'); await p.keyboard.type(`R : constant Character := '(';`); await t.wait(300); assert.match(await t.text(), /Q\s+: constant Character := '"';\n/); assert.match(await t.text(), /'\(';\n/); await t.clean()
  }],
  ['enter after a complete word starts a new line', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('if Healthy then', { delay: 60 }); await t.wait(400); await t.key('Enter'); await p.keyboard.type('null;'); await t.wait(300); assert.match(await t.text(), /if Healthy then\n\s+null;\n\s+end if;/); await t.clean()
  }],
  ['a subprogram typed in full takes the place of its skeleton', {}, async (t, p) => {
    await t.cursor('main#body', 'Healthy : Boolean', 0); await t.key('End'); await t.key('Enter'); for (const l of ['procedure Foo is', 'begin', 'Board.Setup;', 'end Foo;']) { await p.keyboard.type(l); await t.wait(200); await t.key('Escape'); if (l !== 'end Foo;') await t.key('Enter') }
    await t.wait(300); await t.clean(); assert.equal((await t.text()).split('end Foo;').length, 2); assert.match(await t.text(), /procedure Foo is\n\s*begin\n\s+Board\.Setup;\n\s*end Foo;/)
  }],
  ['undo restores the text exactly, redo brings everything back', {}, async (t, p) => {
    const a = await t.text(); await t.cursor('main#body', 'Board.Setup;', 12); await t.app(() => { const v = adaIde.app.editor.view, at = adaIde.app.editor.pos; v.dispatch({ changes: { from: at, insert: ' null; Board.Setup; null;' }, selection: { anchor: at }, userEvent: 'input.paste' }) }); await t.wait(200); assert.notEqual(await t.text(), a); await t.key('Control+z'); await t.wait(200); assert.equal(await t.text(), a); assert.equal(await t.app(() => adaIde.app.changes().length), 0)
    await t.key('Enter'); await p.keyboard.type('null;'); await t.wait(700); await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('Flash'); await t.wait(300); await t.key('Enter'); await t.wait(200)
    for (let i = 0; i < 8 && await t.app(() => adaIde.app.changes().length); i++) { await t.key('Control+z'); await t.wait(120) } assert.equal(await t.text(), a)
    for (let i = 0; i < 8 && !/Flash/.test(await t.text()); i++) { await t.key('Control+y'); await t.wait(120) } assert.match(await t.text(), /Signals\.Flash/)
  }],
  ['commenting lines out and in again changes nothing', {}, async (t, p) => {
    await t.app(() => adaIde.app.open('climate#body')); const a = await t.text(); await t.app(() => { const e = adaIde.app.editor, i = e.text.indexOf('Sensor.Initialize'), j = e.text.indexOf('Sensor.Ok;', i) + 10; e.select(i, j) }); await t.key('Control+/'); await t.key('ArrowUp'); await t.key('ArrowUp'); await t.key('ArrowUp'); await t.wait(200)
    await t.app(() => { const e = adaIde.app.editor, i = e.text.indexOf('Sensor.Initialize'), j = e.text.indexOf('Sensor.Ok;', i) + 10; e.select(i, j) }); await t.key('Control+/'); await t.wait(300); assert.equal(words(await t.text()), words(a)); await t.clean()
  }],
  ['crate sources cannot be edited', {}, async (t, p) => {
    await t.cursor('board@uno#spec', 'Machine.Blocking.Delays', 18); await t.key('F12'); await t.wait(150); const a = await t.text(); await t.key('Enter'); await p.keyboard.type('x'); await t.key('Tab'); assert.equal(await t.text(), a)
  }],
  ['another project starts clean, also during an upload', {}, async (t, p) => {
    await fakeSerial(p); await t.key('Control+u'); await t.wait(60); await t.built(); await p.locator('text=Connect Uno').click(); await t.wait(100)
    await t.key('Control+r'); assert.match(await t.toast(), /being written/)
    await p.click('#project'); await p.locator('text=New project').click(); await p.locator('dialog button.primary').click(); await t.wait(3500); assert.equal(await t.app(() => adaIde.app.live.size + adaIde.app.builds.size), 0); assert.deepEqual(await t.app(() => [ports.uno.isOpen, ports.uno.log.at(-1)]), [false, 'Q'], 'the board gets its whole program, and nobody reads it')
  }],
  ['targets and crates count as changes', {}, async (t, p) => {
    const repo = new Repo(await filesOf(t, 'climate_station')); await fakeHost(p, { 'me/station': repo }); await openRepo(t, p)
    await p.click('#targets'); await p.click('#target-uno'); await t.key('Escape'); await t.wait(100); assert.match(await p.locator('#st-storage').innerText(), /targets changed/); await t.key('Control+s'); assert.match(await p.locator('dialog').innerText(), /Project settings\s+targets: pico/); await p.locator('#git-token').fill('secret-1'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); await t.wait(100); assert.match(repo.files()['alire.toml'], /# targets = \["pico"\]/); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
    await p.click('#targets'); await p.click('#target-uno'); await t.key('Escape'); await p.click('#about'); await p.locator('text=Reset the click dummy').click(); await t.wait(100); assert.match(await p.locator('dialog').innerText(), /Leave this project/)
  }],
  ['a target added after a refactoring does not block undo', {}, async (t, p) => {
    await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('Flash'); await t.wait(300); await t.key('Enter'); await t.wait(150); await p.click('#targets'); await p.click('#target-esp32c3'); await t.key('Escape'); await p.click('#editor'); await t.key('Control+z'); await t.wait(200)
    assert.match(await t.text(), /Signals\.Blink/); assert.ok(await t.app(() => !!adaIde.app.project.docs['board@esp32c3#spec'])); await t.clean()
  }],
  ['the keyboard keeps its place', {}, async (t, p) => {
    const active = () => p.evaluate(() => { const a = document.activeElement; return a.id || a.dataset.key || (a.classList.contains('cm-content') ? 'source' : a.tagName + ':' + a.textContent) })
    await p.click('#st-problems'); await p.click('#tab-build'); assert.equal(await active(), 'tab-build'); await p.locator('#panel-toggle').focus(); await t.key('Enter'); assert.equal(await active(), 'source')
    await p.click('#runtime'); await p.locator('.pop').waitFor(); await p.evaluate(() => document.activeElement.blur()); await t.key('Escape'); assert.equal(await p.locator('.pop').count(), 0)
    await p.click('#runtime'); await p.click('#runtime'); assert.equal(await p.locator('.pop').count(), 0); await p.click('#more'); await p.click('#more'); assert.equal(await p.locator('.menu').count(), 0)
    await p.locator('#tree [data-key="p:climate"]').focus(); await t.key('F2'); await p.locator('#ask').waitFor(); await t.key('Escape'); await t.wait(80); assert.equal(await active(), 'p:climate')
    await t.key('F6'); assert.match(await t.toast(), /not available for Climate/); await t.key('ArrowRight'); await t.wait(80); await p.locator('#tree .row', { hasText: 'Measure' }).first().focus(); await t.key('Shift+F12'); await t.wait(150); assert.match(await p.locator('#panel-body').innerText(), /Measure/)
    await fakeGitHub(p); await p.click('#add-crate'); await adding(p, 'littlefs').focus(); await t.key('Enter'); await t.wait(80); assert.notEqual(await p.evaluate(() => document.activeElement.tagName), 'BODY')
  }],
  ['the package list as a drawer', { viewport: { width: 700, height: 900 } }, async (t, p) => {
    await t.key('Alt+1'); await t.wait(250); assert.ok(await p.evaluate(() => !!document.activeElement.closest('#tree'))); assert.equal(await p.getAttribute('#nav-toggle', 'aria-expanded'), 'true'); await t.key('Escape'); assert.equal(await p.getAttribute('#nav-toggle', 'aria-expanded'), 'false')
  }],
  ['all targets fit the header at every width', {}, async (t, p) => {
    await t.app(() => adaIde.app.setTargets(['pico', 'uno', 'esp32c3'])); for (const w of [1280, 1000, 820, 760, 700, 610, 560, 400]) { await p.setViewportSize({ width: w, height: 800 }); await t.wait(80); assert.ok(await p.evaluate(() => [...document.querySelectorAll('#bar > button')].every(b => b.getBoundingClientRect().right <= innerWidth + 1)), `at ${w}`); if (w === 700) await t.shot('w700-all') }
    await p.setViewportSize({ width: 400, height: 780 }); await p.click('#st-problems'); await t.wait(100); await t.shot('w400-problems')
  }],
  ['a draft with a board that is gone still opens', {}, async (t, p) => {
    await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(700)
    await p.addInitScript(() => { const k = 'ada-web-ide/1', s = JSON.parse(localStorage.getItem(k)); if (s && !s.project.targets.includes('nucleo')) { s.project.targets.push('nucleo'); s.settings.targets.push('nucleo'); s.project.docs['board@nucleo#spec'] = 'package Board is\nend Board;\n'; localStorage.setItem(k, JSON.stringify(s)) } })
    await p.reload(); await p.waitForFunction(() => window.adaIde); assert.deepEqual(await t.app(() => adaIde.app.project.targets), ['pico', 'uno']); assert.match(await t.app(() => adaIde.app.project.docs['climate.alarm#spec']), /30\.0/); await t.clean()
  }],
  ['Check compiles for real, and the image can be saved', {}, async (t, p) => {
    await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Raspberry Pi Pico\s+Compiled\s+Save UF2[^]*Arduino Uno R3\s+Compiled\s+Save HEX/); await t.shot('compiled'); assert.deepEqual(await t.app(() => adaIde.app.allProblems()), [])
    for (const [type, name, start] of [['UF2', 'climate_station.uf2', /^UF2\n/], ['HEX', 'climate_station.hex', /^:10/]]) { const [d] = await Promise.all([p.waitForEvent('download'), p.locator(`text=Save ${type}`).click()]); assert.equal(d.suggestedFilename(), name); assert.match(fs.readFileSync(await d.path(), 'latin1'), start); assert.match(await t.toast(), type === 'UF2' ? /RPI-RP2/ : /avrdude.*climate_station\.hex/) }
    await t.key('Control+u'); await t.wait(60); await t.built(); await fakeSerial(p); await p.locator('text=Connect Uno').click(); await p.waitForFunction(() => adaIde.app.builds.get('uno')?.real); assert.equal(await t.app(() => adaIde.app.live.size), 0); await p.click('#tab-build'); assert.match(await p.locator('#panel-body').innerText(), /Written, running on the Uno/)
  }],
  ['a message of the compiler appears at its place and goes with the next edit', {}, async (t, p) => {
    await t.cursor('main#body', 'Healthy : Boolean;', 0, 18); await p.keyboard.type('Healthy : Boolean := 3;'); await t.wait(400); await t.clean(); await t.key('Control+r'); await t.wait(60); await t.built()
    assert.match(await p.locator('#panel-body').innerText(), /Pico\s+1 error[^]*Uno R3\s+1 error/); await t.cursor('climate#spec', 'package'); await p.locator('.does >> text=Show').first().click(); await t.wait(150); assert.equal(await t.doc(), 'main#body'); assert.match(await p.locator('#panel-body').innerText(), /Expected type "Standard\.Boolean"[^(]*Main/); await t.shot('compiler-error')
    const at = () => t.app(() => { const [e] = adaIde.app.errors(), x = adaIde.app.editor.text; return x.slice(e.from, e.to) }); assert.equal(await at(), '3'); assert.match(await p.locator('#st-problems').innerText(), /1 error/); assert.equal(await p.locator('.cm-content .cm-lintRange-error, .cm-content [class*=err]').count() > 0, true)
    await p.setViewportSize({ width: 760, height: 800 }); await t.wait(300); assert.equal(await at(), '3', 'it moves with the layout')
    await t.cursor('main#body', ':= 3', 3, 1); await p.keyboard.type('True'); await t.wait(400); await t.clean(); await t.key('Control+r'); await t.wait(60); await t.built(); await t.clean()
  }],
  ['an edit during a build keeps its messages away, a second Check replaces the first', {}, async (t, p) => {
    await t.cursor('main#body', 'Healthy : Boolean;', 0, 18); await p.keyboard.type('Healthy : Boolean := 3;'); await t.wait(400); await t.key('Control+r'); await t.wait(30); await t.cursor('main#body', ':= 3', 3, 1); await p.keyboard.type('True'); await t.built(); await t.wait(300); await t.clean()
    await p.locator('text=Show').first().click().catch(() => {}); await p.click('#tab-build'); assert.match(await p.locator('#panel-body').innerText(), /changed since this build/)
    await t.key('Control+r'); await t.wait(20); await t.key('Control+r'); await t.wait(20); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Pico\s+Compiled[^]*Uno R3\s+Compiled/)
  }],
  ['without its download the compiler says so, and tries again', { quiet: /ERR_FAILED|could not|Failed to fetch/ }, async (t, p) => {
    await p.route('**/compiler/*', r => r.abort()); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /could not be loaded/); await t.shot('no-compiler')
    await p.unroute('**/compiler/*'); await p.locator('text=Try again').first().click(); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Pico\s+Compiled[^]*Uno R3\s+Compiled/)
  }],
  ['Upload is still an upload after the download was repeated', { quiet: /ERR_FAILED|could not|Failed to fetch/ }, async (t, p) => {
    await p.route('**/compiler/*.gz', r => r.abort()); await t.key('Control+u'); await t.wait(60); await t.built(); await p.unroute('**/compiler/*.gz'); await p.locator('text=Try again').first().click(); await t.wait(60); await t.built(); assert.equal(await p.locator('text=/^Connect (Pico|Uno)/').count(), 2)
  }],
  ['workers that do not load are no dead end', { quiet: /ERR_FAILED|did not load|Failed to load/ }, async (t, p) => {
    await p.route('**/worker.js', r => r.abort()); await p.route('**/*.pack.gz', async r => { await new Promise(ok => setTimeout(ok, 2500)); await r.continue() }); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /could not be loaded/)
    await p.unroute('**/worker.js'); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Pico\s+Compiled[^]*Uno R3\s+Compiled/)
  }],
  ['what cannot work says why, and the compiler overrules the analysis', {}, async (t, p) => {
    const put = async docs => { await t.app(docs => { const a = adaIde.app; a.load(a.sample('blink'), { kind: 'browser' }); a.setTargets(['uno']); const P = { ...a.project, docs: { ...a.project.docs, ...docs } }; for (const d in P.docs) if (P.docs[d] === null) delete P.docs[d]; a.load(P, { kind: 'browser' }) }, docs); await t.key('Control+r'); await t.wait(60); await t.built(); return p.locator('#panel-body').innerText() }
    assert.match(await put({ 'main#body': `with Board;\nprocedure Main is\n   type B is mod 256;\n   type A is array (1 .. 4000) of B with Volatile_Components;\n   X : A;\nbegin\n   Board.Setup;\n   for I in X'Range loop X (I) := 1; end loop;\nend Main;\n` }), /Too large\s+The start procedure needs 4,00\d bytes of stack/); await t.shot('too-large')
    assert.match(await put({ 'main#body': 'procedure Main is\n   type I is interface;\n   type A is new I with null record;\n   X : A;\nbegin\n   null;\nend Main;\n' }), /1 error/); await p.locator('.does >> text=Show').click(); assert.match(await p.locator('#panel-body').innerText(), /fault of the compiler/)
    assert.match(await put({ 'main#body': null }), /No procedure to start with/); await p.locator('text=Add Main').first().click(); await t.wait(200); assert.equal(await t.doc(), 'main#body')
    assert.match(await put({ 'data#spec': 'package Data is\n   type B is mod 256;\nend Data;\n', 'main#body': 'with Data;\nprocedure Main is\n   X : Data.B := 1 with Volatile;\nbegin\n   X := Data."+" (X, 1);\nend Main;\n' }), /Compiled/); await t.clean()
    // A wrong finding of the analysis, made up here, goes once the compiler accepts the program, and comes back with the next change.
    await t.app(() => { const a = adaIde.app; a.an.problems.set('main#body', [{ severity: 'error', msg: 'made up', code: 'undefined', from: 0, to: 4, doc: 'main#body', targets: ['uno'] }]); a.stale = true }); assert.equal(await t.app(() => adaIde.app.errors().length), 1)
    await t.app(() => { adaIde.app.editor.layout = () => {}; adaIde.app.dirty = false }); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /Compiled/); await t.clean()
  }],
  ['one real error brings no false ones back', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = { ...a.sample('blink'), targets: ['uno'] }; P.docs = { ...P.docs, 'main#body': 'with Board;\nprocedure Main is\n   X : Integer := "a";\nbegin\n   Board.Setup;\nend Main;\n', 'data#spec': 'package Data is\n   Y : Integer := 1;\nend Data;\n' }; a.load(P, { kind: 'browser' })
      a.an.problems.set('data#spec', [{ severity: 'error', msg: 'made up', code: 'undefined', from: 0, to: 4, doc: 'data#spec', targets: ['uno'] }]); a.editor.layout = () => {}; a.dirty = false })
    await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await p.locator('#panel-body').innerText(), /\b1 error\b/); assert.equal(await t.app(() => adaIde.app.errors().length), 1)
  }],
  ['Show copes with a package that is gone', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app, P = { ...a.project, docs: { ...a.project.docs, 'extra#spec': 'package Extra is\n   X : Integer := True;\nend Extra;\n' } }; a.load(P, { kind: 'browser' }) }); await t.key('Control+r'); await t.wait(60); await t.built(); await t.app(() => adaIde.app.deletePackage('extra')); await t.wait(100); await p.click('#tab-build'); await p.locator('.does >> text=Show').first().click(); assert.match(await t.toast(), /changed since/); assert.equal(await t.doc(), 'main#body')
  }],
  ['what has no compiler yet is called simulated', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app; a.load(a.sample('two_tasks'), { kind: 'browser' }) }); await t.key('Control+r'); await t.wait(60); await t.built(); const b = await p.locator('#panel-body').innerText(); assert.match(b, /Pico\s+Compiled\s+Save UF2[^]*light_tasking_rp2040/); assert.match(b, /ESP32-C3 DevKit\s+Simulated\s+The compiler in the browser does not cover ESP32-C3/); assert.equal(await p.locator('text=/^Save (UF2|HEX)/').count(), 1); await t.shot('simulated')
  }],
  ['the way to the privacy statement is on the page', {}, async (t, p) => {
    for (const w of [1280, 400]) { await p.setViewportSize({ width: w, height: 800 }); await t.wait(80); const b = await p.locator('#privacy').boundingBox(); assert.ok(b && b.x >= 0 && b.x + b.width <= w, `visible at ${w}`) } assert.match(await p.getAttribute('#privacy', 'href'), /^https:\/\/docs\.github\.com\/.*github-general-privacy-statement$/); await t.shot('w400')
  }],
  ['about names the licences and every text is there', {}, async (t, p) => {
    await p.click('#about'); const l = await p.locator('dialog a').evaluateAll(a => a.map(x => x.href)); assert.equal(l.length, 11); for (const u of l.filter(u => u.startsWith('http://localhost'))) assert.equal((await p.request.get(u)).status(), 200, u); await t.shot('about')
  }],
  ['the logo leads to the organisation', {}, async (t, p) => {
    const url = 'https://github.com/Ada-Machine-Org', to = async sel => { const [n] = await Promise.all([p.context().waitForEvent('page'), p.click(sel)]); const u = await n.evaluate(() => location.href).catch(() => ''); await n.close(); return u }
    await p.context().route(url, r => r.fulfill({ contentType: 'text/html', body: 'organisation' }))
    assert.equal(await to('#bar > .logo'), url); await p.click('#about'); assert.equal(await to('dialog .logo'), url); assert.ok(await t.app(() => adaIde.app.doc))
  }],
  ['fonts come with the page', {}, async (t, p) => { assert.ok(await p.evaluate(() => document.fonts.ready.then(() => document.fonts.check('14px "Fira Code"')))); assert.deepEqual(await p.evaluate(() => performance.getEntriesByType('resource').map(r => r.name).filter(n => !n.startsWith(location.origin))), []) }],
  // ---- found in the second review ----
  ...[0, 250].map(pause => [`whole constructs typed line by line, pausing ${pause} ms before Enter`, {}, async (t, p) => {
    const type = async (needle, lines, doc = 'main#body') => { await t.cursor(doc, needle); await t.key('End'); const a = await t.text(); for (const l of ['', ...lines]) { if (l) await p.keyboard.type(l, { delay: 25 }); await t.wait(pause); if (l !== lines.at(-1)) await t.key('Enter') } await t.key('Escape'); await t.wait(350); await t.clean(); const b = await t.text(), i = a.indexOf('\n', a.indexOf(needle)); assert.equal(words(b), words(a.slice(0, i) + ' ' + lines.join(' ') + a.slice(i)), lines[0]) }
    await type('Healthy : Boolean;', ['procedure Foo (A : Integer; B : Boolean) is', 'begin', 'null;', 'end Foo;'])
    await type('Healthy : Boolean;', ['procedure Outer is', 'procedure Inner is', 'begin', 'null;', 'end Inner;', 'begin', 'Inner;', 'end Outer;'])
    await type('Healthy : Boolean;', ['procedure Bar is', 'begin', 'null;', 'end;'])
    await type('Healthy : Boolean;', ['type Point is', 'record', 'X : Integer;', 'end record;'])
    await type('Board.Setup;', ['Rounds : loop', 'exit Rounds;', 'end loop Rounds;'])
    await type('Board.Setup;', ['case Healthy is', 'when True =>', 'null;', 'when False =>', 'null;', 'end case;'])
    await type('end Average;', ['function Twice (V : Integer) return Integer is', '(V * 2);'], 'climate#body')
  }]),
  ['long undo and redo, also across blank lines', {}, async (t, p) => {
    const a = await t.text(); await t.cursor('main#body', 'Healthy : Boolean;', 18); await t.key('Enter'); for (const l of ['X : Integer;', '', 'procedure Foo is', 'begin', 'null;', 'end Foo;']) { await p.keyboard.type(l, { delay: 30 }); if (l !== 'end Foo;') await t.key('Enter') } await t.wait(700); const b = await t.text(); await t.clean()
    let n = 0; for (; n < 20 && await t.app(() => adaIde.app.hasUndo); n++) { await t.key('Control+z'); await t.wait(80) } assert.equal(await t.text(), a); for (; n > 0; n--) { await t.key('Control+y'); await t.wait(80) } assert.equal(await t.text(), b)
  }],
  ['undo across a resize and across a rename', {}, async (t, p) => {
    const a = await t.text(), rename = async () => { await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('Flash'); await t.wait(300); await t.key('Enter'); await t.wait(200) }
    await rename(); await p.setViewportSize({ width: 700, height: 800 }); await t.wait(200); await t.cursor('main#body', 'Board.Setup;', 0, 12); await t.key('Delete'); await t.wait(200); await p.setViewportSize({ width: 1280, height: 800 }); await t.wait(200); await t.key('Control+z'); await t.wait(200); await t.key('Control+z'); await t.wait(200); assert.equal(await t.text(), a)
    await t.cursor('main#body', 'Board.Setup;', 12); await t.app(() => { const v = adaIde.app.editor.view, at = adaIde.app.editor.pos; v.dispatch({ changes: { from: at, insert: ' null; Board.Setup; null;' }, selection: { anchor: at }, userEvent: 'input.paste' }) }); await t.wait(200); await rename(); await t.key('Control+z'); await t.wait(200); await t.key('Control+z'); await t.wait(200); assert.equal(await t.text(), a); assert.equal(await t.app(() => adaIde.app.changes().length), 0)
  }],
  ['tab completes, an empty comment line ends the comment', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;', 12); await t.key('Enter'); await p.keyboard.type('Signals.Bli'); await p.waitForSelector('.cm-tooltip-autocomplete'); await t.wait(120); await t.key('Tab'); await p.keyboard.type(' (2);'); await t.wait(200); assert.match(await t.text(), /Signals\.Blink \(2\);/)
    await t.key('Enter'); await p.keyboard.type('--  hello'); await t.key('Enter'); await t.key('Enter'); await p.keyboard.type('null;'); await t.wait(300); assert.match(await t.text(), /--  hello\n\s+null;/); await t.clean()
  }],
  ['a slash that needs Shift still comments', {}, async (t, p) => {
    await t.cursor('main#body', 'Board.Setup;'); await t.app(() => adaIde.app.editor.view.contentDOM.dispatchEvent(new KeyboardEvent('keydown', { key: '/', code: 'Digit7', ctrlKey: true, shiftKey: true, bubbles: true, cancelable: true }))); assert.match(await t.text(), /-- Board\.Setup;/); assert.equal(await p.locator('dialog').count(), 0)
  }],
  ['events in Board, derived files, messages above dialogs', {}, async (t, p) => {
    await t.app(() => { adaIde.app.load(adaIde.app.sample('spike1_pico'), { kind: 'browser' }); adaIde.app.project.profile = 'embedded'; adaIde.app.refresh() }); await t.key('Control+u'); await p.locator('text=Connect Pico').click(); await p.locator('dialog button.primary').click(); await p.waitForSelector('#log tbody tr', { timeout: 8000 }); await p.locator('#log td button').first().click(); await t.wait(150); assert.match(await t.doc(), /^board@pico/)
    await p.click('#project'); await p.locator('text=Derived files').click(); await p.waitForSelector('dialog .file .pre'); assert.ok(await p.evaluate(() => [...document.querySelectorAll('dialog .pre')].every(e => e.clientHeight >= Math.min(200, e.scrollHeight)))); await t.shot('derived'); await t.key('Escape')
    await fakeGitHub(p); await p.click('#add-crate'); await adding(p, 'littlefs').click(); await adding(p, 'littlefs', 'Added').waitFor(); assert.ok(await p.evaluate(() => document.getElementById('toast').matches(':popover-open')), 'in the top layer'); await t.shot('toast')
  }],
  ['costs of subprograms on hover, by keyboard and as a list', {}, async (t, p) => {
    const shown = async (doc, needle, off) => { await t.cursor(doc, needle, off); await t.key('Control+i'); await p.waitForSelector('.about-name'); const s = await p.locator('.about-name').innerText(); return s }, close = async () => { await t.key('Escape'); assert.equal(await p.locator('.about-name').count(), 0); assert.ok(await p.evaluate(() => adaIde.app.editor.view.hasFocus)) }
    assert.doesNotMatch(await shown('main#body', 'Climate.Start', 9), /stack/); await close()
    await t.key('Control+r'); await t.built(); await p.waitForFunction(() => adaIde.app.costs.size === 2)
    const s = await shown('main#body', 'Climate.Start', 9); assert.match(s, /procedure Start/); assert.match(s, /Pico: stack \d+ bytes, with calls (at least )?[\d,]+.*; \d+ instructions, [\d,]+ bytes/); assert.match(s, /Uno: stack \d+ bytes, with calls [\d,]+.*; \d+ instructions, [\d,]+ bytes/); await t.shot('costs-keyboard'); await close()
    assert.match(await shown('climate#body', 'function Average', 10), /Pico: inlined into (Climate\.Measure|Main)/); await close()
    const at = await t.app(() => { const e = adaIde.app.editor, i = e.text.indexOf('procedure Start') + 12; e.select(i); return e.view.coordsAtPos(i) }); await p.mouse.move(at.left + 2, at.top + 6); await p.waitForSelector('.cm-tooltip .costs'); assert.match(await p.locator('.cm-tooltip .costs').innerText(), /Pico: stack/); await t.shot('costs-hover'); await p.mouse.move(5, 5)
    await t.key('Control+Shift+p'); await p.keyboard.type('costs'); await t.key('Enter'); await p.waitForSelector('#costs'); const rows = () => p.locator('#costs tbody tr').allInnerTexts(); assert.match((await rows())[0], /^Main\t/); await t.shot('costs-list')
    const deep = await p.locator('#costs tbody tr td:nth-child(3).n').allInnerTexts(), n = deep.map(x => x === 'no upper limit' ? 1e9 : +x.replace(/\D/g, '')); assert.ok(n.length >= 3, deep.join()); assert.deepEqual(n, [...n].sort((a, b) => b - a))
    await p.locator('#panel .seg button', { hasText: 'Uno' }).click(); assert.match(await p.locator('#panel-body').innerText(), /The Uno has [\d,]+ bytes for the stack/); await p.locator('#costs button', { hasText: /^Climate\.Start$/ }).click(); assert.equal(await t.doc(), 'climate#body'); assert.equal(await t.sel(), 'Start')
    // An edit makes the figures old, a build makes new ones
    await t.cursor('climate#body', 'Primed := False;', 16); await t.key('Enter'); await p.keyboard.type('Primed := False;'); await t.wait(300); assert.match(await shown('climate#body', 'procedure Start', 11), /Pico: stack[^]*Out of date/); await t.shot('costs-old'); await close(); assert.match(await p.locator('#panel-body').innerText(), /Out of date/)
    await t.key('Control+r'); await t.built(); await p.waitForFunction(() => [...adaIde.app.costs.values()].every(c => !c.old)); assert.doesNotMatch(await shown('climate#body', 'procedure Start', 11), /Out of date/); await close()
  }],
  ['no costs for simulated builds, reasons for missing limits', {}, async (t, p) => {
    await t.app(() => { const a = adaIde.app; a.load(a.sample('blink'), { kind: 'browser' }); a.setTargets(['uno', 'esp32c3']); a.project.docs['main#body'] = 'with Board;\nprocedure Main is\n   function Down (N : Natural) return Natural is\n   begin\n      return (if N = 0 then 0 else Down (N / 2) + Down (N - 1));\n   end Down;\n   K : Natural := 9 with Volatile;\nbegin\n   Board.Setup;\n   K := Down (K);\nend Main;\n'; a.states.clear(); a.doc = null; a.dirty = true; a.open('main#body') })
    await p.locator('#panel-toggle').click().catch(() => {}); await t.key('Control+r'); await t.built(); await p.waitForFunction(() => adaIde.app.costs.size === 1); await t.cursor('main#body', 'Down', 1); await t.key('Control+i'); const s = await p.locator('.about-name').innerText(); assert.match(s, /Uno: .*no upper limit \(recursion in Main\.Down\)/); assert.match(s, /ESP32-C3: costs are not available for RISC-V yet/); await t.shot('costs-recursion'); await t.key('Escape')
    const costs = async () => { await t.key('Control+Shift+p'); await p.keyboard.type('costs'); await t.key('Enter'); return p.locator('#panel-body').innerText() }; assert.match(await costs(), /not available for the ESP32-C3 yet[^]*The Uno has/); await t.shot('costs-esp')
    await t.app(() => adaIde.app.setTargets(['esp32c3'])); await t.key('Control+r'); await t.wait(60); await t.built(); assert.equal(await t.app(() => adaIde.app.builds.get('esp32c3').sim), false); const only = await costs(); assert.match(only, /not available for the ESP32-C3 yet/); assert.doesNotMatch(only, /Press Check|simulated/)
    await t.app(() => { const a = adaIde.app; a.setTargets(['pico']); a.project.profile = 'embedded'; a.refresh() }); await t.key('Control+r'); await t.wait(60); await t.built(); assert.match(await costs(), /none for simulated builds/); await p.click('#about'); assert.match(await p.locator('dialog').innerText(), /not for the ESP32-C3 yet/)
  }],
  ['derived files: read, copy, download one or all', { permissions: ['clipboard-read', 'clipboard-write'] }, async (t, p) => {
    await p.click('#project'); await p.locator('text=Derived files').click(); await p.waitForSelector('dialog .file .pre'); const names = await p.locator('dialog summary b').allInnerTexts()
    for (const n of ['alire.toml', 'ada-machine.sh', 'boards/pico/alire.toml', 'boards/uno/alire.toml']) assert.ok(names.includes(n), n)
    await p.locator('button[aria-label="Copy alire.toml"]').click(); await t.wait(200); assert.match(await p.evaluate(() => navigator.clipboard.readText()), /^#|^name = /); await t.shot('derived-files')
    await p.locator('summary', { hasText: 'boards/pico/alire.toml' }).focus(); await t.key('Enter'); await t.wait(100); const [one] = await Promise.all([p.waitForEvent('download'), p.locator('button[aria-label="Download boards/pico/alire.toml"]').click()]); assert.equal(one.suggestedFilename(), 'alire.toml')
    const [all] = await Promise.all([p.waitForEvent('download'), p.locator('dialog button.primary').click()]); assert.match(all.suggestedFilename(), /\.zip$/); await t.clean()
  }],
  ['CI template: the file of a project in another folder is replaced or removed only after a question', {}, async (t, p) => {
    const GH = '.github/workflows/ada-machine.yml', under = async (name, folder, ci) => { const { [GH]: top, ...files } = await t.app(async ([name, folder, ci]) => { const { Storage } = await import('/src/storage/storage.js'), { ciFile } = await import('/src/platform/delivery.js'), files = {}, P = { ...adaIde.app.sample(name), folder }; if (ci) { const c = await ciFile(P, 'github'); P.ci = { [c.path]: c.text } } await new Storage({ list: async () => ({ paths: [] }), read: async () => ({ files: {}, unreadable: [] }), write: async l => { for (const f of l) files[f.path] = f.text; return {} } }, folder).commit(P, null, null); return files }, [name, folder, ci]); return { ...files, ...(top && { [GH]: top }) } }
    const repo = new Repo({ ...await under('blink', 'a', true), ...await under('climate_station', 'b', false) }), was = repo.files()[GH]; assert.match(was, /sh a\//); (await fakeHost(p, { 'me/two': repo })).tokens['secret-1'].workflows = true; await openRepo(t, p, 'https://github.com/me/two/tree/main/b'); assert.equal(await p.locator('#project-name').innerText(), 'Climate_Station')
    const add = async () => { await p.click('#project'); await p.locator('text=Add CI template').click(); assert.match(await p.locator('.card', { hasText: 'GitHub' }).innerText(), /Already here for the project in the folder a\./); await p.locator('dialog button.primary').click(); await p.locator('dialog', { hasText: 'CI of another project' }).waitFor() }
    await add(); await t.shot('ci-other'); assert.match(await p.locator('dialog').innerText(), /builds the project in the folder a[^]*not built by CI any more/); await p.locator('text=Leave it').click(); await t.wait(100); assert.equal(await t.app(() => adaIde.app.changeText()), '')
    await p.click('#project'); await p.locator('[role=menuitem]', { hasText: 'Derived files' }).click(); assert.match(await p.locator('dialog .file', { hasText: GH }).locator('summary').innerText(), /builds the project in the folder a, not this one/); await p.locator('.file', { hasText: GH }).locator('summary').click(); await p.locator('text=Remove from project').click(); await p.locator('dialog', { hasText: 'CI of another project' }).locator('text=Leave it').click(); await t.key('Escape'); await t.wait(100); assert.equal(await t.app(() => adaIde.app.changeText()), '')
    await add(); await p.locator('dialog button', { hasText: 'Replace' }).click(); await t.wait(100); assert.equal(await t.app(() => adaIde.app.changeText()), 'CI'); await t.key('Control+s'); await p.locator('#git-token').fill('secret-1'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(await t.toast(), /CI committed to main/); assert.match(repo.files()[GH], /sh b\/ada-machine\.sh pico/); assert.doesNotMatch(repo.files()[GH], /sh a\//)
  }],
  ['CI template: add, follow the targets, leave hand edits alone, remove', {}, async (t, p) => {
    const ci = () => t.app(() => adaIde.app.project.ci), open = async () => { await p.click('#project'); await p.locator('[role=menuitem]', { hasText: 'Derived files' }).click(); await p.waitForSelector('dialog .file .pre') }
    await p.click('#project'); await p.locator('text=Add CI template').click(); await p.waitForSelector('dialog .card'); assert.match(await p.locator('dialog').innerText(), /names of commit authors, which are personal data/); await t.shot('ci'); await p.locator('.card', { hasText: 'GitLab' }).locator('input').check(); await p.locator('dialog button.primary').click(); await p.waitForSelector('dialog', { state: 'detached' })
    assert.deepEqual(Object.keys(await ci()), ['.gitlab-ci.yml']); await open(); const file = p.locator('details', { has: p.locator('summary b', { hasText: '.gitlab-ci.yml' }) }); assert.match(await file.locator('.pre').textContent(), /^uno:/m); await t.key('Escape')
    await t.app(() => { adaIde.app.project.targets = ['pico']; adaIde.app.refresh() }); await open(); assert.doesNotMatch(await file.locator('.pre').textContent(), /^uno:/m); await t.key('Escape')
    await t.app(() => { const c = adaIde.app.project.ci; c['.gitlab-ci.yml'] = c['.gitlab-ci.yml'].replace('pico:', 'my_pico:'); adaIde.app.save() }); await t.wait(700); await p.reload(); await p.waitForFunction(() => window.adaIde); await t.wait(300)
    await open(); assert.match(await file.locator('summary').innerText(), /edited by hand/); assert.match(await file.locator('.pre').textContent(), /^my_pico:/m); await file.locator('summary').click(); await file.scrollIntoViewIfNeeded(); await t.shot('ci-edited')
    await p.locator('button[aria-label="Remove .gitlab-ci.yml"]').click(); await t.wait(300); assert.deepEqual(await ci(), {}); await p.waitForSelector('dialog .file .pre'); assert.equal(await file.count(), 0); await t.clean()
  }],
  // ---- shared sessions ----
  ['session: a guest joins with link and reply code', {}, async (t, p) => {
    await p.click('#more'); await p.locator('text=Share session…').click(); const says = await p.locator('dialog').innerText(); assert.match(says, /IP address.*name.*source.*cursor/s); assert.match(says, /need not be real/); assert.match(says, /one network only/); await button(p, 'Start session'); await p.waitForTimeout(400); assert.match(await p.locator('dialog .bad').innerText(), /Type a name/); await t.shot('share-start'); await t.key('Escape')
    await share(t, p); const link = await p.inputValue('#share-link'); assert.match(link, /\/#join=/); await t.shot('share-invite')
    // Something the link does not fit to
    await p.fill('#share-reply', 'nonsense'); await button(p, 'Connect'); await p.locator('dialog .bad', { hasText: 'not the reply to this link' }).waitFor()
    const g = await connect(t, p, 'Grace', { width: 880 }); await t.shot('share-ask'); assert.match(g.text, /host sees your IP address/); assert.equal(new URL(g.url()).hash, '', 'the secret leaves the address')
    // The guest has work of his own, which the session must not replace.
    const draft = await g.evaluate(() => { const a = adaIde.app; a.project.name = 'Own_Work'; a.save(); a.flush(); return localStorage.getItem('ada-web-ide/1') }); assert.match(draft, /Own_Work/); await admit(p, g); await p.waitForTimeout(300)
    await put(p, 'climate#body', 'Average', 3); await g.locator('#tree [data-key="p:climate"] .here-too').waitFor(); await g.click('#session'); await g.locator('.people .link', { hasText: 'Climate.Average' }).click(); await g.waitForSelector('.other.p0'); assert.equal(await g.evaluate(() => adaIde.app.doc), 'climate#body'); assert.equal(await g.locator('.other').getAttribute('title'), 'Ada')
    await g.waitForTimeout(200); if (shots) await g.screenshot({ path: `${shots}/share-guest.png` })
    // At different widths the cursor stands at the same letter.
    assert.equal(await g.evaluate(() => { const c = adaIde.app.session.seen[0], x = adaIde.app.editor.text; return x.slice(c.head - 3, c.head + 4) }), 'Average'); assert.notEqual(await g.evaluate(() => adaIde.app.editor.width), await p.evaluate(() => adaIde.app.editor.width))
    // What is the host's
    const say = async (what, text) => { await what(); await g.waitForTimeout(80); assert.match(await g.locator('#toast').innerText(), text) }
    await say(() => g.click('#upload'), /Only the host uploads/); await say(() => g.keyboard.press('Control+s'), /Only the host saves/); await say(() => g.evaluate(() => adaIde.app.setTargets(['pico'])), /Only the host changes targets/); assert.ok(await g.locator('#commit').isHidden())
    await p.evaluate(() => adaIde.app.setTargets(['pico'])); await g.waitForFunction(() => adaIde.app.project.targets.length === 1); assert.equal(await g.evaluate(() => localStorage.getItem('ada-web-ide/1')), draft, 'the draft of the guest is not touched')
    assert.deepEqual(await g.evaluate(() => performance.getEntriesByType('resource').map(r => r.name).filter(n => !n.startsWith(location.origin))), [])
    await p.click('#session'); await p.waitForTimeout(100); await t.shot('share-people'); await p.locator('.pop button', { hasText: 'End session' }).click(); await g.locator('h2', { hasText: 'The session has ended' }).waitFor(); assert.ok(await p.locator('#session').isHidden())
    if (shots) await g.screenshot({ path: `${shots}/share-ended.png` }); assert.equal(await g.evaluate(() => localStorage.getItem('ada-web-ide/1')), draft); assert.match(await g.locator('dialog').innerText(), /Back to Own_Work/); await button(g, 'Keep a copy'); await g.waitForTimeout(300); assert.equal(await stored(g), await stored(p)); assert.ok(await g.locator('#session').isHidden()); await g.waitForTimeout(500); assert.match(await g.evaluate(() => localStorage.getItem('ada-web-ide/1')), /"kind":"browser"/); await g.done()
  }],
  ['session: three people type at once, at three widths', {}, async (t, p) => {
    await share(t, p); const g = await connect(t, p, 'Grace', { width: 620 }); await admit(p, g); await p.waitForTimeout(200); const l = await connect(t, p, 'Lovelace', { width: 1500 }); await admit(p, l); await agree(p, g, l); const start = await stored(p)
    const all = [p, g, l], lines = i => [`Climate.Start (Healthy);`, `Signals.Blink (${i + 1});`, `--  typed by number ${i + 1}`, `Board.Report (Events.Sensor_Lost);`]
    await Promise.all(all.map(async (x, i) => { await put(x, 'main#body', 'Board.Setup;', 12); await x.keyboard.press('Enter'); for (const s of lines(i)) { await x.keyboard.type(s, { delay: 35 + 9 * i }); await x.keyboard.press('Escape'); if (s !== lines(i).at(-1)) await x.keyboard.press('Enter'); if (s[0] === '-') await x.keyboard.press('Enter') } }))
    const docs = await agree(p, g, l), main = words(docs['main#body']); if (shots) await g.screenshot({ path: `${shots}/share-typing.png` })
    for (const i of [0, 1, 2]) assert.ok(main.includes(words(lines(i).filter(x => x[0] !== '-').join(' '))), `person ${i} finds everything in one piece: ${docs['main#body']}`), assert.ok(docs['main#body'].includes(`--  typed by number ${i + 1}\n`)); for (const x of all) assert.deepEqual(await x.evaluate(() => adaIde.app.errors().map(e => e.msg)), [])
    // Everybody takes back what is his own, until nothing is left of it.
    await g.waitForTimeout(900); for (let i = 0; i < 15; i++) await g.keyboard.press('Control+z'); const two = words((await agree(p, g, l))['main#body']); assert.ok(!two.includes('Signals . Blink ( 2 )')); assert.ok(two.includes('Signals . Blink ( 1 )') && two.includes('Signals . Blink ( 3 )'))
    for (const x of [l, p]) for (let i = 0; i < 15; i++) await x.keyboard.press('Control+z'); assert.deepEqual(await agree(p, g, l), JSON.parse(start)); await g.done(); await l.done()
  }],
  ['session: a rename while somebody types', {}, async (t, p) => {
    await share(t, p); const g = await connect(t, p, 'Grace', { width: 700 }); await admit(p, g); await agree(p, g)
    await put(g, 'main#body', 'Board.Setup;', 12); await g.keyboard.press('Enter'); const typing = g.keyboard.type('Signals.Blink (4); Signals.Blink (5); Signals.Blink (6); null; null; null;', { delay: 45 })
    await t.cursor('climate#spec', 'package Climate', 8); await t.key('F2'); await p.locator('#ask').fill('Weather'); await p.waitForTimeout(500); await t.key('Enter'); await typing; await p.locator('.ask').waitFor({ state: 'detached' }); const docs = await agree(p, g)
    assert.ok(docs['weather#body'] && !docs['climate#body']); assert.match(docs['main#body'], /Weather\.Measure/); assert.ok(words(docs['main#body']).includes('Signals . Blink ( 4 ) ; Signals . Blink ( 5 ) ; Signals . Blink ( 6 ) ; null ; null ; null ;')); assert.match(await g.locator('#tree').textContent(), /Weather/)
    // Undo of the host takes the rename back everywhere, and leaves what the guest typed.
    await t.key('Control+z'); const back = await agree(p, g); assert.ok(back['climate#body'] && !back['weather#body']); assert.match(back['main#body'], /Climate\.Measure/); assert.match(back['main#body'], /Signals\.Blink \(6\)/)
    // Enter while the guest is in the middle of a statement: the box waits for the rest.
    await t.cursor('climate#spec', 'package Climate', 8); await t.key('F2'); await p.locator('#ask').fill('Weather'); await t.wait(300); await put(g, 'main#body', 'Climate.Start', -1); await g.keyboard.type('Signals.'); await p.locator('.ask button.primary:disabled').waitFor(); await t.key('Enter'); assert.ok(await p.locator('.ask').count()); await g.keyboard.type('Blink (9);'); await p.locator('.ask').waitFor({ state: 'detached' }); const mid = await agree(p, g)
    assert.ok(mid['weather#body']); assert.match(words(mid['main#body']), /Signals \. Blink \( 9 \) ; Weather \. Start/); await t.key('Control+z'); assert.ok((await agree(p, g))['climate#body'])
    // A guest's refactoring, in a package that the host is looking at
    await put(g, 'signals#spec', 'procedure Blink', 10); await t.cursor('signals#body', 'Blink'); await g.keyboard.press('F2'); await g.locator('#ask').fill('Flash'); await g.waitForTimeout(500); await g.keyboard.press('Enter'); const f = await agree(p, g); assert.match(f['signals#body'], /procedure Flash/); assert.match(await t.text(), /procedure Flash/); await t.clean()
    await g.keyboard.press('Control+z'); assert.match((await agree(p, g))['signals#body'], /procedure Blink/); await g.done(); await p.waitForFunction(() => adaIde.app.session.s.people.length === 1, null, { timeout: 40000 }); assert.match(await p.locator('#session').innerText(), /nobody/)
  }],
  ['session: reading only, changed rights, refused, removed', {}, async (t, p) => {
    await share(t, p); const no = await connect(t, p, 'Mallory'); await button(p, 'Refuse'); await no.locator('#share-wait', { hasText: 'did not let you in' }).waitFor(); assert.equal(await no.evaluate(() => adaIde.app.session), null); await no.done()
    await p.click('#session'); await p.locator('.pop button', { hasText: 'Invite' }).click(); await p.waitForSelector('#share-link'); const old = await p.inputValue('#share-link'); await p.locator('text=Make this link invalid').click(); await p.waitForFunction(o => document.querySelector('#share-link') && document.querySelector('#share-link').value !== o, old)
    const g = await connect(t, p, 'Grace', { may: 'read' }); await admit(p, g); const before = await agree(p, g); await put(g, 'main#body', 'Board.Setup;', 12); await g.keyboard.type(' null;'); await g.waitForTimeout(400); assert.deepEqual(await agree(p, g), before)
    await g.keyboard.press('F2'); await g.waitForTimeout(100); await g.keyboard.press('Escape'); await g.evaluate(() => adaIde.app.newPackage('Mine')); assert.match(await g.locator('#toast').innerText(), /only read/); assert.deepEqual(await agree(p, g), before)
    await p.click('#session'); await p.selectOption('.people select', 'edit'); await g.locator('#toast', { hasText: 'may edit now' }).waitFor(); await put(g, 'main#body', 'Board.Setup;', 12); await g.keyboard.type(' null;'); assert.match((await agree(p, g))['main#body'], /Setup;\n\s+null;/)
    if (!await p.locator('.people').count()) await p.click('#session'); await p.locator('.people button', { hasText: 'Remove' }).click(); await g.locator('h2', { hasText: 'The session has ended' }).waitFor(); assert.match(await g.locator('dialog').innerText(), /removed you/); await t.clean()
    await g.keyboard.press('Escape'); await g.waitForTimeout(100); await g.locator('.cm-content').click(); await g.keyboard.type('x'); assert.equal(await stored(g), await stored(p)); await g.click('#session'); await button(g, 'Back to'); await g.waitForTimeout(300); assert.equal(await g.evaluate(() => adaIde.app.storage.kind), 'browser'); assert.ok(await g.locator('#commit').isVisible()); await g.done()
  }],
  ['session: boxes, menus and compositions stay right while somebody else types', {}, async (t, p) => {
    await share(t, p); const g = await connect(t, p, 'Grace'); await admit(p, g); await agree(p, g); const ask = p.locator('.ask'), out = ask.locator('.out'), go = async () => { await t.wait(300); await ask.locator('button.primary:enabled').waitFor(); await t.key('Enter') }, above = async (s, off = 12) => { await put(g, 'main#body', 'Board.Setup;', off); await g.keyboard.press('Enter'); await g.keyboard.type(s); await p.waitForFunction(s => adaIde.app.editor.text.includes(s), s) }
    // Rename: the place moves along, and the preview is that of the new text.
    await t.cursor('main#body', 'Signals.Blink', 9); await t.key('F2'); await p.locator('#ask').fill('Flash'); await out.locator('text=5 places').waitFor(); await above('Signals.Blink (Times => 7);'); await out.locator('text=6 places').waitFor(); await go(); let docs = await agree(p, g)
    assert.match(docs['signals#spec'], /procedure Flash/); assert.doesNotMatch(docs['main#body'], /Blink/); assert.match(docs['climate#spec'], /Temperature/); assert.match(await t.toast(), /^Rename Blink to Flash/)
    // Enter right after typing
    await t.cursor('main#body', 'Signals.Flash', 9); await t.key('F2'); await p.locator('#ask').fill('Blip'); await t.key('Enter'); await ask.waitFor({ state: 'detached' }); await t.key('Control+z'); docs = await agree(p, g); assert.match(docs['signals#spec'], /procedure Flash/)
    // What the box was opened for is gone.
    await t.cursor('main#body', 'Signals.Flash', 9); await t.key('F2'); await p.locator('#ask').fill('Glow'); await t.wait(300); await put(g, 'signals#spec', 'procedure Flash', 11); await g.keyboard.press('F2'); await g.locator('#ask').fill('Shine'); await g.waitForTimeout(400); await g.keyboard.press('Enter'); await out.locator('text=Somebody changed this place').waitFor(); await t.key('Enter'); await t.wait(150); assert.ok(await ask.count()); await t.shot('share-changed'); await t.key('Escape'); docs = await agree(p, g); assert.match(docs['signals#spec'], /procedure Shine/)
    // Move and extract
    await t.cursor('climate#spec', 'Centi_Degrees'); await t.key('F6'); await p.locator('#ask').fill('Units'); await t.wait(300); await put(g, 'climate#spec', 'Board.Env_Sensor.Celsius;', 25); await g.keyboard.press('Enter'); await g.keyboard.type('subtype More is Celsius;'); await p.waitForFunction(() => /More/.test(adaIde.app.editor.text)); await go(); docs = await agree(p, g); assert.match(docs['units#spec'], /function Centi_Degrees/)
    await t.cursor('main#body', '(500)', 1); await t.key('Control+Shift+K'); await p.locator('#ask').fill('Pause_Ms'); await t.wait(300); await above('Signals.Shine (3);'); await go(); docs = await agree(p, g); assert.match(docs['main#body'], /Pause_Ms : constant := 500;/)
    await t.app(() => { const e = adaIde.app.editor, s = e.text, a = s.indexOf('if Healthy then'), b = s.indexOf('Board.Delays'); e.view.focus(); e.view.dispatch({ selection: { anchor: a, head: b } }) }); await t.key('Control+Shift+E'); await p.locator('#ask').fill('Cycle'); await t.wait(300); await above('Signals.Shine (4);'); await go(); docs = await agree(p, g); assert.match(docs['main#body'], /procedure Cycle[^]*loop\s+Cycle/); await t.clean()
    // The menu of fixes: the problem has another place now, as it is below what is put in.
    await t.cursor('main#body', 'Climate.Start (Healthy);\n\n   loop', 13); await p.keyboard.type('s'); await t.wait(500); await agree(p, g); await t.cursor('main#body', 'Climate.Starts', 10); await t.key('Control+.'); const fix = p.locator('.menu button', { hasText: 'Change to "Start"' }); await fix.waitFor(); await above('Signals.Shine (5);'); await fix.click(); docs = await agree(p, g); assert.doesNotMatch(docs['main#body'], /Starts/); assert.match(docs['main#body'], /Signals\.Shine \(5\);/); await t.clean()
    // Composing: what came meanwhile appears when it ends, without another message.
    await put(p, 'climate#body', 'package'); await put(g, 'main#body', 'Board.Setup;', 12); const s = await g.context().newCDPSession(g); await s.send('Input.imeSetComposition', { text: 'n', selectionStart: 1, selectionEnd: 1 }); assert.ok(await g.evaluate(() => adaIde.app.editor.view.composing))
    await t.app(() => { const a = adaIde.app; a.change('New', { ...a.project.docs, 'late#spec': 'package Late is\nend Late;\n' }, { doc: a.doc }) }); await t.wait(500); assert.ok(!await g.evaluate(() => adaIde.app.project.docs['late#spec'])); await s.send('Input.insertText', { text: 'n' }); await g.waitForFunction(() => adaIde.app.project.docs['late#spec'], null, { timeout: 4000 }); await agree(p, g); await g.done()
  }],
  ['session: a line too long to share, and the way back to before the session', {}, async (t, p) => {
    await t.app(() => { adaIde.app.project.ci = { '.gitlab-ci.yml': 'mine: true\n' } }); await share(t, p); const start = await stored(p), g = await connect(t, p, 'Grace'); await admit(p, g); await agree(p, g); const main = x => x.evaluate(() => adaIde.app.project.docs['main#body'])
    await put(p, 'main#body', 'Board.Setup;', 12); await p.evaluate(() => { const v = adaIde.app.editor.view, at = v.state.selection.main.head; v.dispatch({ changes: { from: at, insert: `\n   Put ("${'x'.repeat(8100)}");` }, selection: { anchor: at }, userEvent: 'input.paste' }) })
    await p.locator('#toast', { hasText: 'Main body is not shared now: a line or name is too long' }).waitFor(); assert.match(await p.locator('#session').innerText(), /Main body not shared/); await p.click('#session'); assert.match(await p.locator('.pop').innerText(), /Not shared now: Main body/); await t.shot('share-held'); await t.key('Escape')
    await put(g, 'main#body', 'loop', 4); await g.keyboard.press('Enter'); await g.keyboard.type('Signals.Blink (7);'); await g.waitForTimeout(500); assert.doesNotMatch(await main(p), /\(7\)/)
    // Undo takes the long line back, as it is a change of one's own that nobody else has.
    await p.evaluate(() => adaIde.app.editor.view.focus()); await t.key('Control+z'); await p.locator('#toast', { hasText: 'Main body is shared again' }).waitFor(); const docs = await agree(p, g); assert.match(docs['main#body'], /Signals\.Blink \(7\);/); assert.doesNotMatch(docs['main#body'], /xxx/); assert.match(await p.locator('#session').innerText(), /Shared with 1/)
    // CI files belong to the project.
    await g.click('#project'); await g.locator('text=Derived files').click(); await g.locator('.files', { hasText: '.gitlab-ci.yml' }).waitFor(); await g.keyboard.press('Escape')
    // The guest deletes packages. The host cannot undo that now, but after the session.
    await g.evaluate(() => { const a = adaIde.app; a.change('Delete', Object.fromEntries(Object.entries(a.project.docs).filter(([d]) => !d.startsWith('climate')))) }); const left = await agree(p, g); assert.ok(!left['climate#spec']); await t.key('Control+z'); await t.wait(100); assert.match(await t.toast(), /Nothing of yours/); await t.wait(500); assert.doesNotMatch(await t.app(() => localStorage.getItem('ada-web-ide/1')), /"climate#spec":[^]*"base"/)
    // The page is closed in the middle of it: the version from before is offered when it opens again.
    const copy = await t.app(() => localStorage.getItem('ada-web-ide/1/before-session')); assert.match(copy, /climate#spec/)
    await p.click('#session'); await p.locator('.pop button', { hasText: 'End session' }).click(); await t.wait(150); assert.match(await t.toast(), /Undo takes back everything that was changed in the packages/); await t.key('Control+z'); await t.wait(200); assert.equal(await stored(p), start); await t.key('Control+y'); await t.wait(200); assert.deepEqual(JSON.parse(await stored(p)), left); await t.wait(600)
    await p.reload(); await p.locator('h2', { hasText: 'Changed in a shared session' }).waitFor(); await t.shot('share-before'); await button(p, 'Restore'); await t.wait(300); assert.deepEqual(JSON.parse(await stored(p)), JSON.parse(start)); assert.equal(await t.app(() => localStorage.getItem('ada-web-ide/1/before-session')), null); await t.wait(500); await p.reload(); await p.waitForFunction(() => window.adaIde); await t.wait(200); assert.equal(await p.locator('dialog[open]').count(), 0)
    await g.locator('h2', { hasText: 'The session has ended' }).waitFor(); assert.match(await g.locator('dialog').innerText(), /CI files of the host: \.gitlab-ci\.yml/); await button(g, 'Keep a copy'); await g.waitForTimeout(200); assert.deepEqual(await g.evaluate(() => adaIde.app.project.ci), { '.gitlab-ci.yml': 'mine: true\n' }); await g.done()
  }],
  ['session: a guest deletes everything, and the version from before is still there after the page was closed', {}, async (t, p) => {
    // An earlier session has left its own version from before. It must not be taken for that of this one.
    const end = async () => { await p.click('#session'); await p.locator('.pop button', { hasText: 'End session' }).click(); await t.wait(150) }, copy = () => t.app(() => localStorage.getItem('ada-web-ide/1/before-session'))
    await share(t, p); await t.key('Escape'); await t.app(() => adaIde.app.newPackage('First')); await t.wait(100); await end(); assert.match(await copy(), /climate#spec/); assert.doesNotMatch(await copy(), /first#spec/); await share(t, p); assert.match(await copy(), /first#spec/); const start = await stored(p)
    // Another tab with the same project sees no difference yet, and drops the copy.
    const two = await p.context().newPage(); await two.goto(`http://localhost:${PORT}/`); await two.waitForFunction(() => window.adaIde); await two.waitForTimeout(200); assert.equal(await copy(), null); await two.close()
    const g = await connect(t, p, 'Grace'); await admit(p, g); await agree(p, g); await g.evaluate(() => { adaIde.app.change('Delete', {}) }); assert.deepEqual(await agree(p, g), {}); await t.wait(600); assert.match(await copy(), /first#spec/)
    await p.reload(); await p.locator('h2', { hasText: 'Changed in a shared session' }).waitFor(); await button(p, 'Restore'); await t.wait(300); assert.deepEqual(JSON.parse(await stored(p)), JSON.parse(start)); await t.clean(); await g.done()
  }],
  ['session: a guest gets the own project back, also from a folder or if the browser cannot store it', { quiet: /QuotaExceeded/ }, async (t, p) => {
    const ctx = await browser.newContext(), host = await ctx.newPage(); t.watch(host); await host.goto(`http://localhost:${PORT}/`); await host.waitForFunction(() => window.adaIde); await share(t, host, 'Host')
    const join = async () => { if (!await host.locator('#share-link').count()) { await host.click('#session'); await host.locator('.pop button', { hasText: 'Invite' }).click(); await host.waitForSelector('#share-link') } await p.evaluate(h => { location.hash = h }, new URL(await host.inputValue('#share-link')).hash); await p.waitForSelector('#share-name'); const says = await p.locator('dialog').innerText(); await p.fill('#share-name', 'Grace'); await button(p, 'Join'); await p.waitForSelector('#share-code'); await host.fill('#share-reply', await p.inputValue('#share-code')); await button(host, 'Connect'); await host.locator('h2', { hasText: 'wants to join' }).waitFor(); await admit(host, p); await agree(host, p); return says }
    const back = async () => { await p.click('#session'); await p.locator('.pop button', { hasText: 'Leave' }).click(); const says = await p.locator('dialog').innerText(); await button(p, 'Back to'); await p.waitForFunction(() => !adaIde.app.session && !document.querySelector('dialog[open]')); return says }
    const save = async (a, b) => { await t.cursor('climate.alarm#spec', a, 0, 4); await p.keyboard.type(b); await t.wait(300); await t.key('Control+s'); await p.waitForFunction(() => !adaIde.app.changeText()); assert.match(await disk(p, 'mine', 'src/climate-alarm.ads'), new RegExp(b.replace('.', '\\.'))) }
    await fakeFolder(p, 'mine'); await t.key('Control+s'); await p.locator('dialog button.primary').click(); await p.locator('dialog').waitFor({ state: 'detached' }); assert.match(await join(), /Your own draft stays in this browser/); await back(); await p.waitForFunction(() => adaIde.app.storage.kind === 'disk' && !adaIde.app.away); await save('28.0', '30.0')
    // The storage of the browser is full.
    await t.app(() => { Storage.prototype.setItem = () => { throw new DOMException('full', 'QuotaExceededError') }; adaIde.app.newPackage('Precious') }); await t.wait(100); assert.match(await join(), /could not be stored in this browser[^]*only if you keep this page open/); assert.ok(!await t.app(() => adaIde.app.project.docs['precious#spec']))
    assert.match(await back(), /It is only in this open page, and a copy of the shared project would replace it/); assert.ok(await t.app(() => adaIde.app.project.docs['precious#spec'])); assert.equal(await t.app(() => adaIde.app.storage.kind), 'disk'); await save('30.0', '31.0'); await ctx.close()
  }],
  ['session: the host disappears', {}, async (t, p) => {
    const ctx = await browser.newContext(), host = await ctx.newPage(); t.watch(host); await host.goto(`http://localhost:${PORT}/`); await host.waitForFunction(() => window.adaIde); await share(t, host, 'Host'); const link = await host.inputValue('#share-link')
    // The guest is this page: it is open already, and the link is pasted into its address.
    await p.goto(link); await p.waitForSelector('#share-name'); await p.fill('#share-name', 'Grace'); await button(p, 'Join'); await p.waitForSelector('#share-code'); await host.fill('#share-reply', await p.inputValue('#share-code')); await button(host, 'Connect'); await host.locator('h2', { hasText: 'wants to join' }).waitFor(); await admit(host, p)
    await agree(host, p); await ctx.close(); await p.locator('h2', { hasText: 'The session has ended' }).waitFor({ timeout: 45000 }); await button(p, 'Back to'); await t.wait(300); assert.ok(await p.locator('#session').isHidden()); await t.clean()
  }],
  ['session: a guest gets the plan of the crates, and loads their sources with a click', {}, async (t, p) => {
    await fakeGitHub(p); await t.app(() => { const a = adaIde.app, P = a.sample('blink'); P.targets = ['pico']; a.load(P, { kind: 'browser' }) }); await p.click('#add-crate'); await p.locator('#crate-q').fill('bits'); await adding(p, 'bits').click(); await adding(p, 'bits', 'Added').waitFor(); await t.key('Escape')
    await share(t, p); const g = await connect(t, p, 'Grace'), asked = (await fakeGitHub(g)).asked; await admit(p, g); await g.locator('#crates', { hasText: 'no sources' }).waitFor(); assert.deepEqual(asked, [], 'nobody is asked before a click')
    await g.locator('#crates button', { hasText: 'bits' }).click(); assert.match(await g.locator('.menu').innerText(), /GitHub then sees your IP address/); await g.locator('text=Load sources from GitHub').click(); await g.waitForFunction(() => !/no sources/.test(document.getElementById('crates').innerText)); assert.ok(asked.length)
    await g.click('#add-crate'); await g.waitForTimeout(80); assert.match(await g.locator('#toast').innerText(), /Only the host changes/)
    const plan = () => t.app(() => adaIde.app.project.lock.crates.map(r => `${r.name} ${r.version}`)), had = await plan(); assert.equal(had.length, 1)
    // A guest who reads the crate while the host removes it is shown Main.
    assert.match(await g.evaluate(() => { const a = adaIde.app; a.open('crate:bits/bits.ads'); return a.doc }), /^crate:bits/)
    await p.locator('#crates button', { hasText: 'bits' }).click(); await p.locator('.menu >> text=Remove crate').click(); await g.waitForFunction(() => !/bits/.test(document.getElementById('crates').innerText)); await g.waitForFunction(() => adaIde.app.doc === 'main#body'); await agree(p, g)
    // The host's undo brings the crate back with its version and sources, and leaves the targets chosen since.
    await t.app(() => adaIde.app.setTargets(['pico', 'uno'])); await p.evaluate(() => adaIde.app.editor.view.focus()); await t.key('Control+z'); await g.waitForFunction(() => /bits/.test(document.getElementById('crates').innerText)); assert.deepEqual(await plan(), had); assert.deepEqual(await t.app(() => adaIde.app.project.targets), ['pico', 'uno']); await t.wait(400); assert.doesNotMatch(await p.locator('#crates').innerText(), /no sources/)
  }],
]
const mine = scenes.filter(s => new RegExp(process.env.ONLY || '').test(s[0])).filter((_, i) => i % parts === part - 1)
for (let i = 0; i < mine.length; i += 4) await Promise.all(mine.slice(i, i + 4).map(s => scene(...s)))
await browser.close(); server.kill()
for (const r of results) console.log(r.join('\n   ')); process.exitCode = results.some(r => r[0] === 'FAIL') ? 1 : 0
