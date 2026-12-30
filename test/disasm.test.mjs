// SPDX-License-Identifier: AGPL-3.0-or-later
// The disassembly: the decoder against what llvm-objdump says (test/disasm/expected.json, written by check.mjs there), and listings of programs that the real compiler builds.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project, analyse, library as data } from './helpers.mjs'
import { program as example } from './costs/programs.mjs'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { build, kitFor } from '../src/compiler/driver.js'
import { unpack } from '../src/compiler/tools.js'
import { program } from '../src/platform/program.js'
import { measure, keys } from '../src/platform/costs.js'
import { Image, around, declaration } from '../src/platform/disassembly.js'
import { decode } from './disasm/check.mjs'
import { elf, KINDS } from './disasm/objdump.mjs'
import { BLOCK, lists, sums, texts } from './disasm/codes.mjs'
import { load } from '../src/core/ada.js'

const expected = JSON.parse(fs.readFileSync(new URL('disasm/expected.json', import.meta.url), 'utf8')), costs = await load('costs')
for (const kind of Object.keys(KINDS)) test(`${kind}: the text of llvm-objdump for every 16-bit code and many with 32 bits`, () => {
  const e = expected[kind], { base } = KINDS[kind]
  for (const [at, code, text] of e.examples) assert.equal(decode(kind, Buffer.from(code, 'hex'), at).get(at).text, text, `${code} at ${at}`)
  for (const [name, code] of Object.entries(lists(kind))) {
    const ours = decode(kind, code, base), l = texts(code, base, a => ours.get(a)?.text), s = sums(l), bad = s.flatMap((x, i) => x === e[name][i] ? [] : [`${i * BLOCK}: ${l[i * BLOCK]} …`])
    assert.equal(s.length, e[name].length); assert.deepEqual(bad, [], `${name}: node test/disasm/check.mjs codes shows the differences`)
  }
})

const dir = fileURLToPath(new URL('../compiler', import.meta.url)), kits = {}
const kit = k => kits[k] ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map), 2) } })()
after(async () => { for (const k of Object.values(kits)) (await k).close() })
const made = new Map()
const image = (name, tid, profile = 'light', p = name === 'climate_station' || name === 'two_tasks' ? project(name, [tid], profile) : example(name, tid, profile)) => {
  const key = `${name} ${tid}`; if (!made.has(key)) made.set(key, (async () => {
    const id = kitFor(tid, profile), { library, exec } = await kit(id), prog = program(p, tid), r = await build({ kit: id, ...prog, library, exec }), w = analyse(p, data).worlds.get(tid), im = new Image(r, prog)
    const m = await measure(r.elf, w, prog, r.stack), one = title => { const l = m.all.filter(s => s.title === title && s.name !== 'main'); assert.equal(l.length, 1, title); return l[0] }
    for (const s of m.all) await im.listing(s)
    return { p, r, w, im, ...m, one, list: title => im.have(one(title)) }
  })()); return made.get(key)
}
const line = (im, g) => im.line(g.chain[0] || {})

test('each instruction stands once, in order, under the line it comes from', async () => {
  for (const [name, tid] of [['climate_station', 'pico'], ['climate_station', 'uno'], ['shapes', 'esp32c3']]) {
    const { im, all } = await image(name, tid); let n = 0
    for (const s of all) {
      const { rows, groups } = im.have(s); let at = s.address
      for (const r of rows) { assert.equal(r.at, at, `${s.name} at ${at.toString(16)}`); at += (r.bytes.length + 1) / 3 }
      assert.ok(at >= s.address + s.size && at < s.address + s.size + 4, s.name); assert.equal(rows.filter(r => !r.data).length, s.instructions, s.name)
      assert.deepEqual(groups.flatMap(g => rows.slice(g.first, g.last + 1)), rows); n += groups.filter(g => line(im, g)).length
      for (const r of rows) if (r.sub !== undefined && r.to !== undefined && !/^ldr/.test(r.name)) { const x = all[r.sub]; assert.ok(r.to >= x.address && r.to < x.address + Math.max(1, x.size), `${s.name}: ${r.note}`) }
    }
    assert.ok(n > 60, `${name}: ${n} places`)
  }
})
test('inlined code says where it comes from, and a line can have several places', async () => {
  const { im, list, p, w, of } = await image('climate_station', 'pico'), { groups } = list('Main')
  const from = who => groups.filter(g => g.chain.some(x => x.who === who)); assert.ok(from('Climate.Measure').length > 1); assert.ok(from('Climate.Average').length > 0)
  for (const g of from('Climate.Average')) { const c = g.chain, i = c.findIndex(x => x.who === 'Climate.Average'); assert.equal(im.doc(c[i].file), 'climate#body'); assert.match(im.line(c[i + 1]), /Average \(/, 'the place of the call'); assert.equal(im.doc(c.at(-1).file), 'main#body') }
  assert.ok(from('Board.Env_Sensor.Measure').some(g => g.chain[0].file.startsWith('/lib/') && line(im, g)), 'the text of a crate')
  // From the source to the code and back
  const T = im.file('/app/climate.adb').toks, k = T.findIndex((t, i) => t.s === 'Average' && T[i - 1].s === ':='), lines = im.lines('climate#body', [k]); assert.ok(k > 0); assert.equal(lines.size, 1)
  const g = from('Climate.Average')[0].chain[0], tok = im.token(g.file, g.line); assert.ok(im.lines('climate#body', [tok]).has(`${g.file}:${g.line}`))
  const text = p.docs['climate#body']; assert.ok(im.same('climate#body', text)); assert.ok(im.same('climate#body', text.replace(/\n/g, '\n\n'))); assert.ok(!im.same('climate#body', text.replace('Primed', 'Primer')))
  // The subprogram at a position
  const at = s => around(w, 'climate#body', text.indexOf(s)); assert.match(at('function Average').key, /average/); assert.equal(at('Window_Size'), null); assert.ok(of.get(at('procedure Start').key).own.length); assert.equal(declaration(w, at('procedure Start').key), at('procedure Start').sym)
})
test('the start of a subprogram does not count to what is inlined into it', async () => {
  const { im, list } = await image('climate_station', 'uno'), { rows, groups } = list('Main'); assert.equal(rows[0].name, 'push'); assert.match(line(im, groups[0]), /^procedure Main/); assert.equal(groups[0].chain.length, 1)
})
test('registers of the chip have the names and addresses of the register packages', async () => {
  for (const [name, tid, many] of [['climate_station', 'pico', 20], ['climate_station', 'uno', 15], ['shapes', 'esp32c3', 1]]) {
    const { im, r, all } = await image(name, tid), specs = r.registers.join('\n'), names = new Set(); assert.ok(r.registers.length)
    for (const s of all) for (const x of im.have(s).rows) if (x.note && x.sub === undefined && x.file === undefined && /^[\w.]+(\.| \()/.test(x.note)) { const [unit, reg] = x.note.split(/[.\s(+]+/); if (new RegExp(`\\b${reg}\\b\\s*:`).test(specs) && specs.includes(unit)) names.add(x.note) }
    assert.ok(names.size >= many, `${name} ${tid}: ${[...names]}`)
  }
  // Against the ELF file with one instruction that reads each address: ldr r1, [pc, #0]; ldr r0, [r1]; bx lr; nop; .word
  const ask = (at, spec) => { const b = Buffer.from('0149' + '0868' + '7047' + 'c046' + '00000000', 'hex'); b.writeUInt32LE(at, 8); return costs.exchange('disassemble', { first: 0x10000000, last: 0x1000000b, specs: [spec] }, elf('thumb', b, [{ name: '$t', at: 0 }, { name: 'f', at: 0, size: 12, info: 2 }, { name: '$d', at: 8 }])).value.rows }
  const { r } = await image('climate_station', 'pico'), spec = r.registers.find(s => /package \S*RESETS\b/i.test(s)), base = parseInt(/16#([0-9A-F_]+)#/i.exec(/Base\s*:[^;]*;|Import,\s*Address\s*=>[^;]*;/i.exec(spec)[0])[1].replace(/_/g, ''), 16)
  assert.match(ask(base, spec)[1].note, /^Resets\.RESET$/i); assert.equal(ask(0x12345678, spec)[1].note, undefined)
  const odd = 'package Odd is\n   subtype All_Of_Them is Unsigned_32 range 0 .. 16#FFFF_FFFF#;\n   type Many is array (All_Of_Them) of Unsigned_32;\n   Lots : Many with Address => System\'To_Address (16#5000_0000#);\n   One : Unsigned_32 with Address => System\'To_Address (16#6000_0000#);\nend Odd;\n'
  assert.equal(ask(0x50000000, odd)[1].note, undefined); assert.equal(ask(0x60000000, odd)[1].note, 'Odd.One')
})
test('calls, jumps, data and tables', async () => {
  const { list, all } = await image('climate_station', 'pico'), main = list('Main'), call = main.rows.find(r => r.note === 'Climate.Start'); assert.equal(call.name, 'bl'); assert.equal(all[call.sub].address, call.to); assert.ok(call.operands.includes(`0x${call.to.toString(16)}`))
  const words = main.rows.filter(r => r.data), literal = main.rows.find(r => r.name === 'ldr' && r.operands.includes('[pc')); assert.ok(words.length); assert.ok(words.some(r => r.at === literal.to), 'a constant behind the code')
  const start = list('Climate.Start').rows, own = start.concat(main.rows).filter(r => r.note?.startsWith('Climate.') && r.file); assert.ok(own.length); assert.match(own[0].file, /^\/app\/climate/); assert.ok(own[0].line > 0)
  const uno = await image('climate_station', 'uno'); assert.ok(uno.all.every(s => uno.im.have(s).rows.every(r => r.cycles === undefined || r.cycles >= 1 && r.cycles <= 4))); const c = new Map(uno.all.flatMap(s => uno.im.have(s).rows.map(r => [r.name, r.cycles])))
  assert.deepEqual(['push', 'call', 'ret', 'breq', 'brne'].map(n => c.get(n)), [2, 4, 4, undefined, undefined]); assert.ok(main.rows.every(r => r.cycles === undefined))
})
test('calls have names also in a subprogram that calls itself, and beside a table of jumps', async () => {
  const p = project('blink', ['pico'], 'light'); p.docs['main#body'] = `with Board;
procedure Main is
   K : Integer := 9 with Volatile;
   function Down (N : Integer) return Integer with No_Inline;
   function Down (N : Integer) return Integer is (if N <= 0 then K else Down (N - 1) * 3 + Down (N / 2));
   procedure Pick (N : Integer) with No_Inline;
   procedure Pick (N : Integer) is
   begin
      case N is
         when 0 => K := Down (3);
         when 1 => K := K / 7;
         when 2 => Board.Setup;
         when 3 => K := K * K;
         when 4 => K := K - 5;
         when 5 => K := K mod 11;
         when 6 => K := 12345;
         when others => null;
      end case;
   end Pick;
begin
   Board.Setup;
   loop
      Pick (K);
      K := K + Down (K);
   end loop;
end Main;
`
  for (const tid of ['pico', 'uno', 'esp32c3']) {
    const { all, list } = await image('calls', tid, 'light', { ...p, targets: [tid] }), calls = l => l.rows.filter(r => /^(bl|call|rcall|jalr?)$/.test(r.name))
    for (const s of ['Main.Down', 'Main.Pick']) { const l = calls(list(s)); assert.ok(l.some(r => r.note === 'Main.Down' && all[r.sub].title === 'Main.Down' && r.to === all[r.sub].address), `${s} on ${tid}`); assert.deepEqual(l.filter(r => !r.note).map(r => r.operands), [], `${s} on ${tid}`) }
    if (tid === 'esp32c3') assert.ok(list('Main.Pick').rows.some(r => r.name === 'jr' && r.operands !== 'ra'), 'no table of jumps')
  }
})
test('codes that are no instruction are shown as data', () => {
  const show = (kind, hex) => { const b = Buffer.from(hex, 'hex'); return costs.exchange('disassemble', { first: KINDS[kind].base, last: KINDS[kind].base + b.length - 1 }, elf(kind, b, [{ name: KINDS[kind].mark || 'f', at: 0, info: KINDS[kind].mark ? 0 : 2, size: KINDS[kind].mark ? 0 : b.length }])).value.rows.map(r => `${r.name} ${r.operands}${r.data ? ' data' : ''}`) }
  assert.deepEqual(show('thumb', '00de' + '00b1' + '7047'), ['udf #0x0', '.short 0xb100 data', 'bx lr']); assert.deepEqual(show('avr', 'ffff' + '0895'), ['.short 0xffff data', 'ret ']); assert.deepEqual(show('risc_v', '0080' + '0000' + '8280'), ['.short 0x8000 data', 'unimp ', 'ret '])
})
test('the listing as text', async () => {
  const { im, one } = await image('climate_station', 'pico'), t = (await im.text(one('Climate.Start'), 'Raspberry Pi Pico')).split('\n')
  assert.match(t[0], /^Climate\.Start on Raspberry Pi Pico: \d+ instructions, \d+ bytes from 0x1[0-9a-f]{7}$/); assert.ok(t.some(l => /^; climate\.adb:\d+  \S/.test(l))); assert.ok(t.some(l => /^1[0-9a-f]{7}  ([0-9a-f]{2} ){2,4} +\w/.test(l))); assert.ok(t.some(l => /\(inlined: Climate\.Start › /.test(l))); assert.ok(t.every(l => l === l.trimEnd()))
})
test('tasks have listings too, and the runtime has no lines', async () => {
  const { im, all, of } = await image('two_tasks', 'pico', 'light-tasking'), tasks = [...of].filter(([, d]) => d.task).flatMap(([, d]) => d.own); assert.ok(tasks.length); for (const s of tasks) assert.ok(im.have(s).groups.some(g => line(im, g)), s.title)
  const s = all.find(x => /^system__bb__threads__queues__/.test(x.name) && x.size > 20); assert.ok(im.have(s).groups.every(g => g.data || !g.chain.length)); assert.ok(im.have(s).rows.length > 5)
})
