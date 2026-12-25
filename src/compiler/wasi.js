// SPDX-License-Identifier: AGPL-3.0-or-later
// The part of WASI preview 1 a compiler needs, over files kept in memory.
// Runs unchanged in a browser's worker and in Node.

const E = { OK: 0, BADF: 8, EXIST: 20, INVAL: 28, ISDIR: 31, NOENT: 44, NOSYS: 52, NOTDIR: 54 }
const DIR = 3, FILE = 4, CHAR = 2, enc = new TextEncoder(), dec = new TextDecoder()
class Exit { constructor(code) { this.code = code } }

/** Files by absolute path. `base` is shared and never written, so that many runs can use one library. */
export class Files {
  constructor(base = null) { this.base = base; this.map = new Map(); this.dirs = new Set(['/']) }
  static norm(p) { const r = []; for (const s of p.split('/')) if (s === '..') r.pop(); else if (s && s !== '.') r.push(s); return '/' + r.join('/') }
  get(p) { const f = this.map.get(p); return f !== undefined ? f : this.base?.get(p) ?? null }
  set(p, data) {
    this.map.set(p, typeof data === 'string' ? enc.encode(data) : data)
    for (let i = p.lastIndexOf('/'); i > 0; i = p.lastIndexOf('/', i - 1)) { const d = p.slice(0, i); if (this.dirs.has(d)) break; this.dirs.add(d) }
  }
  delete(p) { if (this.get(p) === null) return false; if (this.base?.get(p)) this.map.set(p, null); else this.map.delete(p); return true }
  isDir(p) { return this.dirs.has(p) || !!this.base?.isDir(p) }
  text(p) { const f = this.get(p); return f && dec.decode(f) }
  list(p) {                                        // names in a directory
    const pre = p === '/' ? '/' : p + '/', out = new Map()
    for (const s of [this.base, this]) if (s) {
      for (const k of s.map.keys()) if (k.startsWith(pre)) { const n = k.slice(pre.length); if (!n.includes('/')) this.get(k) ? out.set(n, FILE) : out.delete(n) }
      for (const k of s.dirs) if (k !== p && k.startsWith(pre)) { const n = k.slice(pre.length); if (n && !n.includes('/')) out.set(n, DIR) }
    }
    return [...out]
  }
}

/** Run a command. Returns { code, out, memory } with everything it printed. */
export function run(module, args, files, env = {}) {
  let mem, view, u8; const printed = [], envs = Object.entries(env).map(([k, v]) => `${k}=${v}`)
  const fresh = () => { if (u8?.buffer !== mem.buffer) { u8 = new Uint8Array(mem.buffer); view = new DataView(mem.buffer) } }
  const fds = [{ tty: 0 }, { tty: 1 }, { tty: 2 }, { dir: '/' }]
  const str = (p, n) => dec.decode(u8.slice(p, p + n))
  const at = (fd, p, n) => { const s = str(p, n); return Files.norm(s[0] === '/' ? s : fds[fd].dir + '/' + s) }
  const open = fd => { const f = fds[fd]; return f && !f.closed ? f : null }
  const strings = (list, ptrs, buf) => { for (const s of list) { view.setUint32(ptrs, buf, true); ptrs += 4; const b = enc.encode(s + '\0'); u8.set(b, buf); buf += b.length } return E.OK }
  const sizes = (list, n, size) => { view.setUint32(n, list.length, true); view.setUint32(size, list.reduce((s, x) => s + enc.encode(x).length + 1, 0), true); return E.OK }
  const ino = p => { let h = 7n; for (const c of p) h = (h * 131n + BigInt(c.codePointAt(0))) & 0xffffffffffffffn; return h }
  const stat = (buf, path, type, size) => { u8.fill(0, buf, buf + 64); view.setBigUint64(buf + 8, path ? ino(path) : 0n, true); view.setUint8(buf + 16, type); view.setBigUint64(buf + 24, 1n, true); view.setBigUint64(buf + 32, BigInt(size), true); return E.OK }
  // An open file: contents grow in place, and are stored back when it is closed.
  const grow = (f, n) => { if (n > f.buf.length) { const b = new Uint8Array(Math.max(n, f.buf.length * 2, 4096)); b.set(f.buf.subarray(0, f.size)); f.buf = b } }
  const store = f => { if (f.dirty) { files.set(f.path, f.buf.slice(0, f.size)); f.dirty = false } }
  const read = (f, iov, n, pos) => { let done = 0; for (let i = 0; i < n; i++) { const p = view.getUint32(iov + 8 * i, true), len = Math.min(view.getUint32(iov + 8 * i + 4, true), f.size - pos - done); if (len <= 0) break; u8.set(f.buf.subarray(pos + done, pos + done + len), p); done += len } return done }
  const write = (f, iov, n, pos) => {
    let done = 0
    for (let i = 0; i < n; i++) {
      const p = view.getUint32(iov + 8 * i, true), len = view.getUint32(iov + 8 * i + 4, true)
      if (f.tty) printed.push(u8.slice(p, p + len)); else { grow(f, pos + done + len); f.buf.set(u8.subarray(p, p + len), pos + done); f.size = Math.max(f.size, pos + done + len); f.dirty = true; f.own = true }
      done += len
    }
    return done
  }
  const find = path => { for (const f of fds) if (f?.path === path && f.dirty && !f.closed) store(f); return files.get(path) }
  const wasi = {
    args_sizes_get: (n, s) => sizes(args, n, s), args_get: (p, b) => strings(args, p, b),
    environ_sizes_get: (n, s) => sizes(envs, n, s), environ_get: (p, b) => strings(envs, p, b),
    clock_res_get: (id, p) => { view.setBigUint64(p, 1000000n, true); return E.OK },
    clock_time_get: (id, _, p) => { view.setBigUint64(p, BigInt(Math.round((id ? performance.now() : Date.now()) * 1000)) * 1000n, true); return E.OK },
    random_get: (p, n) => { for (let i = 0; i < n; i += 65536) crypto.getRandomValues(u8.subarray(p + i, p + Math.min(n, i + 65536))); return E.OK },
    proc_exit: code => { throw new Exit(code) }, sched_yield: () => E.OK, poll_oneoff: () => E.NOSYS,
    fd_prestat_get: (fd, p) => { if (fd !== 3) return E.BADF; view.setUint32(p, 0, true); view.setUint32(p + 4, 1, true); return E.OK },
    fd_prestat_dir_name: (fd, p) => { u8[p] = 47; return E.OK },
    fd_fdstat_get: (fd, p) => { const f = open(fd); if (!f) return E.BADF; u8.fill(0, p, p + 24); u8[p] = f.dir ? DIR : f.path ? FILE : CHAR; view.setUint16(p + 2, f.append ? 1 : 0, true); view.setBigUint64(p + 8, 0x1fffffffn, true); view.setBigUint64(p + 16, 0x1fffffffn, true); return E.OK },
    fd_fdstat_set_flags: (fd, v) => { const f = open(fd); if (!f) return E.BADF; f.append = !!(v & 1); return E.OK },
    fd_filestat_get: (fd, p) => { const f = open(fd); return !f ? E.BADF : f.dir ? stat(p, f.dir, DIR, 0) : f.path ? stat(p, f.path, FILE, f.size) : stat(p, '', CHAR, 0) },
    fd_filestat_set_size: (fd, n) => { const f = open(fd); if (!f?.path) return E.BADF; n = Number(n); grow(f, n); if (!f.own) { f.buf = f.buf.slice(); f.own = true } if (n < f.size) f.buf.fill(0, n, f.size); f.size = n; f.dirty = true; return E.OK },
    fd_filestat_set_times: () => E.OK, path_filestat_set_times: () => E.OK, fd_advise: () => E.OK, fd_allocate: () => E.OK, fd_sync: () => E.OK, fd_datasync: () => E.OK,
    fd_close: fd => { const f = open(fd); if (!f) return E.BADF; if (f.path) store(f); f.closed = true; return E.OK },
    fd_seek: (fd, off, whence, p) => { const f = open(fd); if (!f) return E.BADF; if (!f.path) return 70; f.pos = Number(off) + (whence === 0 ? 0 : whence === 1 ? f.pos : f.size); view.setBigUint64(p, BigInt(f.pos), true); return E.OK },
    fd_tell: (fd, p) => { const f = open(fd); if (!f?.path) return E.BADF; view.setBigUint64(p, BigInt(f.pos), true); return E.OK },
    fd_read: (fd, iov, n, p) => { const f = open(fd); if (!f) return E.BADF; if (f.dir) return E.ISDIR; let d = 0; if (f.path) { d = read(f, iov, n, f.pos); f.pos += d } view.setUint32(p, d, true); return E.OK },
    fd_pread: (fd, iov, n, off, p) => { const f = open(fd); if (!f?.path) return E.BADF; view.setUint32(p, read(f, iov, n, Number(off)), true); return E.OK },
    fd_write: (fd, iov, n, p) => { const f = open(fd); if (!f || f.dir) return E.BADF; if (f.path && !f.own) { f.buf = f.buf.slice(); f.own = true } const d = write(f, iov, n, f.append ? f.size : f.pos); if (f.path) f.pos = f.append ? f.size : f.pos + d; view.setUint32(p, d, true); return E.OK },
    fd_pwrite: (fd, iov, n, off, p) => { const f = open(fd); if (!f?.path) return E.BADF; if (!f.own) { f.buf = f.buf.slice(); f.own = true } view.setUint32(p, write(f, iov, n, Number(off)), true); return E.OK },
    fd_renumber: (a, b) => { if (!open(a)) return E.BADF; fds[b] = fds[a]; fds[a] = { closed: true }; return E.OK },
    fd_readdir: (fd, p, len, cookie, used) => {
      const f = open(fd); if (!f?.dir) return E.NOTDIR
      f.list ||= [['.', DIR], ['..', DIR], ...files.list(f.dir)]; let o = 0
      for (let i = Number(cookie); i < f.list.length && o < len; i++) {
        const name = enc.encode(f.list[i][0]), b = new Uint8Array(24 + name.length), v = new DataView(b.buffer)
        v.setBigUint64(0, BigInt(i + 1), true); v.setUint32(16, name.length, true); b[20] = f.list[i][1]; b.set(name, 24)
        const k = Math.min(b.length, len - o); u8.set(b.subarray(0, k), p + o); o += k
      }
      view.setUint32(used, o, true); return E.OK
    },
    path_filestat_get: (fd, _, p, n, buf) => { const path = at(fd, p, n), f = find(path); return f ? stat(buf, path, FILE, f.length) : files.isDir(path) ? stat(buf, path, DIR, 0) : E.NOENT },
    path_open: (fd, _, p, n, oflags, rights, __, flags, out) => {
      const path = at(fd, p, n); let f = find(path); const isDir = !f && files.isDir(path)
      if (isDir) { if (oflags & 1 && oflags & 4) return E.EXIST; fds.push({ dir: path }); view.setUint32(out, fds.length - 1, true); return E.OK }
      if (oflags & 2) return f ? E.NOTDIR : E.NOENT
      if (!f && !(oflags & 1)) return E.NOENT
      if (f && oflags & 1 && oflags & 4) return E.EXIST
      const made = !f || oflags & 8; if (made) { f = new Uint8Array(0); files.set(path, f) }
      fds.push({ path, buf: f, size: f.length, pos: 0, append: !!(flags & 1), own: !!made }); view.setUint32(out, fds.length - 1, true); return E.OK
    },
    path_create_directory: (fd, p, n) => { const d = at(fd, p, n); if (files.isDir(d)) return E.EXIST; files.dirs.add(d); return E.OK },
    path_remove_directory: (fd, p, n) => files.dirs.delete(at(fd, p, n)) ? E.OK : E.NOENT,
    path_unlink_file: (fd, p, n) => files.delete(at(fd, p, n)) ? E.OK : E.NOENT,
    path_rename: (fd, p, n, fd2, p2, n2) => { const a = at(fd, p, n), f = find(a); if (!f) return E.NOENT; const b = at(fd2, p2, n2); files.set(b, f); files.delete(a); for (const o of fds) if (o?.path === a) o.path = b; return E.OK },
    path_link: () => E.NOSYS, path_symlink: () => E.NOSYS, path_readlink: () => E.INVAL,
  }
  const traced = Object.fromEntries(Object.entries(wasi).map(([k, f]) => [k, (...a) => { fresh(); return f(...a) }]))
  const imports = {}
  for (const i of WebAssembly.Module.imports(module)) (imports[i.module] ||= {})[i.name] = (i.module === 'wasi_snapshot_preview1' && traced[i.name]) || (() => { throw new Error(`${i.module}.${i.name} is not provided`) })
  const inst = new WebAssembly.Instance(module, imports); mem = inst.exports.memory; let code = 0, trap = null
  try { inst.exports._start() } catch (e) { if (e instanceof Exit) code = e.code; else { code = 134; trap = e } }
  for (const f of fds) if (f.path && !f.closed) store(f)
  const all = new Uint8Array(printed.reduce((s, b) => s + b.length, 0)); let o = 0; for (const b of printed) { all.set(b, o); o += b.length }
  return { code, trap, out: dec.decode(all), memory: mem.buffer.byteLength }
}
