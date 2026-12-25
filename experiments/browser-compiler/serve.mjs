// SPDX-License-Identifier: AGPL-3.0-or-later
// node serve.mjs [PORT]: the page in web/ on this computer. Behaves like GitHub Pages: no special headers.
import { createServer } from 'node:http'
import { readFile } from 'node:fs/promises'
import { extname, join, normalize } from 'node:path'
const root = new URL('./web/', import.meta.url).pathname, types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json' }, port = +process.argv[2] || 8020
createServer(async (q, r) => { const p = normalize(decodeURIComponent(q.url.split('?')[0])); try { const b = await readFile(join(root, p.endsWith('/') ? p + 'index.html' : p)); r.writeHead(200, { 'content-type': types[extname(p) || '.html'] || 'application/octet-stream', 'content-length': b.length }); r.end(b) } catch { r.writeHead(404); r.end() } }).listen(port, '127.0.0.1', () => console.log(`http://127.0.0.1:${port}/`))
