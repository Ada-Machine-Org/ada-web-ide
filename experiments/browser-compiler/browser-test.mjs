// SPDX-License-Identifier: AGPL-3.0-or-later
// Compile in Chromium what the page offers, and compare with the images check.mjs made. WORK=... node browser-test.mjs [SCREENSHOT]
import { createRequire } from 'node:module'
import { spawn } from 'node:child_process'
import { readFileSync } from 'node:fs'
const { chromium } = createRequire(import.meta.url)('playwright'), W = process.env.WORK, port = 8021
const server = spawn('node', [new URL('serve.mjs', import.meta.url).pathname, String(port)], { stdio: ['ignore', 'pipe', 'inherit'] }); await new Promise(r => server.stdout.once('data', r))
const browser = await chromium.launch(), page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 1000, height: 860 } }); let bad = 0
const outside = []; page.on('request', q => { if (!q.url().startsWith(`http://127.0.0.1:${port}/`) && !q.url().startsWith('blob:')) outside.push(q.url()) }); page.on('pageerror', e => { bad++; console.log('FAIL ', e.message) })
const compile = async () => { await page.evaluate(() => { window.result = null }); const t = Date.now(); await page.click('#go'); await page.waitForFunction(() => window.result, null, { timeout: 120000 }); return { s: ((Date.now() - t) / 1000).toFixed(1), ...await page.evaluate(() => { const r = window.result; return { error: r.error, file: r.file && [...r.file], units: r.units, memory: r.memory } }) } }
try {
  await page.goto(`http://127.0.0.1:${port}/`); await page.waitForSelector('body[data-ready]')
  for (const [prog, board] of [['blink', 'pico'], ['blink', 'pico'], ['blink', 'uno'], ['climate_station', 'uno'], ['climate_station', 'pico']]) {
    await page.selectOption('#program', prog); await page.selectOption('#board', board)
    const r = await compile(), want = readFileSync(`${W}/out/${prog}-${board}-wasm/main.${board === 'pico' ? 'uf2' : 'hex'}`), same = r.file && Buffer.from(r.file).equals(want); if (!same) bad++
    console.log(`${same ? 'ok   ' : 'FAIL '} ${prog}-${board} in ${r.s} s, ${r.units} units, ${Math.round(r.memory / 1048576)} MB: ${r.error || (same ? 'same image as in Node' : 'image differs')}`)
  }
  if (process.argv[2]) await page.screenshot({ path: process.argv[2] })
  await page.selectOption('#file', 'main.adb'); await page.fill('#text', 'procedure Main is\n   X : Integer := "text";\nbegin\n   Undefined_Thing;\nend Main;\n')
  const e = await compile(), ok = /main\.adb:2:19.*expected type/s.test(e.error || '') && /main\.adb:4:04.*undefined/s.test(e.error); if (!ok) bad++
  console.log(`${ok ? 'ok   ' : 'FAIL '} messages for a wrong program: ${(e.error || 'none').slice(0, 400)}`)
  if (outside.length) bad++; console.log(`${outside.length ? 'FAIL ' : 'ok   '} requests to other servers: ${outside.length}`)
} finally { await browser.close(); server.kill() }
process.exitCode = bad ? 1 : 0
