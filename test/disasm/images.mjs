// SPDX-License-Identifier: AGPL-3.0-or-later
// Builds programs with the compiler of the IDE, for check.mjs: every sample for each board that runs it, the programs of test/costs, and for each
// board one ELF file with the whole runtime library, needed or not, together with GCC's and the C library.
//   node test/disasm/images.mjs FOLDER      -> FOLDER/<name>.elf
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project } from '../helpers.mjs'
import { program as example } from '../costs/programs.mjs'
import { load, pool } from '../../experiments/browser-compiler/node-pool.mjs'
import { build, kitFor, KITS } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { program } from '../../src/platform/program.js'

const dir = fileURLToPath(new URL('../../compiler', import.meta.url))
const IMAGES = [
  ...['blink', 'climate_station', 'spike1_pico'].map(n => [n, 'pico', 'light']), ['blink', 'uno', 'light'], ['climate_station', 'uno', 'light'], ['blink', 'esp32c3', 'light'],
  ...['blink', 'climate_station', 'two_tasks'].map(n => [n, 'pico', 'light-tasking']),
]
const EXAMPLES = [...['pico', 'uno', 'esp32c3'].map(t => ['figures', t, 'light']), ...['pico', 'esp32c3'].map(t => ['shapes', t, 'light']), ['turns', 'pico', 'light-tasking'], ['jobs', 'pico', 'light-tasking']]
/** Names of the symbols an archive defines, from its index: a count, as many offsets, then the names, each with a zero behind it. */
function defined(archive) {
  const n = new DataView(archive.buffer, archive.byteOffset).getUint32(68), size = +new TextDecoder().decode(archive.subarray(56, 66))
  return [...new Set(new TextDecoder().decode(archive.subarray(72 + 4 * n, 68 + size)).split('\0').slice(0, n))]
}
/** Everything the libraries of a kit hold. Nothing runs this program: names that nobody defines stay zero, and what does not fit is ignored. */
async function whole(kit, library, exec) {
  const b = KITS[kit], libs = b.libs.filter(f => library.get(f)), wanted = libs.filter(f => /libgna(t|rl)\.a$/.test(f)).flatMap(f => defined(library.get(f)))
  const r = await exec('ld.lld', [...wanted.map(s => `--undefined=${s}`), '--no-gc-sections', '--noinhibit-exec', '--unresolved-symbols=ignore-all', '--allow-multiple-definition', '--error-limit=0', '--no-warnings',
    `-Ttext=${{ pico: '0x10000000', uno: '0', esp32c3: '0x40380000' }[b.board]}`, '--lto-O2', '-mllvm', '-enable-tbaa=false', `-plugin-opt=mcpu=${b.cpu}`, '--whole-archive', ...libs, '-o', '/main.elf'], {}, ['/main.elf'])
  if (!r.files['/main.elf']) throw new Error(`${kit}: ${(r.trap || r.out).slice(0, 2000)}`); return r.files['/main.elf']
}
/** each(name, board, elf) for every image, one after the other. samples: only the projects that come with the IDE */
export async function images(each, { samples = false } = {}) {
  const modules = await load(dir), kits = new Map()
  const kit = async k => { if (!kits.has(k)) { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); kits.set(k, { library, ...await pool(dir, Object.fromEntries(library.map), 2, modules) }) } return kits.get(k) }
  try {
    for (const [make, l] of [[project, IMAGES], [example, samples ? [] : EXAMPLES]]) for (const [name, tid, profile] of l) {
      const k = kitFor(tid, profile), { library, exec } = await kit(k), p = make === project ? project(name, [tid], profile) : example(name, tid, profile)
      await each(`${name}-${tid}${profile === 'light' ? '' : '-tasking'}`, tid, (await build({ kit: k, ...program(p, tid), library, exec })).elf)
    }
    if (!samples) for (const k of ['pico', 'pico-tasking', 'uno', 'esp32c3']) { const { library, exec } = await kit(k); await each(`library-${k}`, KITS[k].board, await whole(k, library, exec)) }
  } finally { for (const k of kits.values()) k.close() }
}
if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const out = process.argv[2]; if (!out) { console.error('usage: node test/disasm/images.mjs FOLDER'); process.exit(2) }
  fs.mkdirSync(out, { recursive: true }); await images((name, _, elf) => { fs.writeFileSync(`${out}/${name}.elf`, elf); console.log(name, elf.length) })
}
