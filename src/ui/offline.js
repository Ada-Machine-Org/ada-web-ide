// SPDX-License-Identifier: AGPL-3.0-or-later
// The copy of the IDE in this browser as the person meets it: made after the first visit, updated only when they agree,
// and a dialog that shows everything this page keeps in the browser and deletes it. The copy itself: keeper.js and sw.js.
import { h, $, fill, plural, keepFocus } from './dom.js'
import { dialog, toast } from './overlays.js'
import { STORE } from './app.js'
import { SPACE } from '../core/edition.js'
import { get, Outdated } from '../core/files.js'
import { forgetCrates, keptCrates } from './crates.js'
import * as folder from '../storage/folder.js'
import { Keeper, Changed, core, size } from '../offline/keeper.js'

const ROOT = new URL('../../', import.meta.url), MINE = SPACE + '/', NO_COPY = MINE + 'no-offline', BEFORE = STORE + '/before-session', RESCUED = STORE + '/rescued', PLAIN = MINE + 'plain-symbols'
const COMPILER = ['compiler/gnat1.wasm.gz', 'compiler/gnatbind.wasm.gz'], KITS = { 'compiler/pico.pack.gz': 'Raspberry Pi Pico, light', 'compiler/pico-tasking.pack.gz': 'Raspberry Pi Pico, light-tasking', 'compiler/pico-embedded.pack.gz': 'Raspberry Pi Pico, embedded', 'compiler/uno.pack.gz': 'Arduino Uno R3, light', 'compiler/esp32c3.pack.gz': 'ESP32-C3, light', 'compiler/esp32c3-tasking.pack.gz': 'ESP32-C3, light-tasking', 'compiler/esp32c3-embedded.pack.gz': 'ESP32-C3, embedded' }
const HOURS = 12, WAIT = 2500, mb = n => n < 50000 ? `${Math.max(0.1, n / 1000).toFixed(1)} KB` : `${(n / 1e6).toFixed(1)} MB`
const local = { get: k => { try { return localStorage.getItem(k) } catch { return null } }, set: (k, v) => { try { localStorage.setItem(k, v) } catch { /* blocked */ } }, drop: k => { try { localStorage.removeItem(k) } catch { /* blocked */ } }, keys: () => { try { return Object.keys(localStorage).filter(k => k.startsWith(MINE)) } catch { return [] } } }
const why = e => e instanceof Changed ? 'The server has another version of the IDE than this copy. Update the IDE first.' : e?.name === 'QuotaExceededError' ? 'There is not enough room in this browser.' : navigator.onLine === false || e instanceof TypeError ? 'The server cannot be reached. Check the connection and try again.' : `That did not work: ${e.message}`

export class Offline {
  /** ask: { busy() -> why this page must not be reloaded now, or a falsy value; kits() -> names of the libraries the project's targets need; reset() starts a new project } */
  constructor(app, ask) {
    this.app = app; this.asks = ask; this.keeper = null; this.state = 'none'; this.update = null; this.leaving = false; this.views = new Set()
    // A browser may refuse even the look at these. The page has to open all the same.
    try { this.can = isSecureContext && !!navigator.serviceWorker && !!globalThis.caches && !!globalThis.crypto?.subtle; if (this.can) this.keeper = new Keeper(ROOT) } catch (e) { this.can = false; console.info('no offline copy:', e) }
    this.first = !this.controller                  // opened without the copy: the first visit, or a hard reload
  }
  get controller() { const c = this.can && navigator.serviceWorker?.controller; return c?.scriptURL === new URL('sw.js', ROOT).href ? c : null }
  get refused() { return local.get(NO_COPY) !== null }
  changed() { $('update').hidden = !this.update; $('net').hidden = navigator.onLine !== false; for (const f of this.views) f() }

  /** Called once the page runs. Nothing here may keep it from running. */
  async start() {
    for (const e of ['online', 'offline']) addEventListener(e, () => { this.changed(); if (e === 'online') this.look() })
    addEventListener('focus', () => this.look()); addEventListener('beforeinstallprompt', e => { this.install = e; this.changed() }); addEventListener('appinstalled', () => { this.install = null; this.changed() })
    // ?fresh has done its work: left in the address, it would drop the copy with every reload.
    const u = new URL(location); if (this.controller && u.searchParams.has('fresh')) { u.searchParams.delete('fresh'); history.replaceState(history.state, '', u) }
    this.changed(); if (!this.can) return
    if (globalThis.BroadcastChannel) { this.others = new BroadcastChannel(this.keeper.name); this.others.onmessage = e => this.heard(e.data) }
    try { if (this.controller) this.doubt = await this.tell(this.controller, 'started') } catch (e) { console.info('service worker:', e) }
    this.at = await this.keeper.current().catch(() => null)
    setTimeout(() => this.check(), 1000)           // after what the page itself has to load
  }
  /** Asks the server whether there is another version, but not all the time: it sees the IP address each time. After a failure sooner. */
  look() { if (this.can && !(Date.now() - this.last < HOURS * 3600e3) && this.last) this.check() }
  check() { return this.can && !this.refused ? this.checking ||= this.locked(() => this.compare()).catch(e => { console.info('offline copy:', e); this.last = 1; this.trouble = why(e); if (this.state === 'loading') this.state = this.at ? 'kept' : 'none' }).finally(() => { this.checking = null; this.changed() }) : Promise.resolve() }
  /** One tab at a time changes the copy. */
  locked(f) { return navigator.locks ? navigator.locks.request(this.keeper.name, f) : f() }
  async registration() { const r = await navigator.serviceWorker.getRegistration(ROOT.href); return r?.scope === ROOT.href ? r : null }
  tell(worker, what, ms = 4000) { return new Promise((ok, no) => { const c = new MessageChannel(), t = setTimeout(() => no(new Error('The service worker does not answer.')), ms); c.port1.onmessage = e => { clearTimeout(t); c.port1.close(); 'error' in e.data ? no(new Error(e.data.error)) : ok(e.data.value) }; worker.postMessage({ do: what }, [c.port2]) }) }
  async compare() {
    if (this.refused) return                       // deleted while this waited for another tab
    const k = this.keeper, now = this.at = await k.current(); this.trouble = null; if (now) this.state = 'kept'
    let list; try { list = await k.published() } catch (e) { this.last = 1; if (now) return; throw e }      // a copy is there, so a server that does not answer is no trouble
    this.last = Date.now(); this.server = list
    if (!list) { if (now) this.offer({ gone: true }); else { await (await this.registration())?.unregister(); await k.drop(); this.state = 'none' } return }
    const known = await this.registration(), r = await navigator.serviceWorker.register(new URL('sw.js', ROOT), { updateViaCache: 'none' }); if (!r) return
    if (!now || this.doubt) {
      if (!now) this.state = 'loading'; this.changed()
      const all = await this.parts(list); await k.clean(now, list); await k.fill(list, core(list), { note: (got, of) => this.progress(got, of) }); await this.use(list); this.doubt = false; if (this.update) this.offer(null)
      if (!known && this.first) { const w = await this.active(r); if (w) await this.tell(w, 'claim') }
      return k.fill(list, all)                     // a compiler that was kept, in the version of the page
    }
    if (list.version === now.version) { this.offer(null); await k.clean(now); await k.fill(now, core(now)); return }
    // The whole new version next to the old one: with the compiler too, if that is kept.
    await k.clean(now, list); const all = await this.parts(list)
    this.changed(); await k.fill(list, all, { note: (got, of) => this.progress(got, of) }); this.offer({ list })
  }
  /** What has to be there before a version replaces the one in use: with the large files that are kept now */
  async parts(list) { const k = this.keeper, now = await k.current(); return [...core(list), ...now ? (await k.kept(now, now.later)).filter(p => list.files[p]) : []] }
  async use(list) { await this.keeper.use(list); this.at = list; this.state = 'kept'; const r = await this.registration(); if (r?.active) await this.tell(r.active, 'changed') }
  active(r) { return r.active ? Promise.resolve(r.active) : new Promise(ok => { const w = r.installing || r.waiting; if (!w) return ok(null); w.addEventListener('statechange', () => { if (w.state === 'activated') ok(w); if (w.state === 'redundant') ok(null) }) }) }
  progress(got, of) { this.loading = { got, of }; for (const f of this.views) f(true) }
  offer(u) {
    const news = u && (u.gone ? 'gone' : u.list.version) !== this.told; this.update = u; this.changed(); if (!news) return; this.told = u.gone ? 'gone' : u.list.version
    if (!this.busy()) toast('The IDE has been updated on the server. The new version is ready.', '', { label: 'Update', run: () => this.updating() })
  }

  // ---- the large files -------------------------------------------------------------
  /** For the compiler: one of its files, from the copy or from the server. */
  async open(path) {
    const mine = this.controller && !this.doubt && this.at, strict = !!mine, list = mine || this.server      // a page that came from the server gets the server's files
    this.missed = null
    try { if (!this.can || this.refused || !list?.files[path]) return await get(path) } catch (e) { throw this.missed = e instanceof Outdated ? e : this.absent(e) }
    try { const r = await this.keeper.open(list, path, strict, { wanted: () => !this.refused, changed: () => { this.missed = new Error(why(new Changed())); this.check() } }); if (!strict || r.status !== 404) return r; throw new Changed() }
    catch (e) { if (e instanceof Changed) { this.check(); throw this.missed = new Error(why(e)) } if (e instanceof TypeError) throw this.missed = this.absent(e); return get(path) }       // the browser's storage failed, not the server
  }
  absent(e) { return new Error('The server cannot be reached, and this part of the compiler is not kept in this browser yet. Connect to a network once and press Check, or choose "Offline and storage" in the menu.', { cause: e }) }

  // ---- taking a new version --------------------------------------------------------
  /** Why this page cannot be reloaded now */
  busy(other = false) {
    const app = this.app, b = this.asks.busy(); if (b) return b
    if (app.session) return 'A shared session is running.'; if (other && document.querySelector('dialog[open]')) return 'A dialog is open.'
    app.flush(); return app.apart || app.saved === false ? 'The draft is not saved.' : ''
  }
  heard(m) {
    if (m.ask) { const no = this.busy(true); this.leaving = !no; clearTimeout(this.back); this.back = setTimeout(() => { this.leaving = false }, 60000); this.others.postMessage({ to: m.ask, no }) }
    if (m.to && m.to === this.asked?.id) this.asked.say(m.no)
    if (m.stay) this.leaving = false
    if (m.go) location.reload()
  }
  /** The other tabs have to agree, because all of them get their files from the same copy. -> why not */
  async poll() {
    const r = await this.registration(), n = r?.active ? await this.tell(r.active, 'tabs') - 1 : 0; if (n < 1 || !this.others) return ''
    return new Promise(ok => {
      const id = crypto.randomUUID(), end = s => { clearTimeout(t); this.asked = null; ok(s) }, t = setTimeout(() => end('Another tab of the IDE does not answer. Close it and try again.'), WAIT); let left = n
      this.asked = { id, say: no => { if (no) end(`Another tab of the IDE cannot be updated now. ${no}`); else if (!--left) end('') } }; this.others.postMessage({ ask: id })
    })
  }
  updating() {
    const u = this.update; if (!u) return
    return dialog('Update the IDE?', () => [h('p', u.gone ? 'The server does not offer a copy for offline use any more. The copy in this browser is removed, and the page opens from the server.' : 'The new version is in this browser already. The page opens again with it, in all tabs of the IDE.'),
      h('p', 'Your draft stays. Undo starts anew, and the results of the last build are gone.')],
    [{ label: 'Later' }, { label: 'Update', primary: true, run: fail => this.take(fail, u) }])
  }
  async take(fail, u) {
    const own = this.busy(); if (own) return fail(`${own} Update when that is over.`)
    const other = () => this.update?.list?.version !== u.list?.version || !this.update, late = 'The version on the server has changed in the meantime. Close this and look at the bottom whether there is still an update.'
    // The compiler may have been kept since the new version was loaded. Before the other tabs are asked, because it can take a while.
    try { await this.locked(async () => { if (!other() && !u.gone) await this.keeper.fill(u.list, await this.parts(u.list)) }) } catch (e) { this.check(); return fail(e instanceof Changed ? late : why(e)) }
    if (other()) return fail(late)
    const no = await this.poll().catch(why); if (no) { this.others?.postMessage({ stay: true }); return fail(no) }
    this.leaving = true
    try {
      await this.locked(async () => { if (other()) throw new Changed(); if (u.gone) return this.remove(); await this.keeper.fill(u.list, core(u.list)); if (this.busy()) throw new Error(this.busy()); await this.use(u.list) })
      this.others?.postMessage({ go: true }); location.reload()
    } catch (e) { this.leaving = false; this.others?.postMessage({ stay: true }); this.check(); return fail(e instanceof Changed ? late : why(e)) }
  }
  async remove() { await (await this.registration())?.unregister(); await this.keeper.drop(); this.at = null; this.state = 'none' }

  // ---- the dialog ------------------------------------------------------------------
  /** Downloads the compiler for these libraries, and the IDE itself if it is not kept. */
  async keep(paths) {
    local.drop(NO_COPY); this.trouble = null
    this.lasting = await navigator.storage?.persist?.().catch(() => false)
    if (!this.at) { await this.check(); if (!this.at) throw new Error(this.trouble || 'This site offers no copy for offline use.') }
    const need = paths.filter(p => this.at.files[p]), room = await navigator.storage?.estimate?.().catch(() => null)
    if (room?.quota && room.quota - room.usage < size(this.at, need.filter(p => !this.here?.has(p)))) throw new DOMException('full', 'QuotaExceededError')
    await this.locked(() => this.keeper.fill(this.at, need, { note: (got, of) => this.progress(got, of) }))
  }
  /** What of the IDE is kept: the paths */
  async survey() {
    if (!this.can) return
    this.lasting = await navigator.storage?.persisted?.().catch(() => false); this.at = await this.keeper.current().catch(() => null)
    this.here = new Set(this.at ? await this.keeper.kept(this.at) : [])
  }
  show() {
    let dlg = null; const top = h('div.stack'), rows = h('div.stack'), bar = h('div', { role: 'status' }); let chosen = new Set(['compiler', ...this.asks.kits().map(k => `compiler/${k}.pack.gz`)]), work = null, says = ''
    const load = async () => {
      const list = this.at || this.server, paths = [...chosen].flatMap(x => x === 'compiler' ? COMPILER : [x]); says = ''; work = 'load'; draw()
      try { await this.keep(list ? paths.filter(p => list.files[p]) : paths); says = 'Done. The IDE now works without a network, with what is marked as kept.' } catch (e) { says = why(e) }
      work = null; this.loading = null; await this.survey(); draw(); if (!top.isConnected) toast(says, /^Done/.test(says) ? '' : 'error')
    }
    const draw = () => keepFocus(top, () => {
      const list = this.at || this.server, can = this.can && !!list, here = p => this.here?.has(p), kits = list ? [...new Set([...Object.keys(KITS), ...list.later])].filter(p => list.later.includes(p) && !COMPILER.includes(p)) : []
      const item = (id, name, paths, on) => { const kept = paths.every(here), n = size(list, paths)
        return h('label.keep', h('input', { type: 'checkbox', id: 'keep-' + id, disabled: kept || !!work || id === 'ide' || id === 'compiler', checked: kept || on, onchange: e => { e.target.checked ? chosen.add(paths[0]) : chosen.delete(paths[0]); draw() } }), h('span', name), h('span.dim', mb(n)), h('span.dim', kept ? 'kept' : 'not kept')) }
      const need = list ? [...new Set([...core(list), ...COMPILER, ...chosen].filter(p => list.files[p] && !here(p)))] : [], n = need.length ? size(list, need) : 0
      fill(top, h('p', !this.can ? isSecureContext ? 'This browser cannot keep a copy of the IDE. It needs a network to open.' : 'The browser keeps a copy of the IDE only on pages opened with https.' :
        this.refused ? 'No copy of the IDE is kept, as you chose. It needs a network to open.' : this.at ? 'The IDE is kept in this browser. It opens, edits, analyses and refactors without a network. Check and Upload also need the compiler and the library of the board.' : this.state === 'loading' ? 'A copy of the IDE is being made.' : list ? 'No copy of the IDE is kept yet.' : 'This site offers no copy for offline use, or the server has not answered yet.'),
      this.update && h('p.note', 'A new version is ready. ', h('button', { type: 'button', onclick: () => { dlg.close(); this.updating() } }, 'Update')), this.trouble && h('p.bad', this.trouble),
      can && h('div.keeps', { role: 'group', 'aria-label': 'Parts of the IDE' }, item('ide', 'The IDE itself', core(list), true), item('compiler', 'Compiler, for all boards', COMPILER, true), kits.map((p, i) => item('kit' + i, KITS[p] || p, [p], chosen.has(p)))),
      can && n > 0 && h('div', h('button', { type: 'button', id: 'keep-all', disabled: !!work, onclick: load }, `Make available offline (${mb(n)})`)),
      work && h('progress', { max: 1, value: this.loading ? this.loading.got / Math.max(1, this.loading.of) : 0, 'aria-label': 'Download' }),
      this.can && this.at && h('p.dim.fine', this.lasting ? 'The browser deletes this only if you ask it to. ' : 'The browser may delete this, and your draft, when it runs out of room. ', !this.lasting && h('button.link.under', { type: 'button', id: 'persist', onclick: async () => { this.lasting = await navigator.storage?.persist?.().catch(() => false); if (!this.lasting) says = 'The browser did not agree. It decides by how often the page is used, or whether it is installed.'; draw() } }, 'Ask it to keep them')),
      this.install && h('div', h('button', { type: 'button', onclick: async () => { const p = this.install; this.install = null; await p.prompt(); draw() } }, 'Install as an app')),
      h('p.dim.fine', 'A network is still needed for GitHub and GitLab, for new crates and for shared sessions.'))
      fill(bar, says && h('p', { class: /^Done/.test(says) ? '' : 'bad' }, says))
    }, dlg?.querySelector('footer button'))
    const stored = async () => { const l = await this.stored(); fill(rows, h('div.kept', l.map(x => h('div', h('span', h('b', x.name), h('small', x.note)), h('span.dim', x.size ? mb(x.size) : ''), h('button', { type: 'button', 'aria-label': `Delete: ${x.name}`, onclick: () => this.ask([x], again) }, 'Delete')))), !l.length && h('p.dim', 'Nothing.'), l.length > 1 && h('div', h('button', { type: 'button', id: 'delete-all', onclick: () => this.ask(l, again) }, 'Delete everything'))) }
    const again = async () => { await this.survey(); draw(); await stored() }
    dlg = dialog('Offline and storage', () => [top, bar, h('h3', 'What this page keeps in the browser'), rows,
      h('p.dim.fine', 'All of it stays on this computer. Access tokens are not kept. What the page may do with boards and folders is remembered by the browser: its settings for this site show that and take it back.')], [{ label: 'Close', primary: true }])
    const view = only => { if (!dlg.isConnected) return; const p = only && top.querySelector('progress'); if (p && this.loading) p.value = this.loading.got / Math.max(1, this.loading.of); else if (!only) this.survey().then(draw) }
    this.views.add(view); dlg.addEventListener('close', () => this.views.delete(view)); draw(); again(); if (!this.server) this.ready().then(again); return dlg
  }
  /** The list of the server, also if no copy is wanted */
  async ready() { await this.check(); if (this.can && !this.server) this.server = await this.keeper.published().catch(() => null) }
  /** Everything the page has stored: [{ name, note, size, drop }] */
  async stored() {
    const out = [], bytes = k => 2 * (local.get(k)?.length ?? 0), name = k => { try { return JSON.parse(local.get(k)) } catch { return null } }, app = this.app
    if (local.get(STORE) !== null) { const p = name(STORE)?.project?.name; out.push({ name: `Draft of the project ${p ?? ''}`.trim(), note: 'Source, settings, and where it is stored. Can contain names and addresses.', size: bytes(STORE), draft: p, drop: () => { local.drop(STORE); this.asks.reset() } }) }
    if (local.get(BEFORE) !== null) out.push({ name: 'Version from before a shared session', note: `Of the project ${name(BEFORE)?.name ?? 'before it'}. Can contain names and addresses.`, size: bytes(BEFORE), shared: true, drop: () => local.drop(BEFORE) })
    if (local.get(RESCUED) !== null) out.push({ name: 'Draft that could not be opened', note: 'A copy, kept so that no work is lost.', size: bytes(RESCUED), drop: () => local.drop(RESCUED) })
    const f = await folder.held().catch(() => null); if (f) out.push({ name: `Access to the folder ${f.name}`, note: 'The files in the folder stay.', drop: async () => { await folder.forget(); if (app.storage.kind === 'disk') { app.away = true; app.emit('project') } } })
    const c = await keptCrates().catch(() => null); if (c?.files) out.push({ name: 'Sources of crates', note: `${plural(c.files, 'file')} from GitHub, which can name their authors. Loaded again when needed.`, size: c.size, drop: forgetCrates })
    if (local.get(PLAIN) !== null) out.push({ name: 'Setting: ligatures off', note: 'Deleting it switches them on.', drop: () => { local.drop(PLAIN); document.documentElement.classList.remove('plain-symbols') } })
    for (const k of local.keys().filter(k => ![STORE, BEFORE, RESCUED, PLAIN, NO_COPY].includes(k))) out.push({ name: k, note: 'From another version of the IDE.', size: bytes(k), drop: () => local.drop(k) })
    const w = this.can ? await this.keeper.weight().catch(() => null) : null       // with a new version that waits, and one that is not complete
    if (w?.files) out.push({ name: 'Copy of the IDE', note: 'Contains no personal data. The page then needs a network to open.', size: w.size, drop: async () => { local.set(NO_COPY, '1'); await this.locked(() => this.remove()); this.offer(null) } })
    return out
  }
  ask(list, done) {
    const draft = list.find(x => 'draft' in x), app = this.app
    const go = async fail => { try { for (const x of list) await x.drop() } catch (e) { return fail(why(e)) } await done(); toast('Deleted.') }
    if (app.session && (draft || list.some(x => x.shared))) return toast('End the shared session first: it uses the draft and the version from before it.', 'error')
    if (draft && this.asks.busy()) return toast(`${this.asks.busy()} Wait until that is done.`, 'error')
    const lost = draft && app.changeText()
    return dialog(list.length > 1 ? 'Delete everything?' : 'Delete this?', () => [h('ul.plain', list.map(x => h('li', x.name))), draft && h('p', app.storage.kind === 'browser' ? `${app.project.name} is not stored anywhere else. It cannot be brought back.` : lost ? `In ${app.project.name}, ${lost} changed since it was last stored. These changes cannot be brought back.` : `${app.project.name} stays where it is stored.`), draft && h('p', 'The page then shows the sample project, whose draft takes its place.'),
      list.length > 1 && h('p', 'Only the note that you want no copy of the IDE remains.')].filter(Boolean), [{ label: 'Cancel' }, { label: 'Delete', primary: true, run: go }])
  }
}
