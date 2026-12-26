// SPDX-License-Identifier: AGPL-3.0-or-later
// Static server for the click dummy. node tools/serve.mjs [port] [--offline]
// With --offline browsers keep a copy, as they do of the published site, and show changes only after "Update". Without it they show every change at once.
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import { ROOT as root, listing, NONE } from './site.mjs'
const offline = process.argv.includes('--offline'), port = +process.argv.slice(2).find(a => /^\d+$/.test(a)) || 8137
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.mjs': 'text/javascript', '.css': 'text/css', '.json': 'application/json', '.webmanifest': 'application/manifest+json', '.woff2': 'font/woff2', '.png': 'image/png', '.gz': 'application/gzip' }
const type = f => (t => /^text|json/.test(t) ? t + '; charset=utf-8' : t)(TYPES[path.extname(f)] || 'text/plain')
http.createServer((q, r) => {
  let name; try { name = decodeURIComponent(new URL(q.url, 'http://x').pathname) } catch { r.writeHead(400).end(); return }
  if (name === '/files.json') { r.writeHead(200, { 'content-type': type(name), 'cache-control': 'no-store' }).end(JSON.stringify(offline ? listing() : NONE)); return }
  const f = path.join(root, name.endsWith('/') ? name + 'index.html' : name)
  if (!f.startsWith(root + path.sep) || !fs.existsSync(f) || !fs.statSync(f).isFile()) { r.writeHead(404).end('Not found'); return }
  r.writeHead(200, { 'content-type': type(f), 'content-length': fs.statSync(f).size, 'cache-control': 'no-store' }); fs.createReadStream(f).pipe(r)
}).listen(port, '127.0.0.1', () => console.log(`Ada Machine IDE: http://localhost:${port}/`))
