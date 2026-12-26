// SPDX-License-Identifier: AGPL-3.0-or-later
// A pretended GitHub with an index and a few made-up crates, one of them on a pretended gitlab.com, for tests without a network.
import { createHash } from 'node:crypto'
export const RAW = 'https://raw.githubusercontent.com/', INDEX = RAW + 'test/index/0000000000000000000000000000000000000001/'
export const sha = t => createHash('sha1').update(`blob ${Buffer.byteLength(t)}\0`).update(t).digest('hex')
const commit = (name, version) => createHash('sha1').update(name + version).digest('hex')
const GROUPS = 'made-up/small/crates', GITLAB = `https://gitlab.com/api/v4/projects/${encodeURIComponent(GROUPS + '/')}`
const manifest = (name, version, more = '', gitlab = false) => `name = "${name}"\nversion = "${version}"\ndescription = "Made-up crate ${name}"\nlicenses = "MIT"\nauthors = ["Jane Doe"]\nmaintainers = ["Jane Doe <jane@example.com>"]\nmaintainers-logins = ["jane"]\n${more}\n[origin]\nurl = "git+https://${gitlab ? `gitlab.com/${GROUPS}` : 'github.com/made-up'}/${name}.git"\ncommit = "${commit(name, version)}"\n`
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
  framing: { '1.0.0': { gitlab: true, more: needs('bits = "^1.0"'), files: {
    'framing.gpr': gpr('Framing'), ...Object.fromEntries(Array.from({ length: 210 }, (_, i) => [`docs/${i}.md`, `made up ${i}`])),
    'src/framing.ads': 'with Bits;\npackage Framing is\n   Limit : constant Bits.Word := 192;\nend Framing;\n' } } },
  old_friend: { '1.0.0': { more: needs('bits = "~2.0"'), files: { 'old_friend.gpr': gpr('Old_Friend'), 'src/old_friend.ads': 'package Old_Friend is\nend Old_Friend;\n' } } },
}
export const catalogue = { indexes: [{ name: 'Alire', commit: INDEX.split('/').at(-2), raw: INDEX }], crates: Object.entries(CRATES).map(([n, v]) => ({ n, d: `Made-up crate ${n}`, ...(Object.values(v)[0].gitlab && { h: 'gitlab.com' }), t: ['embedded'], l: 'MIT', v: Object.keys(v).reverse() })).concat({ n: 'cortex_m', d: 'Made-up drivers', l: 'MIT', v: ['1.0.0'] }).sort((a, b) => a.n < b.n ? -1 : 1) }
/** GitLab's API: lists in pages without sizes, and files by their name in git. */
function gitlab(url, rest) {
  const [, name, what, id] = /^(\w+)\/repository\/(tree|blobs)(?:\/(\w+)\/raw)?$/.exec(rest.split('?')[0]) || [], q = url.searchParams, all = Object.entries(CRATES[name] || {}).filter(([, r]) => r.gitlab)
  if (what === 'blobs') { const text = all.flatMap(([, r]) => Object.values(r.files)).find(x => sha(x) === id); return text === undefined ? { status: 404, body: '' } : { status: 200, body: text } }
  const files = all.find(([v]) => commit(name, v) === q.get('ref'))?.[1].files, page = +(q.get('page') || 1), size = +(q.get('per_page') || 20); if (!files || q.get('recursive') !== 'true') return { status: 404, body: '{"message":"404 Tree Not Found"}' }
  return { status: 200, body: JSON.stringify([{ id: sha('src'), name: 'src', type: 'tree', path: 'src', mode: '040000' }, ...Object.entries(files).map(([path, x]) => ({ id: sha(x), name: path.split('/').at(-1), type: 'blob', path, mode: '100644' }))].slice((page - 1) * size, page * size)) }
}
/** What the pretended GitHub sends for an address. The repositories of "fork" have the same crates with one more constant. -> { status, body, headers } */
export function answer(url) {
  if (url.startsWith(INDEX)) { const m = /^index\/\w\w\/(\w+)\/\1-(.+)\.toml$/.exec(decodeURIComponent(url.slice(INDEX.length))), r = CRATES[m?.[1]]?.[m[2]]; return r ? { status: 200, body: manifest(m[1], m[2], r.more, r.gitlab) } : { status: 404, body: '' } }
  if (url.startsWith(GITLAB)) return gitlab(new URL(url), url.slice(GITLAB.length))
  const t = /^https:\/\/api\.github\.com\/repos\/(made-up|fork)\/(\w+)\/git\/trees\/(\w+)\?recursive=1$/.exec(url), f = !t && /^https:\/\/raw\.githubusercontent\.com\/(made-up|fork)\/(\w+)\/(\w+)\/(.+)$/.exec(url), [, owner, name, ref, file] = t || f || []
  let files = Object.entries(CRATES[name] || {}).find(([v]) => commit(name, v) === ref)?.[1].files
  if (files && owner === 'fork') files = Object.fromEntries(Object.entries(files).map(([p, x]) => [p, p.endsWith('.ads') ? x.replace(/^end Bits;/m, '   Forked : constant := 1;\nend Bits;') : x]))
  if (files && t) return { status: 200, body: JSON.stringify({ sha: ref, truncated: false, tree: Object.entries(files).map(([path, x]) => ({ path, type: 'blob', mode: '100644', sha: sha(x), size: x.length })) }) }
  return files?.[file] !== undefined ? { status: 200, body: files[file] } : { status: 404, body: '' }
}
