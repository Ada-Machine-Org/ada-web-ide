// SPDX-License-Identifier: AGPL-3.0-or-later
// Crates from Alire indexes: fetches what the Ada module "alire" asks for, and keeps it in this browser.
// Nothing here runs by itself: the page calls solve() and source() only after the person asked for a crate.
import { load } from '../core/ada.js'
import { SPACE } from '../core/edition.js'

/** Something the person has to know: title-less text. kind: 'offline', 'limit', 'gone', 'conflict', 'refused', 'changed', 'missing' */
export class AlireError extends Error { constructor(kind, message, crate = null) { super(message); this.kind = kind; this.crate = crate } }

// What the browser's compiler is, whichever name a crate gives it. Provers and build tools are not needed to compile.
const GNAT = '16.1.0', OWN = '0.1.0-dev', TOOLS = ['gnatprove', 'gprbuild', 'gnatdoc', 'gnatcov', 'gnattest', 'gnatpp', 'gnatformat', 'gnatcheck']
export const compilers = Object.fromEntries(['gnat', 'gnat_native', 'gnat_arm_elf', 'gnat_avr_elf', 'gnat_riscv64_elf'].map(n => [n, GNAT]))

/** Files kept between visits. Without IndexedDB they last as long as the page. */
export class Store {
  constructor(name = `${SPACE}-crates`) { this.name = name; this.memory = new Map() }
  open() { return this.db ||= new Promise((ok, no) => { const r = indexedDB.open(this.name, 1); r.onupgradeneeded = () => r.result.createObjectStore('files'); r.onsuccess = () => ok(r.result); r.onerror = () => no(r.error); r.onblocked = () => no(new Error('blocked')) }).catch(() => null) }
  async run(mode, f) { const db = await this.open(); if (!db) return undefined; return new Promise((ok, no) => { const t = db.transaction('files', mode), r = f(t.objectStore('files')); t.oncomplete = () => ok(r.result); t.onabort = t.onerror = () => no(t.error) }) }
  async get(key) { return this.memory.get(key) ?? await this.run('readonly', s => s.get(key)).catch(() => undefined) }
  /** How much is kept, without reading all of it at once */
  async sizes() { const n = { files: 0, size: 0 }; await this.run('readonly', s => { const r = s.openCursor(); r.addEventListener('success', () => { const c = r.result; if (!c) return; n.files++; n.size += c.value?.byteLength ?? JSON.stringify(c.value)?.length ?? 0; c.continue() }); return r }); return n }
  async clear() { this.memory.clear(); await this.run('readwrite', s => s.clear()) }
  async put(key, value) { this.memory.set(key, value); await this.run('readwrite', s => s.put(value, key)).catch(() => {}) }   // full or blocked: the memory has it
}

const dec = new TextDecoder(), strict = new TextDecoder('utf-8', { fatal: true }), latin = new TextDecoder('latin1')
const textOf = b => { try { return strict.decode(b) } catch { return latin.decode(b) } }
const PAGE = 100, PAGES = 100      // GitLab lists at most so many files at once; repositories with more pages are refused
/** Who has the sources of a release, for people. */
export const hostOf = release => release.origin.host === 'gitlab.com' ? 'gitlab.com' : 'GitHub'
const path = p => p.split('/').map(encodeURIComponent).join('/')
/** At most n of the jobs at a time. */
async function each(list, n, f) { const l = [...list.entries()]; let failed = false; await Promise.all(Array.from({ length: n }, async () => { while (l.length && !failed) try { await f(...l.shift().reverse()) } catch (e) { failed = true; throw e } })) }

export class Alire {
  /** catalogue() -> data/crates.json; own: { crate: version } the IDE brings along; get: fetch */
  constructor({ catalogue, store = new Store(), get = (...a) => fetch(...a), own = {} }) { this.catalogue = catalogue; this.store = store; this.get = get; this.own = own }
  ready() { return this.loading ||= Promise.all([load('alire'), this.catalogue()]).then(([m, c]) => { m.call('open', c); this.module = m; this.indexes = c.indexes; return m }).catch(e => { this.loading = null; throw e }) }
  async search(text, limit = 30) { return (await this.ready()).call('search', { text, limit }) }

  async download(url, what, crate) {
    const host = new URL(url).host === 'gitlab.com' ? 'gitlab.com' : 'GitHub'; let r; try { r = await this.get(url, { credentials: 'omit', referrerPolicy: 'no-referrer' }) } catch { throw new AlireError('offline', `${host} cannot be reached. Check the connection and try again.`, crate) }
    if (r.ok) return new Uint8Array(await r.arrayBuffer())
    if (r.status === 429 && host === 'gitlab.com') throw new AlireError('limit', 'gitlab.com answers no more questions from this internet address for now. Try again in an hour. Files that were loaded once are kept.', crate)
    if (r.status === 429 || (r.status === 403 && r.headers.get('x-ratelimit-remaining') === '0')) {
      const t = +r.headers.get('x-ratelimit-reset'), at = t && new Date(t * 1000).toLocaleTimeString('en', { hour: '2-digit', minute: '2-digit', hour12: false })
      throw new AlireError('limit', `GitHub answers only 60 such questions an hour from one internet address. Try again ${at ? 'after ' + at : 'later'}. Crates that were loaded once are kept.`, crate)
    }
    throw new AlireError(r.status === 404 ? 'gone' : 'offline', r.status === 404 ? `${host} does not have ${what} any more.` : `${host} answered with error ${r.status} for ${what}. Try again later.`, crate)
  }
  /** From the store, else from the network unless that is not wanted. make(bytes) -> what is kept. */
  async kept(key, url, what, crate, online, make) {
    const had = await this.store.get(key); if (had !== undefined) return had
    if (!online) throw new AlireError('missing', `The sources of ${crate} are not in this browser.`, crate)
    const v = make(await this.download(url, what, crate)); await this.store.put(key, v); return v
  }

  /** All files of a release's repository: [{ path, type, sha, size }], without sizes from GitLab. */
  async list(o, what, crate, online, no) {
    const key = `tree:${o.tree}`, had = await this.store.get(key), host = hostOf({ origin: o }); if (had !== undefined) return had
    if (!online) throw new AlireError('missing', `The sources of ${crate} are not in this browser.`, crate)
    const ask = async url => { let t; try { t = JSON.parse(dec.decode(await this.download(url, what, crate))) } catch (e) { if (e instanceof AlireError) throw e } const l = host === 'GitHub' ? t?.tree : t; if (!Array.isArray(l)) throw new AlireError('offline', `${host} sent an answer that cannot be read.`, crate); if (t.truncated) throw no('its repository has too many files'); return l }
    let l = await ask(o.tree)
    if (host !== 'GitHub') for (let n = l.length, i = 2; n === PAGE; i++) { if (i > PAGES) throw no('its repository has too many files'); const more = await ask(`${o.tree}&page=${i}`); n = more.length; l = l.concat(more) }
    l = l.filter(x => x.type !== 'tree').map(({ path, type, sha, id, size }) => ({ path, type, sha: sha ?? id, size })); await this.store.put(key, l); return l
  }

  /** names: crates the project itself uses; lock: the plan so far, whose versions stay where they can. -> releases, dependencies first */
  async solve(names, lock = null) {
    const m = await this.ready(), had = lock?.crates || [], prefer = Object.fromEntries(had.map(r => [r.name, r.version]))
    m.call('forget'); for (const r of had) m.call('known', r)      // what another project's lock says is not known here
    for (;;) {
      const r = m.call('solve', { roots: names.map(name => ({ name, set: '*' })), provided: { ...compilers, ...this.own }, tools: TOOLS, prefer })
      if (r.why) throw new AlireError('conflict', r.why); if (r.crates) return r.crates
      await each(r.need, 6, async x => {
        // Kept is the release without its authors' names and addresses, not the manifest.
        // The 2 tells them from those of the time when gitlab.com was refused.
        const at = `release2:${x.url}`, v = await this.kept(at, x.url, `the manifest of ${x.name} ${x.version}`, x.name, true, b => { try { return m.exchange('read', { name: x.name, version: x.version }, b).value } catch (e) { throw new AlireError('refused', `The manifest of ${x.name} ${x.version} cannot be read: ${e.message}.`, x.name) } })
        m.call('known', v)
      })
    }
  }

  /**
   * The sources of one release. releases: all of the plan; taken: { file: crate } names that are in use.
   * -> { name, version, description, licenses, requires, files: { file: bytes }, specs: { file: text }, switches, notes, sum, release, given, id }
   * sum is that of the files; release and given say what else they were made from; id stands for all of it.
   */
  async source(release, releases, taken = {}, { online = true, step = () => {} } = {}) {
    const m = await this.ready(), { name, version, origin: o } = release, no = why => new AlireError('refused', `${name} ${version} cannot be compiled here: ${why}.`, name)
    if (o.refuse || release.action) throw no(m.call('plan', { release, releases, tree: [], files: {}, taken }).refuse)
    const tree = await this.list(o, `the sources of ${name} ${version}`, name, online, no)
    const bySha = new Map(tree.map(x => [x.path, x])), blob = x => this.kept(`blob:${x.sha}`, o.host === 'gitlab.com' ? `${o.raw}${x.sha}/raw` : o.raw + path(x.path), `${x.path} of ${name}`, name, online, b => {
      if (m.exchange('blob', null, b).value !== x.sha) throw new AlireError('changed', `${x.path} of ${name} ${version} is not the file that belongs to this version. It was not used.`, name); return b
    })
    const texts = {}; let plan
    for (;;) {
      plan = m.call('plan', { release, releases, tree, files: texts, taken }); if (plan.refuse) throw no(plan.refuse); if (!plan.need) break
      await each(plan.need, 6, async p => { texts[p] = textOf(await blob(bySha.get(p))) })
    }
    const files = {}, specs = {}; let done = 0, bytes = 0
    await each(plan.files, 6, async f => { const b = files[f.file] = await blob(f); if ((bytes += b.length) > plan.max_bytes) throw no('it is too large for the browser'); step(++done, plan.files.length) })
    for (const [f, t] of Object.entries(plan.generated)) files[f] = new TextEncoder().encode(t)
    for (const f of Object.keys(files).sort()) if (f.endsWith('.ads')) specs[f] = textOf(files[f])
    const sum = m.exchange('blob', null, new TextEncoder().encode(plan.files.map(f => `${f.sha} ${f.file}\n`).sort().join(''))).value
    if (release.sum && release.sum !== sum) throw new AlireError('changed', `The sources of ${name} ${version} on ${hostOf(release)} have changed since this project was planned. They were not used.`, name)
    const from = made(release), given = settings(name, releases), id = m.exchange('blob', null, new TextEncoder().encode(sum + from + given)).value
    return { name, version, release: from, given, id, description: release.description, licenses: release.licenses, web: o.web, fixed: o.fixed, index: true, requires: closure(name, releases), files, specs, switches: plan.switches, notes: plan.notes, sum }
  }

  /** The sources of every release of a plan. reserved: { file: crate } of the IDE's own crates. */
  async sources(releases, reserved = {}, { online = true, step = () => {} } = {}) {
    const taken = { ...reserved }, out = []
    for (const r of releases) { const c = await this.source(r, releases, taken, { online, step: (k, n) => step(r.name, k, n) }); for (const f in c.files) taken[f] = r.name; out.push(c) }
    return out
  }
  /** Add a crate to a project. names: what it uses already. -> { lock, crates }; nothing is changed if that fails. */
  async add(name, names, lock, reserved, step) {
    const releases = await this.solve([...new Set([...names, name])], lock), crates = await this.sources(releases, reserved, { step })
    return { lock: { crates: releases.map((r, i) => ({ ...r, sum: crates[i].sum })) }, crates }
  }
}
/** Who stands for a name in a plan: the crate itself, else those that provide it, one for each version; the project's own crates come first. */
const standing = (name, releases, own) => { const as = r => Array.isArray(r.provides) ? r.provides.find(p => p?.name === name) : null, one = releases.find(r => r.name === name); return one ? [one] : [...new Map(releases.filter(as).sort((a, b) => own.includes(a.name) - own.includes(b.name)).map(r => [as(r).version, r])).values()] }
const closure = (name, releases, own = []) => { const out = new Set(), go = n => releases.find(r => r.name === n)?.depends.forEach(d => { for (const r of standing(d.name, releases, own)) if (r.name !== name && !out.has(r.name)) { out.add(r.name); go(r.name) } }); go(name); return [...out] }
const made = ({ sum, ...release }) => JSON.stringify(release), settings = (name, releases) => JSON.stringify([releases.map(r => r.externals), releases.map(r => r.config?.values?.[name])].map(l => l.filter(x => x && Object.keys(x).length)))
/** Is this what a release names? Two crates may share a name and a version. */
export const isOf = (crate, release) => crate.name === release.name && crate.release === made(release) && (!release.sum || crate.sum === release.sum)
/** Do two plans name the same releases? */
export const samePlan = (a, b) => a.length === b.length && a.every((r, i) => made(r) === made(b[i]))

/** The part of a plan that these crates of a project need, dependencies first. */
export const planned = (project, names = project.crates) => { const all = project.lock?.crates || [], want = new Set(names.flatMap(n => [n, ...closure(n, all, project.crates)])); return all.filter(r => want.has(r.name)) }
/** What was loaded of it. */
export const loaded = (project, library, names) => { const plan = planned(project); return (names ? planned(project, names) : plan).map(r => library.crates.find(c => c.index && isOf(c, r) && c.given === settings(r.name, plan))).filter(Boolean) }
