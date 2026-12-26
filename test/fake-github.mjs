// SPDX-License-Identifier: AGPL-3.0-or-later
// A pretended GitHub with an index and a few made-up crates, for tests without a network.
import { createHash } from 'node:crypto'
export const RAW = 'https://raw.githubusercontent.com/', INDEX = RAW + 'test/index/0000000000000000000000000000000000000001/'
export const sha = t => createHash('sha1').update(`blob ${Buffer.byteLength(t)}\0`).update(t).digest('hex')
const commit = (name, version) => createHash('sha1').update(name + version).digest('hex')
const manifest = (name, version, more = '') => `name = "${name}"\nversion = "${version}"\ndescription = "Made-up crate ${name}"\nlicenses = "MIT"\nauthors = ["Jane Doe"]\nmaintainers = ["Jane Doe <jane@example.com>"]\nmaintainers-logins = ["jane"]\n${more}\n[origin]\nurl = "git+https://github.com/made-up/${name}.git"\ncommit = "${commit(name, version)}"\n`
const gpr = (name, body = 'for Source_Dirs use ("src");') => `project ${name} is\n   ${body}\nend ${name};\n`
const needs = (...l) => l.map(d => `[[depends-on]]\n${d}\n`).join('')
/** crate: { version: { more, files } } */
export const CRATES = {
  littlefs: { '1.0.0': { more: needs('bits = "^1.0"'), files: {
    'littlefs.gpr': gpr('Littlefs'), 'README.md': 'made up', 'tests/src/test.adb': 'not part of it',
    'src/littlefs.ads': 'with Bits;\npackage Littlefs is\n   --  Counts the blocks of a file.\n   function Blocks (Size : Natural) return Natural;\n   Mask : constant Bits.Word := 7;\nend Littlefs;\n',
    'src/littlefs.adb': 'package body Littlefs is\n   function Blocks (Size : Natural) return Natural is\n     ((Size + 511) / 512);\nend Littlefs;\n' } } },
  bits: {
    '1.0.0': { files: { 'bits.gpr': gpr('Bits'), 'src/bits.ads': 'package Bits with Pure is\n   type Word is mod 2 ** 8;\nend Bits;\n' } },
    '1.2.0': { files: { 'bits.gpr': gpr('Bits'), 'src/bits.ads': 'package Bits with Pure is\n   type Word is mod 2 ** 16;\n   Newer : constant Word := 12;\nend Bits;\n' } },
    '2.0.0': { files: { 'bits.gpr': gpr('Bits'), 'src/bits.ads': 'package Bits with Pure is\n   type Word is mod 2 ** 32;\nend Bits;\n' } } },
  streamer: { '0.3.0': { files: { 'streamer.gpr': gpr('Streamer'), 'src/streamer.ads': 'with Ada.Streams;\npackage Streamer is\n   subtype Byte is Ada.Streams.Stream_Element;\nend Streamer;\n' } } },
  with_c: { '1.0.0': { files: { 'with_c.gpr': gpr('With_C', 'for Languages use ("Ada", "C");\n   for Source_Dirs use ("src");'), 'src/with_c.ads': 'package With_C is\nend With_C;\n', 'src/helper.c': 'int x;\n' } } },
  old_friend: { '1.0.0': { more: needs('bits = "~2.0"'), files: { 'old_friend.gpr': gpr('Old_Friend'), 'src/old_friend.ads': 'package Old_Friend is\nend Old_Friend;\n' } } },
}
export const catalogue = { indexes: [{ name: 'Alire', commit: INDEX.split('/').at(-2), raw: INDEX }], crates: Object.entries(CRATES).map(([n, v]) => ({ n, d: `Made-up crate ${n}`, t: ['embedded'], l: 'MIT', v: Object.keys(v).reverse() })).concat({ n: 'cortex_m', d: 'Made-up drivers', l: 'MIT', v: ['1.0.0'] }).sort((a, b) => a.n < b.n ? -1 : 1) }
/** What the pretended GitHub sends for an address. The repositories of "fork" have the same crates with one more constant. -> { status, body, headers } */
export function answer(url) {
  if (url.startsWith(INDEX)) { const m = /^index\/\w\w\/(\w+)\/\1-(.+)\.toml$/.exec(decodeURIComponent(url.slice(INDEX.length))), r = CRATES[m?.[1]]?.[m[2]]; return r ? { status: 200, body: manifest(m[1], m[2], r.more) } : { status: 404, body: '' } }
  const t = /^https:\/\/api\.github\.com\/repos\/(made-up|fork)\/(\w+)\/git\/trees\/(\w+)\?recursive=1$/.exec(url), f = !t && /^https:\/\/raw\.githubusercontent\.com\/(made-up|fork)\/(\w+)\/(\w+)\/(.+)$/.exec(url), [, owner, name, ref, file] = t || f || []
  let files = Object.entries(CRATES[name] || {}).find(([v]) => commit(name, v) === ref)?.[1].files
  if (files && owner === 'fork') files = Object.fromEntries(Object.entries(files).map(([p, x]) => [p, p.endsWith('.ads') ? x.replace(/^end Bits;/m, '   Forked : constant := 1;\nend Bits;') : x]))
  if (files && t) return { status: 200, body: JSON.stringify({ sha: ref, truncated: false, tree: Object.entries(files).map(([path, x]) => ({ path, type: 'blob', mode: '100644', sha: sha(x), size: x.length })) }) }
  return files?.[file] !== undefined ? { status: 200, body: files[file] } : { status: 404, body: '' }
}
