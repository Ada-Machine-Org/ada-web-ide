// SPDX-License-Identifier: AGPL-3.0-or-later
// Clicks through every requirement in Chromium. node test/browser/ui.mjs [screenshot folder]   PART=1/3 runs every third scene
import { createRequire } from 'node:module'
import { spawn } from 'node:child_process'
import assert from 'node:assert/strict'
import { fileURLToPath } from 'node:url'
import { lex } from '../../src/ada/syntax.js'
const { chromium } = createRequire(import.meta.url)('playwright')
const shots = process.argv[2], [part, parts] = (process.env.PART || '1/1').split('/').map(Number), PORT = 8138 + part, root = fileURLToPath(new URL('../..', import.meta.url))
const server = spawn('node', ['tools/serve.mjs', PORT], { cwd: root, stdio: ['ignore', 'pipe', 'inherit'] }); await new Promise(r => server.stdout.once('data', r))
const browser = await chromium.launch(), results = []
const words = s => lex(s).toks.map(t => t.s).join(' ')

async function scene(name, opt, f) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, ...opt }), page = await ctx.newPage(), bad = []
  page.on('pageerror', e => bad.push(e.stack.slice(0, 500))); page.on('console', m => m.type() === 'error' && bad.push(m.text()))
  const t = {
    page, key: k => page.keyboard.press(k), wait: ms => page.waitForTimeout(ms), text: () => page.evaluate(() => adaIde.app.editor.text), doc: () => page.evaluate(() => adaIde.app.doc),
    app: (f, a) => page.evaluate(f, a), toast: () => page.locator('#toast').innerText(), shot: n => shots && page.screenshot({ path: `${shots}/${n}.png` }),
    cursor: (doc, needle, off = 0, len = 0) => page.evaluate(([doc, needle, off, len]) => { const a = adaIde.app; if (doc) a.open(doc); const i = a.editor.text.indexOf(needle); if (i < 0) throw new Error('not found: ' + needle); a.editor.select(i + off, i + off + len) }, [doc, needle, off, len]),
    sel: () => page.evaluate(() => { const s = adaIde.app.editor.view.state; return s.sliceDoc(s.selection.main.from, s.selection.main.to) }),
    clean: async () => assert.deepEqual(await page.evaluate(() => adaIde.app.errors().map(p => p.doc + ': ' + p.msg)), []),
  }
  try { await page.goto(`http://localhost:${PORT}/`); await page.waitForFunction(() => window.adaIde); await t.app(() => adaIde.setSpeed(0.1)); await t.wait(150); await f(t, page); assert.deepEqual(bad, []); results.push(['ok', name]) } catch (e) { results.push(['FAIL', name, (e.stack || e).toString().slice(0, 900), ...bad]); await page.screenshot({ path: `${shots || '/tmp'}/fail-${name.replace(/\W+/g, '-').slice(0, 40)}.png` }).catch(() => {}) }
  await ctx.close()
}

const scenes = [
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
    await t.key('Control+r'); await t.wait(1800); const b = await p.locator('#panel-body').innerText(); assert.match(b, /ESP32-C3 DevKit\s+\d+ error/); assert.match(b, /Raspberry Pi Pico\s+Compiled/); await t.shot('build-mixed')
  }],
  ['upload to two boards, monitor leads back to the source', {}, async (t, p) => {
    await t.key('Control+u'); await p.locator('text=Connect Pico').click(); await t.shot('device'); await p.locator('dialog button.primary').click(); await p.locator('text=Connect Uno').click(); await p.locator('dialog button.primary').click()
    await p.waitForSelector('#log tbody tr:nth-child(4)', { timeout: 8000 }); const m = await p.locator('#log').innerText(); assert.match(m, /Pico/); assert.match(m, /Uno/); assert.match(m, /Events\.Measured/); await t.shot('monitor')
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
  ['storage: commit by package and symbol, reload keeps the draft', {}, async (t, p) => {
    await t.cursor('climate.alarm#spec', '28.0', 0, 4); await p.keyboard.type('30.0'); await t.wait(700); await t.key('Control+s'); assert.match(await p.locator('dialog').innerText(), /Climate\.Alarm\s+Threshold/); await t.shot('commit'); await t.key('Escape')
    await p.reload(); await p.waitForFunction(() => window.adaIde); await t.wait(200); assert.match(await t.text(), /30\.0/); await t.key('Control+s'); await p.locator('dialog button.primary').click(); await t.wait(200); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
    await p.click('#project'); await p.locator('text=Open folder').click(); await p.locator('dialog button.primary').click(); await t.wait(200); assert.match(await p.locator('#st-storage').innerText(), /^\s*ada\//)
    for (const r of ['gitlab.com/example/two-tasks', 'github.com/Ada-Machine-Org']) { await p.click('#project'); await p.locator('text=Open from Git').click(); await p.locator(`text=${r}`).click(); await p.locator('dialog button.primary').click(); await t.wait(250); await t.clean() }
  }],
  ['crates from Alire', {}, async (t, p) => {
    await p.click('#add-crate'); assert.match(await p.locator('dialog').innerText(), /Not for Uno: Cortex-M only/); await t.shot('crates'); await p.locator('.card', { hasText: 'littlefs' }).locator('button').click(); await t.key('Escape'); await t.wait(100); assert.match(await p.locator('#crates').innerText(), /littlefs/)
    await p.click('#project'); await p.locator('text=Derived files').click(); assert.match(await p.locator('dialog').innerText(), /littlefs = "\*"/)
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
    await t.app(() => adaIde.setSpeed(1)); await t.key('Control+u'); await p.locator('text=Connect Uno').click({ timeout: 9000 }); await p.locator('dialog button.primary').click(); await t.wait(300)
    await t.key('Control+r'); assert.match(await t.toast(), /being written/)
    await p.click('#project'); await p.locator('text=Open folder').click(); await p.locator('dialog button.primary').click(); await t.wait(3500); assert.equal(await t.app(() => adaIde.app.live.size + adaIde.app.builds.size), 0)
  }],
  ['targets and crates count as changes', {}, async (t, p) => {
    await p.click('#targets'); await p.click('#target-uno'); await t.key('Escape'); await t.wait(100); assert.match(await p.locator('#st-storage').innerText(), /targets changed/); await t.key('Control+s'); assert.match(await p.locator('dialog').innerText(), /Project settings\s+targets: pico/); await p.locator('dialog button.primary').click(); await t.wait(100); assert.match(await p.locator('#st-storage').innerText(), /up to date/)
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
    await p.click('#add-crate'); await p.locator('.card', { hasText: 'littlefs' }).locator('button').focus(); await t.key('Enter'); await t.wait(80); assert.notEqual(await p.evaluate(() => document.activeElement.tagName), 'BODY')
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
  ['about names the licences and every text is there', {}, async (t, p) => {
    await p.click('#about'); const l = await p.locator('dialog a').evaluateAll(a => a.map(x => x.href)); assert.equal(l.length, 6); for (const u of l.filter(u => u.startsWith('http://localhost'))) assert.equal((await p.request.get(u)).status(), 200, u); await t.shot('about')
  }],
  ['the logo leads to the organisation', {}, async (t, p) => {
    const url = 'https://github.com/Ada-Machine-Org', to = async sel => { const [n] = await Promise.all([p.context().waitForEvent('page'), p.click(sel)]); const u = await n.evaluate(() => location.href).catch(() => ''); await n.close(); return u }
    await p.context().route(url, r => r.fulfill({ contentType: 'text/html', body: 'organisation' }))
    assert.equal(await to('#bar > .logo'), url); await p.click('#about'); assert.equal(await to('dialog .logo'), url); assert.ok(await t.app(() => adaIde.app.doc))
  }],
  ['fonts come with the page', {}, async (t, p) => { assert.ok(await p.evaluate(() => document.fonts.ready.then(() => document.fonts.check('14px "Spline Sans Mono"')))); assert.deepEqual(await p.evaluate(() => performance.getEntriesByType('resource').map(r => r.name).filter(n => !n.startsWith(location.origin))), []) }],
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
    await p.click('#project'); await p.locator('text=Open from Git').click(); await p.locator('text=github.com/Ada-Machine-Org').click(); await p.locator('dialog button.primary').click(); await t.wait(250); await t.key('Control+u'); await p.locator('text=Connect Pico').click(); await p.locator('dialog button.primary').click(); await p.waitForSelector('#log tbody tr', { timeout: 8000 }); await p.locator('#log td button').first().click(); await t.wait(150); assert.match(await t.doc(), /^board@pico/)
    await p.click('#project'); await p.locator('text=Derived files').click(); assert.ok(await p.evaluate(() => [...document.querySelectorAll('dialog .pre')].every(e => e.clientHeight >= Math.min(200, e.scrollHeight)))); await t.shot('derived'); await t.key('Escape')
    await p.click('#add-crate'); await p.locator('.card', { hasText: 'littlefs' }).locator('button').click(); await t.wait(100); assert.ok(await p.evaluate(() => document.getElementById('toast').matches(':popover-open')), 'in the top layer'); await t.shot('toast')
  }],
]
const mine = scenes.filter((_, i) => i % parts === part - 1)
for (let i = 0; i < mine.length; i += 4) await Promise.all(mine.slice(i, i + 4).map(s => scene(...s)))
await browser.close(); server.kill()
for (const r of results) console.log(r.join('\n   ')); process.exitCode = results.some(r => r[0] === 'FAIL') ? 1 : 0
