// SPDX-License-Identifier: AGPL-3.0-or-later
// Static server for the click dummy. node tools/serve.mjs [port]
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..'), port = +process.argv[2] || 8137
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.woff2': 'font/woff2', '.png': 'image/png', '.gz': 'application/gzip' }
http.createServer((q, r) => {
  let name; try { name = decodeURIComponent(new URL(q.url, 'http://x').pathname) } catch { r.writeHead(400).end(); return }
  const f = path.join(root, name.endsWith('/') ? name + 'index.html' : name)
  if (!f.startsWith(root + path.sep) || !fs.existsSync(f) || !fs.statSync(f).isFile()) { r.writeHead(404).end('Not found'); return }
  r.writeHead(200, { 'content-type': (t => /^text|json/.test(t) ? t + '; charset=utf-8' : t)(TYPES[path.extname(f)] || 'text/plain'), 'content-length': fs.statSync(f).size, 'cache-control': 'no-store' }); fs.createReadStream(f).pipe(r)
}).listen(port, '127.0.0.1', () => console.log(`Ada Machine IDE: http://localhost:${port}/`))
