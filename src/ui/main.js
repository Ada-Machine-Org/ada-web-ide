// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// Wires commands, keys, build and upload to the views.
import { h, $, fill, icon, keyLabel, isMac, plural } from './dom.js'
import { App, docInfoSafe, kindsIn } from './app.js'
import { Tree, Panel, crates, header, editorHead, status, mark } from './views.js'
import { toast, menu, popover, ask, palette, closeAll, changesOf, setHome } from './overlays.js'
import * as D from './dialogs.js'
import * as S from './storing.js'
import { derived, addCI } from './delivery.js'
import { addCrate, restore as restoreCrates, complete, crateMenu } from './crates.js'
import * as R from '../ada/refactor.js'
import { format } from '../ada/format.js'
import { lex } from '../ada/syntax.js'
import { signature } from '../ada/model.js'
import { docId } from '../platform/project.js'
import { program, place, places, merge, misfit, doubtful, tasking } from '../platform/program.js'
import { TARGETS, PROFILES, target, profileLimit, rank, clampProfile, effective } from '../platform/targets.js'
import { build, upload, Firmware, sleep, setSpeed } from '../sim/toolchain.js'
import * as costs from './costs.js'
import { onBreakdown } from '../core/ada.js'
import { SPACE } from '../core/edition.js'
import { get } from '../core/files.js'
import { VERSION } from '../core/version.js'
import { Shared, fromAddress } from './share.js'
import * as pico from '../device/pico.js'
import { espUpload } from './esp-upload.js'
import { Compiler } from '../compiler/compiler.js'
import { kitFor, Misfit } from '../compiler/driver.js'
import { Boards } from './boards.js'
import { runtimePop } from './runtimes.js'
import { behind } from '../platform/runtimes.js'
import { Offline } from './offline.js'

const [library, runtimes] = await Promise.all(['library', 'runtimes'].map(async n => (await get(`data/${n}.json`)).json()))
const app = new App(library); app.onToast = toast
const START = () => app.load(app.sample('climate_station'), { kind: 'browser' })

// ---- refactorings ------------------------------------------------------------
const anchor = () => { const pos = app.editor.pos; return { getBoundingClientRect: () => { const c = app.editor.coords(Math.min(pos, app.editor.text.length)); return { left: c.left, top: c.top, bottom: c.bottom } } } }
/** Position in the text -> kind of symbol. The text has the tokens of the analysed one. */
const namesIn = (an, doc, text) => { const T = lex(text).toks; return new Map([...an ? kindsIn(an, doc) : []].filter(([k]) => T[k]).map(([k, x]) => [T[k].from, x])) }
const preview = plan => {
  if (!plan.next) return []
  const a = {}, b = {}, was = plan.rename ? new Map([...plan.rename].map(([x, y]) => [y, x])) : new Map()
  for (const id of new Set([...Object.keys(app.project.docs), ...Object.keys(plan.next.docs)])) { const o = was.get(id) || id, x = app.project.docs[o], y = plan.next.docs[id]; if (plan.rename?.has(id) && y === undefined) continue; if (x === y) continue; if (x !== undefined) a[id] = format(x); if (y !== undefined) b[id] = format(y) }
  // Names look as in the editor: each side has the kinds of its own analysis.
  const seen = new Map(), names = k => id => { const key = k + id; if (!seen.has(key)) seen.set(key, k === 'was' ? namesIn(app.analysis(), was.get(id) || id, a[id]) : namesIn(plan.after, id, b[id])); return seen.get(key) }
  return changesOf(a, b, R.label).map(c => ({ ...c, names: k => new Map([...names(k)(c.id)].map(([p, x]) => [p - c.at[k], x])) }))
}
const planned = (plan, text) => plan.error ? plan : { plan, text: text || plan.summary || '', changes: preview(plan) }
const proj = () => { app.analysis(); return [app.project, library] }
const own = () => { const l = app.symsAt(); return l.length && l.every(s => s.unit.doc) ? l : null }
const editable = () => app.doc && !app.readOnly(app.doc)

// In a shared session the source may change while a box is open. Cursor and selection move along with it, so the place is read
// from the editor each time, and compared with what the box was opened for.
const CHANGED = 'Somebody changed this place. Start again.'
const nameHere = () => { app.analysis(); const s = app.symAt()?.sym; return s && `${s.unit.name}.${s.name}` }
const textHere = () => { const [a, b] = selection(), T = lex(app.editor.text).toks; return (a === b ? [T[app.tokAt(a)]] : T.filter(t => t.from >= a && t.to <= b)).map(t => t?.s).join(' ') }
const same = (what, f) => { const was = what(); return (...a) => app.doc && !app.readOnly(app.doc) && what() === was ? f(...a) : { error: CHANGED } }
/** Put the cursor on a symbol from a list, unless something else is there by now. */
const onto = sym => { app.goto(sym, { focus: false }); app.analysis(); if (app.symAt()?.sym.lower === sym.lower) return true; toast(CHANGED, 'error'); return false }

function rename(sym = null) {
  if (sym && !onto(sym)) return
  if (!editable()) return toast('This package belongs to a crate and is read-only.')
  const s = app.symAt()?.sym; if (!s) return toast('Put the cursor on a name first.')
  const first = R.rename(...proj(), app.doc, app.editor.pos, s.name + '_X'); if (first.error && !own()) return toast(first.error, 'error')
  ask(anchor(), { title: `Rename ${s.name}`, value: s.name, action: 'Rename',
    checks: [{ label: 'Also in comments' }, first.overloads > 0 && { id: 'ask-overloads', label: 'Also all overloads of this name' }].filter(Boolean), run: r => app.apply(r.plan),
    compute: same(nameHere, (v, comments, overloads = false) => { const p = R.rename(...proj(), app.doc, app.editor.pos, v, { comments, overloads }); return planned(p, p.count && `${plural(p.count, 'place')} in ${plural(p.packages, 'package')}`) }) })
}
const others = () => [...app.analysis().units.values()].filter(u => u.main?.kind === 'package' && u.part === 'spec' && !u.board).map(u => u.name)
function move(sym = null) {
  if (sym && !onto(sym)) return
  if (!editable()) return toast('This package belongs to a crate and is read-only.')
  const l = own(), an = app.analysis()
  if (!l || !R.movable(an, l)) return toast('Put the cursor on a subprogram declared in one of your packages.')
  const from = l[0].unit.name, opts = others().filter(n => n !== from)
  ask(anchor(), { title: `Move ${l[0].name} from ${from} to package`, value: opts[0] || 'Helpers', options: opts, hint: 'Pick a package or type the name of a new one.', action: 'Move', compute: same(nameHere, v => planned(R.moveSubprogram(...proj(), app.doc, app.editor.pos, v))), run: r => app.apply(r.plan) })
}
const selection = () => { const s = app.editor.view.state.selection.main; return [s.from, s.to] }
function extractProc() {
  const bad = editable() ? R.extractProcedure(...proj(), app.doc, ...selection(), 'New_Step').error : 'This package is read-only.'; if (bad) return toast(bad, 'error')
  ask(anchor(), { title: 'Extract procedure', value: 'New_Step', action: 'Extract', compute: same(textHere, v => planned(R.extractProcedure(...proj(), app.doc, ...selection(), v))), run: r => app.apply(r.plan) })
}
function extractConst() {
  const first = editable() ? R.extractConstant(...proj(), app.doc, ...selection(), 'New_Constant') : { error: 'This package is read-only.' }; if (first.error) return toast(first.error, 'error')
  ask(anchor(), { title: 'Extract constant', value: 'New_Constant', action: 'Extract', checks: [{ label: 'Replace every equal expression in this subprogram', value: true }], compute: same(textHere, (v, all) => planned(R.extractConstant(...proj(), app.doc, ...selection(), v, { all }))), run: r => app.apply(r.plan) })
}
const direct = f => () => editable() ? app.apply(f()) : toast('This package is read-only.')
const named = direct(() => R.toggleNamed(...proj(), app.doc, app.editor.pos))
const withs = direct(() => { const p = proj(); return R.organizeWiths(...p, app.analysis(), app.doc) })
const bodies = direct(() => R.createBody(...proj(), docId(docInfoSafe(app.doc).name, 'spec', docInfoSafe(app.doc).board)))
const removeCrate = n => ({ title: `Remove crate ${n}`, next: { docs: app.project.docs, crates: app.project.crates.filter(x => x !== n) }, focus: {} })
const fixesNow = p => p.code === 'no-board' ? [] : p.code === 'crate-target' ? [{ title: `Remove ${p.crate}`, run: () => removeCrate(p.crate) }] : R.quickFixes(...proj(), app.analysis(), p)
/** Fixes for a problem. If the source has changed when one is chosen, it is worked out anew for the same problem at its new place. */
const fixes = p => {
  const alike = () => (app.analysis().problems.get(p.doc) || []).filter(q => q.code === p.code && q.msg === p.msg), was = app.project.docs[p.doc], l = alike(), k = l.indexOf(p)
  const again = f => { const now = alike(), g = k >= 0 && now.length === l.length && fixesNow(now[k]).find(x => x.title === f.title); return g ? g.run() : { error: CHANGED } }
  return fixesNow(p).map(f => ({ ...f, run: () => app.project.docs[p.doc] === was ? f.run() : again(f) }))
}
function actions(at = null) {
  if (!editable()) return toast('This package belongs to a crate and is read-only.')
  const pos = app.editor.pos, [a, b] = selection(), P = proj(), an = app.analysis(), here = (an.problems.get(app.doc) || []).filter(p => p.from <= pos && pos <= p.to), fx = here.flatMap(fixes), why = here.map(whyNot).find(Boolean), l = own(), t = R.toggleNamed(...P, app.doc, pos)
  const lit = !R.extractConstant(...P, app.doc, a, b, 'Zz_New').error
  menu(at || anchor(), [fx.length && { head: 'Fix' }, ...fx.map(f => ({ label: f.title, run: () => app.apply(f.run()) })), why && { label: 'Why the runtime rules this out', run: why }, (fx.length || why) && 'line',
    { label: l ? `Rename ${l[0].name}…` : 'Rename…', key: 'F2', run: rename, disabled: !l, note: l ? null : 'Cursor on a name of this project' },
    { label: 'Move to package…', key: 'F6', run: move, disabled: !l || !R.movable(an, l), note: l && R.movable(an, l) ? null : 'Cursor on a subprogram of a package' },
    { label: 'Extract procedure…', key: 'Mod+Shift+E', run: extractProc, disabled: a === b, note: a === b ? 'Select statements' : null },
    { label: 'Extract constant…', key: 'Mod+Shift+K', run: extractConst, disabled: !lit, note: lit ? null : 'Cursor on a literal, or select an expression' },
    { label: t.error ? 'Named arguments' : t.title, key: 'Mod+Shift+A', run: named, disabled: !!t.error, note: t.error ? 'Cursor in a call' : null },
    { label: 'Organize with clauses', key: 'Mod+Shift+L', run: withs }, { label: 'Create missing bodies', run: bodies, disabled: app.isMain(app.doc) }], 'Refactor')
}

// ---- project menu, tree actions -------------------------------------------------
const newPackage = (parent = '') => ask($('add-package'), { title: 'New package', value: parent ? parent + '.' : '', action: 'Create', hint: 'A dot makes a child package: Climate.Filter.', compute: v => v && !v.endsWith('.') ? {} : { error: v ? 'Type the name of the child.' : 'Type a name.' }, run: (r, v) => { const e = app.newPackage(v); if (e) toast(e, 'error') } })
const symRename = s => () => rename(app.analysis() && s)
const act = {
  outline: () => palette('@', sources), fixes, whyNot: p => whyNot(p), addMain: () => app.change('Add procedure Main', { ...app.project.docs, [docId('main', 'body')]: 'procedure Main is\nbegin\n   null;\nend Main;\n' }, { doc: docId('main', 'body') }),
  main: id => [{ label: 'Open', run: () => app.open(id) }, { label: 'Rename…', key: 'F2', run: () => symRename(app.analysis().units.get(id).main)() }],
  pack: (p, full) => [p.spec && { label: 'Open spec', run: () => app.open(p.spec) }, p.body && { label: 'Open body', run: () => app.open(p.body) }, 'line',
    p.name !== 'board' && { label: 'New child package…', run: () => newPackage(full) }, p.name !== 'board' && { label: 'Rename…', key: 'F2', run: () => symRename(app.analysis().units.get(p.spec || p.body).main)() },
    p.name !== 'board' ? { label: 'Delete', run: () => app.deletePackage(p.name) } : { label: 'Board has one variant per target', disabled: true }].filter(Boolean),
  symbol: s => [{ label: 'Go to declaration', key: 'F12', run: () => app.goto(s) }, app.bodyOf(s) && { label: 'Go to body', run: () => app.goto(app.bodyOf(s)) }, { label: 'Find references', key: 'Shift+F12', run: () => { app.goto(s, { focus: false }); app.references() } }, 'line',
    { label: 'Rename…', key: 'F2', run: symRename(s) }, s.kind === 'subprogram' && { label: 'Move to package…', key: 'F6', run: () => move(s) }].filter(Boolean),
  crate: (el, n, c, preset) => menu(el, [{ head: c ? c.description : 'Its sources are not here, so names from it are accepted unchecked' }, ...crateMenu(app, n), ...(c ? D.crateSpec(app, c) : []), !preset && 'line', !preset && { label: 'Remove crate', run: () => app.apply(removeCrate(n)) }], n),
  event: (name, tid) => { const [p, e] = [name.split('.').slice(0, -1).join('.').toLowerCase(), name.split('.').pop().toLowerCase()], us = [docId(p, 'spec'), docId(p, 'spec', tid), docId(p, 'body'), docId(p, 'body', tid)].map(d => app.analysis().units.get(d)).filter(Boolean); const s = us.flatMap(u => u.symbols).find(x => x.lower === e); s ? app.goto(s) : toast(`${name} is no longer declared.`) },
}

function targetsPop() {
  const btn = $('targets'), box = h('div'), draw = () => {
    const sel = app.project.targets, lim = profileLimit(sel)
    fill(box, TARGETS.map(t => { const on = sel.includes(t.id), would = clampProfile(app.wanted, [...sel, t.id])
      return h('label.opt', h('input', { type: 'checkbox', id: 'target-' + t.id, checked: on, onchange: () => { app.setTargets(on ? sel.filter(x => x !== t.id) : [...sel, t.id]); draw(); $('target-' + t.id).focus() } }), h('b', t.name), h('small', `${t.mcu}, ${t.core}. Up to ${t.max}.${t.experimental ? ' Experimental.' : ''}`), !on && rank(would) < rank(app.project.profile) && h('small.why', `Would lower the runtime to ${would}.`)) }),
    h('p.dim.fine', lim.by ? `Together they support up to ${PROFILES[lim.max].name}.` : 'Together they support every runtime.'))
  }; draw(); popover(btn, 'Targets', h('h2', 'Targets'), box)
}
const runtimeMenu = () => runtimePop(app, runtimes)
const describeRuntime = () => runtimePop(app, runtimes, { about: app.project.profile })
/** For a problem behind which a limit of the runtime is: opens the description there. null for others. */
const whyNot = p => { const at = behind(runtimes, app.project, p); return at && (() => runtimePop(app, runtimes, { about: at.runtime, at: at.id })) }

// ---- build, upload, monitor --------------------------------------------------------
let runNo = 0
const gnat = new Compiler()
// The ESP32-C3 has a real runtime only for programs without tasks.
const kitOf = (id, prog) => kitFor(id, target(id).bare && !tasking(prog) ? 'light' : effective(target(id), app.project.profile))
const mb = n => (n / 1e6).toFixed(1)
/** Open a problem, unless its package is gone. */
const show = p => { panel.show('problems'); if (app.project.docs[p.doc] === undefined) return toast('The source has changed since this build.'); app.open(p.doc, null, p.from === undefined ? {} : { pos: p.from }) }
/** Compile for one target with the real compiler. -> result, or null when the run is over for this target. */
async function compile(id, kit, prog, set, alive, again) {
  let at = 0
  const loading = setInterval(() => { const p = gnat.progress(kit); if (p.got < p.total) set(id, { step: `Load the compiler, ${mb(p.got)} of ${mb(p.total)} MB`, at: 0.1 * p.got / p.total }) }, 120)
  const found = list => { if (app.stale || !alive()) return; app.compiledFor.add(id); merge(app.compiled, ...places(prog, list, id).filter(Boolean)); app.refresh() }
  const step = (s, done, known) => { clearInterval(loading); at = Math.max(at, done ? 0.1 + 0.7 * done / known : s === 'Bind' ? 0.84 : 0.92); set(id, { step: s, at }) }
  try {
    const r = await gnat.build(kit, prog, step, alive); if (!app.stale && alive()) app.checked.add(id); found(r.problems)
    const no = misfit(r, target(id)); if (no) throw new Misfit(no); return r
  } catch (e) {
    if (!alive()) return null
    if (e.problems) {
      if (!app.stale) app.checked.add(id)
      found(e.problems); const first = place(prog, e.problems.find(p => p.severity === 'error'), id), all = () => app.allProblems(id).filter(p => p.severity === 'error' && (!p.targets.length || p.targets.includes(id)))
      set(id, { state: 'failed', step: plural(Math.max(1, all().length), 'error'), action: { label: 'Show', run: () => show(all().find(p => p.code === 'compiler') || all()[0] || first) } })
    } else if (e instanceof Misfit) set(id, { state: 'failed', step: e.title, detail: e.message })
    else { console.warn(e); const missed = !gnat.modules || !gnat.done?.[kit] ? offline.missed : null, got = gnat.modules && gnat.done?.[kit] && !e.unloaded; set(id, { state: 'failed', step: got ? 'The compiler stopped' : 'The compiler could not be loaded', detail: (missed || e).message.trim().slice(0, 1500), action: got ? null : { label: 'Try again', run: again } }) }
    return null
  } finally { clearInterval(loading) }
}
/** The image, for the drive of the Pico, for avrdude or for esptool. */
function saveImage(id, r) {
  const name = app.project.name.toLowerCase() + r.name.slice(r.name.lastIndexOf('.')), a = h('a', { href: URL.createObjectURL(new Blob([r.file], { type: 'application/octet-stream' })), download: name })
  a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 10000); toast(target(id).image.how.replaceAll('$', name))
}
/** The Pico being written now, also after its project was closed; and what to do with the next one that is plugged in. */
let busy = false, waiting = null, espBusy = false
pico.onPlugged(dev => waiting?.(dev))
addEventListener('beforeunload', e => { if (busy || espBusy || boards.busy || app.apart) e.preventDefault() })
const writing = () => busy || espBusy || boards.busy || [...app.builds.values()].some(b => b.state === 'run' && b.writing)
async function make(send) {
  if (send && app.session?.refuses('upload')) return
  if (offline.leaving) return toast('The IDE is being updated.')
  if (writing()) return toast('A board is being written. Wait until that is done.', 'error')
  app.editor.layout(); app.refresh(); closeAll(); if (!complete(app, () => make(send))) return
  waiting = boards.waiting = null
  const no = ++runNo, an = app.analysis(), ids = [...app.project.targets]; app.stale = false; app.builds.clear(); app.live = app.live || new Map()
  const alive = () => no === runNo, prof = app.project.profile, stored = app.canonicalProject(), jobs = new Map(ids.map(id => { const prog = program(stored, id, library); return [id, { kit: kitOf(id, prog), prog }] })); costs.begin(app, id => !jobs.has(id) || jobs.get(id).kit)
  const set = (id, o) => { if (no !== runNo) return false; app.builds.set(id, { ...app.builds.get(id), ...o }); if (panel.tab === 'build') panel.render(); return true }
  panel.show('build')
  const flash = async id => {
    app.live.delete(id)
    for await (const s of upload(id)) if (!set(id, { state: 'run', writing: true, step: `Upload, simulated: ${s.step}`, at: s.at, action: null })) return
    app.live.set(id, new Firmware(id, an)); set(id, { state: 'done', writing: false, step: 'Running on a simulated board', live: true }); listen(); settled()
  }
  const settled = () => { if (ids.every(x => app.builds.get(x)?.state === 'done') && ([...app.live.values()].some(f => f.reports) || ids.some(x => boards.reports(x)))) panel.show('monitor') }
  /** Upload to a real Pico: now if one is there, else as soon as one is connected. */
  const real = async (id, r) => {
    const t = target(id), run = async dev => {
      if (!dev || busy || !alive()) return
      waiting = null; if (app.stale) return set(id, { state: 'failed', step: 'Not uploaded', detail: 'The source has changed since this build. Press Upload again.', action: null })
      busy = true
      try {
        await pico.write(dev, r.image, (step, at) => set(id, { state: 'run', writing: true, step: `Upload: ${step}`, at, action: null, detail: 'You can let go of BOOTSEL.' }))
        set(id, { state: 'done', writing: false, step: 'Written, running on the Pico', detail: null, real: true })
        if (alive()) {
          const back = waiting = () => { waiting = null; set(id, { real: false, step: 'Written, but the Pico is in its bootloader again', detail: 'BOOTSEL was still held. Plug it in without BOOTSEL to start the program.' }); panel.show('build') }
          setTimeout(() => { if (waiting === back) waiting = null }, 4000)
          await boards.renew(id, an); if (alive() && app.builds.get(id)?.real) settled()
        }
      } catch (e) {
        if (!(e instanceof pico.UploadError)) throw e
        console.info(e.title, e.cause || ''); set(id, { state: 'failed', writing: false, step: e.title, detail: e.message, action: { label: 'Try again', run: () => wait() } }); if (alive()) waiting = run       // or plug it in again
      } finally { busy = false }
    }
    const wait = async () => {
      app.live.delete(id)
      if (!isSecureContext) return set(id, { state: 'failed', step: 'Compiled, but USB needs a secure connection', detail: `The browser blocks USB on pages opened with http. Open https://${location.host}${location.pathname} instead. The draft here does not appear there, because the browser keeps it separately. Or save the UF2 file and copy it to the Pico.`, action: null })
      if (!pico.supported()) return set(id, { state: 'failed', step: 'Compiled, but this browser cannot reach USB devices', detail: 'Use Chrome or Edge on a computer, or save the UF2 file and copy it to the Pico.', action: null })
      const there = await pico.known(); if (!alive()) return; if (there.length === 1) return run(there[0])
      set(id, { state: 'wait', step: 'Compiled, waiting for the board', detail: null, action: { label: `Connect ${t.short}`, run: async () => { const dev = await pico.choose(); if (dev) run(dev); else if (alive() && !busy) set(id, { detail: 'No Pico chosen. It is in the list as "RP2 Boot" only if BOOTSEL was held while it was plugged in.' }) } } }); waiting = run
    }
    await wait()
  }
  await Promise.all(ids.map(async id => {
    const bad = [...an.problems.values()].flat().filter(p => p.severity === 'error' && (!p.targets.length || p.targets.includes(id))), { kit, prog } = jobs.get(id)
    set(id, { state: 'run', step: 'Start', at: 0, sim: !kit })
    if (kit ? bad.some(p => !doubtful(p)) : bad.length) { await sleep(250); set(id, { state: 'failed', step: plural(bad.length, 'error'), action: { label: 'Show', run: () => show(bad[0]) } }); return }
    if (kit && !prog.main) { set(id, { state: 'failed', step: 'No procedure to start with', action: { label: 'Add Main', run: act.addMain } }); return }
    let r
    if (kit) { r = await compile(id, kit, prog, set, alive, () => make(send)); if (!r) return; costs.note(app, id, r, prog, an, alive).then(() => panel.render()) } else for await (const s of build(an, id)) { r = s; if (!set(id, { step: `Simulated: ${s.step}`, at: s.at })) return }
    const compiled = kit ? 'Compiled' : 'Simulated', image = target(id).image
    set(id, { flash: r.flash, ram: r.ram, state: 'done', step: compiled, sim: !kit, runtime: kit && target(id).bare, detail: kit ? null : `The compiler in the browser does not cover ${target(id).short} ${target(id).bare ? 'programs with tasks, protected objects or delay statements' : `with the ${prof} runtime`} yet. Types were not checked, and the sizes are invented.`, save: kit && { label: `Save ${image.type}`, run: () => saveImage(id, r) } })
    if (!send) return
    const t = target(id)
    if (kit && id === 'esp32c3') return espUpload({ image: r.image, set: o => set(id, o), alive, stale: () => app.stale, claim: async port => { if (port && espBusy) return false; espBusy = !!port; if (port) await boards.release(port); return true }, done: settled })
    if (kit && t.link.real) {
      app.live.delete(id); if (t.link.api === 'WebUSB') return real(id, r)
      return boards.upload(id, r.image, { set: o => set(id, o), alive, analysis: an, done: settled })
    }
    if (app.devices.has(id)) return t.link.hold ? set(id, { state: 'wait', step: compiled, action: { label: `${t.short} is ready`, run: () => flash(id) } }) : flash(id)
    set(id, { state: 'wait', step: `${compiled}, waiting for the board`, action: { label: `Connect ${target(id).short}`, run: () => D.pickDevice(target(id), () => { app.devices.set(id, true); flash(id) }) } })
  }))
}
let ticker = null, t0 = 0
const since = () => (performance.now() - (t0 ||= performance.now())) / 1000
function listen() {
  if (ticker) return
  ticker = setInterval(() => { if (app.hold || document.hidden) return; for (const [tid, f] of app.live || []) for (const e of f.tick()) panel.push({ tid, time: since(), sim: true, name: `${e.sym.unit.name}.${e.sym.name}`, syms: [e.sym], value: e.value }) }, 700)
}

const shared = new Shared(app), share = () => shared.start()
const working = () => writing() ? 'A board is being written.' : [...app.builds.values()].some(b => b.state === 'run') ? 'A build is running.' : boards.reading ? 'The monitor is reading.' : ''
const kits = () => app.project.targets.map(id => kitFor(id, effective(target(id), app.project.profile)) || (target(id).bare && kitFor(id, 'light'))).filter(Boolean)
const offline = new Offline(app, { busy: working, kits, reset: () => { app.devices.clear(); START() } }), storage = () => offline.show()
gnat.get = path => offline.open(path)

// ---- commands ------------------------------------------------------------------------
const save = () => { if (app.session?.refuses('store')) return; app.editor.layout(); app.save(); S.save(app) }
// Symbols such as := and => are shown joined, unless this browser was told otherwise.
const PLAIN = `${SPACE}/plain-symbols`, plain = () => document.documentElement.classList.contains('plain-symbols')
try { document.documentElement.classList.toggle('plain-symbols', !!localStorage.getItem(PLAIN)) } catch { /* blocked */ }
const ligatures = () => { const off = document.documentElement.classList.toggle('plain-symbols'); try { off ? localStorage.setItem(PLAIN, '1') : localStorage.removeItem(PLAIN) } catch { /* blocked */ } toast(off ? 'Ligatures are off.' : 'Ligatures are on.') }
const C = (group, title, key, run, more = []) => ({ group, title, key, run, more })
const commands = [
  C('Run', 'Check', 'Mod+R', () => make(false)), C('Run', 'Upload', 'Mod+U', () => make(true)), C('Run', 'Serial monitor', 'Mod+Shift+M', () => panel.show('monitor')),
  C('Run', 'Costs', null, () => panel.show('costs')), C('Run', 'Show disassembly', 'Alt+4', () => app.disassemble()), C('Run', 'Choose targets', null, targetsPop), C('Run', 'Choose runtime', null, runtimeMenu), C('Run', 'Describe the runtime', null, describeRuntime),
  C('Go to', 'Symbol', 'Mod+P', () => palette('', sources)), C('Go to', 'Symbol in this package', 'Mod+Shift+O', act.outline), C('Go to', 'Declaration, then body', 'F12', () => app.definition()), C('Go to', 'Spec or body', 'Mod+F12', () => app.otherPart(), ['Alt+O']),
  C('Go to', 'References', 'Shift+F12', () => app.references()), C('Go to', 'About this name', 'Mod+I', () => costs.here(app, anchor())), C('Go to', 'Next subprogram', 'Alt+ArrowDown', () => app.step(1)), C('Go to', 'Previous subprogram', 'Alt+ArrowUp', () => app.step(-1)),
  C('Go to', 'Back', isMac ? 'Mod+[' : 'Alt+ArrowLeft', () => app.go(-1)), C('Go to', 'Forward', isMac ? 'Mod+]' : 'Alt+ArrowRight', () => app.go(1)), C('Go to', 'Next problem', 'F8', () => nextProblem(1)), C('Go to', 'Previous problem', 'Shift+F8', () => nextProblem(-1)),
  C('Change', 'Fixes and refactorings', 'Mod+.', () => actions(), ['Alt+Enter']), C('Change', 'Rename', 'F2', () => rename()), C('Change', 'Move to package', 'F6', () => move()), C('Change', 'Extract procedure', 'Mod+Shift+E', extractProc), C('Change', 'Extract constant', 'Mod+Shift+K', extractConst),
  C('Change', 'Named or positional arguments', 'Mod+Shift+A', named), C('Change', 'Organize with clauses', 'Mod+Shift+L', withs), C('Change', 'Create missing bodies', null, () => docInfoSafe(app.doc) && !app.isMain(app.doc) ? bodies() : toast('Open one of your packages first.')), C('Change', 'Comment lines', 'Mod+/', () => app.editor.comment(), ['Mod+Shift+/']), C('Go to', 'Find in package', 'Mod+F', () => app.editor.find()), C('Change', 'Undo', 'Mod+Z', () => app.undo()), C('Change', 'Redo', 'Mod+Y', () => app.redo(), ['Mod+Shift+Z']),
  C('Project', 'Commit or save', 'Mod+S', save), C('Project', 'New package', null, () => newPackage()), C('Project', 'Delete this package', null, () => { const i = docInfoSafe(app.doc); if (!i || app.isMain(app.doc) || i.name === 'board') return toast('Open one of your packages first.'); app.deletePackage(i.name) }),
  C('Project', 'Add crate', null, () => addCrate(app)), C('Project', 'Remove crate', null, () => app.project.crates.length ? menu($('add-crate'), app.project.crates.map(n => ({ label: n, run: () => app.apply(removeCrate(n)) })), 'Remove crate') : toast('Only the presets of the selected targets are in use.')), C('Project', 'New project', null, () => D.newProject(app)), C('Project', 'Open from Git', null, () => S.openGit(app)), C('Project', 'Open folder on disk', null, () => S.openDisk(app)), C('Project', 'Get changes of others', null, () => S.pull(app)), C('Project', 'Derived files', null, () => derived(app)), C('Project', 'Add CI template', null, () => addCI(app)), C('Project', 'Share session', null, share),
  C('View', 'Commands', 'Mod+Shift+P', () => palette('>', sources), ['F1']), C('View', 'Package list', 'Alt+1', () => side(true)), C('View', 'Source', 'Alt+2', () => app.editor.view.focus()), C('View', 'Results', 'Alt+3', () => { panel.show(panel.tab); $('tabs').querySelector('[aria-selected=true]').focus() }),
  C('View', 'Close results', null, closePanel), C('View', 'Ligatures on or off', null, ligatures), C('View', 'Keyboard shortcuts', 'Mod+Shift+?', keysheet), C('View', 'Offline and storage', null, storage), C('View', 'Update the IDE', null, () => offline.update ? offline.updating() : toast('There is no other version ready.')), C('View', 'What is real here', null, about),
]
function keysheet() { const g = new Map(); for (const c of commands) if (c.key) (g.get(c.group) || g.set(c.group, []).get(c.group)).push(c); g.get('Change').push({ title: 'Complete a name', key: 'Mod+ ' }); D.keys([...g]) }
function about() { D.about(app, () => { setTimeout(() => D.guard(app, () => { app.devices.clear(); START(); toast('Back to the start.') })) }) }
function nextProblem(d) { const l = app.allProblems().sort((a, b) => a.doc.localeCompare(b.doc) || a.from - b.from); if (!l.length) return toast('No problems.'); const at = p => p.doc.localeCompare(app.doc) || p.from - app.editor.pos; const p = d > 0 ? l.find(x => at(x) > 0) || l[0] : l.filter(x => at(x) < 0).pop() || l.at(-1); app.open(p.doc, null, { pos: p.from }); toast(app.problemText(p), p.severity === 'error' ? 'error' : '') }

const pathOf = s => { const o = []; for (let x = s.scope?.owner; x; x = x.scope?.owner) o.unshift(x === x.unit.main ? x.unit.name : x.name); return o.join('.') }
const entry = (s, boost = 0) => ({ name: s === s.unit.main ? s.unit.name : s.name, path: s === s.unit.main ? (s.unit.crate ? `crate ${s.unit.crate}` : s.kind === 'subprogram' ? 'starts here' : '') : pathOf(s) + (s.unit.board ? ` (${target(s.unit.board).short})` : ''), sig: s === s.unit.main ? '' : signature(s), mark: mark(s), boost, run: () => app.goto(s.kind === 'subprogram' ? app.bodyOf(s) || s : s) })
const sources = {
  all: () => { const an = app.analysis(), out = [], ws = app.worlds(), seen = new Set()
    for (const w of ws) for (const u of w.units) { if (seen.has(u) || !u.main) continue; seen.add(u); if (u.crate) { out.push(entry(u.main, -25)); continue } if (u.board && u.board !== app.board) continue
      for (const s of u.symbols) if ((s === u.main ? u.part === 'spec' || !an.units.has(docId(u.name, 'spec', u.board)) : /package|subprogram|type|object|task|protected/.test(s.kind) && !s.loop && s.scope?.owner && !/subprogram/.test(s.scope.owner.kind === 'subprogram' && s.scope.owner !== u.main ? 'subprogram' : '')) && w.canonical(s) === s) out.push(entry(s, s === u.main ? 5 : 0)) }
    return out },
  '>': () => commands.map(c => ({ name: c.title, path: c.group, key: c.key, run: () => c.run(), mark: null })),
  '@': () => { const u = app.unitFor(app.doc); return u ? u.symbols.filter(s => s === u.main || (/package|subprogram|type|object|task|protected/.test(s.kind) && !s.loop)).map((s, i) => ({ ...entry(s, -i / 1000), run: () => app.goto(s) })) : [] },
}

const keyOf = e => { const k = e.key === 'Dead' || (e.altKey && /^(Digit|Key)/.test(e.code)) ? e.code.replace(/^(Digit|Key)/, '') : e.key; return [(isMac ? e.metaKey : e.ctrlKey) && 'Mod', e.shiftKey && 'Shift', e.altKey && 'Alt', k.length === 1 ? k.toUpperCase() : k].filter(Boolean).join('+') }
const bound = new Map(commands.flatMap(c => [c.key, ...c.more].filter(Boolean).map(k => [k, c])))
// Where / needs Shift (German keyboards), Ctrl+/ arrives as Ctrl+Shift+/.
addEventListener('keydown', e => {
  if (e.isComposing || e.getModifierState?.('AltGraph')) return
  const k = keyOf(e), c = bound.get(k); if (!c) return
  const inDialog = document.querySelector('dialog[open]'), field = e.target.matches?.('input,textarea,select')
  if (field && /^Mod\+(Shift\+)?(Z|Y|A)$/.test(k)) return
  if (/^(F2|F6|F12|Shift\+F12|Delete)$/.test(k) && e.target.closest?.('#tree')) return
  e.preventDefault(); e.stopPropagation(); if (inDialog && !inDialog.classList.contains('palette')) return
  inDialog?.close(); c.run()
}, true)

// ---- layout --------------------------------------------------------------------------
function splitter(el, prop, min, max, read) {
  const set = v => { document.documentElement.style.setProperty(prop, Math.round(Math.max(min, Math.min(max(), v))) + 'px') }, get = () => parseFloat(getComputedStyle(document.documentElement).getPropertyValue(prop))
  el.addEventListener('pointerdown', e => { e.preventDefault(); el.setPointerCapture(e.pointerId); const m = x => set(read(x)); el.addEventListener('pointermove', m); el.addEventListener('pointerup', () => el.removeEventListener('pointermove', m), { once: true }) })
  el.addEventListener('keydown', e => { const d = { ArrowLeft: -24, ArrowRight: 24, ArrowUp: 24, ArrowDown: -24 }[e.key]; if (d) { set(get() + d); e.preventDefault() } })
}
splitter($('split'), '--side', 170, () => innerWidth - 260, e => e.clientX)
splitter($('hsplit'), '--low', 110, () => innerHeight - 220, e => innerHeight - $('status').offsetHeight - e.clientY)

const btn = (id, ...k) => fill($(id), ...k)
btn('nav-toggle', icon('menu')); btn('check', icon('check'), h('span', 'Check')); btn('upload', icon('upload'), h('span', 'Upload')); btn('find', icon('search', 16), h('span', 'Go to symbol'), h('kbd', keyLabel('Mod+P'))); btn('more', icon('dots'))
btn('add-package', icon('plus', 16)); btn('add-crate', icon('plus', 16)); btn('back', icon('back', 16)); btn('fwd', icon('fwd', 16)); btn('refactor', icon('wand', 16), h('span', 'Refactor')); btn('panel-toggle', icon('close', 16)); $('project').append(icon('down', 14))
$('check').title = keyLabel('Mod+R'); $('check').setAttribute('aria-label', 'Check'); $('upload').title = keyLabel('Mod+U'); $('upload').setAttribute('aria-label', 'Upload'); $('refactor').title = keyLabel('Mod+.'); $('refactor').setAttribute('aria-label', 'Refactor'); $('find').setAttribute('aria-label', 'Go to symbol')
function side(on, focus = true) {
  document.body.classList.toggle('side-open', on); const open = document.body.classList.contains('side-open'); $('nav-toggle').setAttribute('aria-expanded', String(open))
  if (open && focus) $('tree').querySelector('[tabindex="0"]')?.focus()
}
function closePanel() { const had = $('panel').contains(document.activeElement); document.body.classList.remove('panel-open'); if (had) app.editor.view.focus() }
$('side').addEventListener('keydown', e => { if (e.key === 'Escape' && document.body.classList.contains('side-open')) { side(false); if (innerWidth <= 820) $('nav-toggle').focus(); else app.editor.view.focus() } })
const on = (id, f) => { $(id).onclick = f }
on('nav-toggle', () => side()); on('check', () => make(false)); on('upload', () => make(true)); on('targets', targetsPop); on('runtime', runtimeMenu); on('find', () => palette('', sources))
on('add-package', () => newPackage()); on('add-crate', () => addCrate(app)); on('back', () => app.go(-1)); on('fwd', () => app.go(1)); on('refactor', e => actions(e.currentTarget)); on('panel-toggle', closePanel)
on('commit', save); on('st-storage', save); on('st-problems', () => panel.show('problems')); on('about', about); if (VERSION.channel === 'beta') $('about').textContent = 'Click dummy, beta'; on('session', share); on('net', storage); on('update', () => offline.updating())
on('project', e => menu(e.currentTarget, [{ label: 'New project…', run: () => D.newProject(app) }, { label: 'Open from Git…', run: () => S.openGit(app) }, { label: 'Open folder on disk…', run: () => S.openDisk(app) }, 'line', { label: app.storage.kind === 'git' ? 'Commit…' : app.storage.kind === 'disk' ? (app.away ? 'Reconnect folder' : 'Save to folder') : 'Store project…', key: 'Mod+S', run: save }, app.storage.kind !== 'browser' && { label: 'Get changes of others', run: () => S.pull(app) }, { label: 'Derived files…', run: () => derived(app) }, { label: 'Add CI template…', run: () => addCI(app) }], 'Project'))
on('more', e => menu(e.currentTarget, [{ label: 'Commands', key: 'Mod+Shift+P', run: () => palette('>', sources) }, { label: 'Serial monitor', key: 'Mod+Shift+M', run: () => panel.show('monitor') }, { label: app.session ? 'People in this session' : 'Share session…', run: share }, { label: 'Keyboard shortcuts', key: 'Mod+Shift+?', run: keysheet }, { label: plain() ? 'Turn ligatures on' : 'Turn ligatures off', run: ligatures }, { label: 'Offline and storage', run: storage }, 'line', { label: 'What is real here', run: about }]))
addEventListener('pointerdown', e => { if (document.body.classList.contains('side-open') && !e.target.closest('#side,#nav-toggle,.float,dialog')) side(false) })

const tree = new Tree($('tree'), app, act), panel = new Panel(app, act); app.disassemble = key => panel.asm.show(key)
const boards = act.boards = new Boards(app, { rows: l => panel.push(...l.map(r => ({ ...r, time: since() }))), draw: () => { if (panel.tab === 'monitor' || panel.tab === 'build') panel.render() } })
const draw = () => { tree.render(); header(app); editorHead(app, act); status(app); crates($('crates'), app, act); if (panel.tab !== 'monitor') panel.render() }
let frame = 0, choosing = null
setHome(el => { const r = el?.dataset?.key && [...$('tree').querySelectorAll('[role=treeitem]')].find(x => x.dataset.key === el.dataset.key); r ? r.focus() : app.editor.view.focus() })
for (const e of ['pagehide', 'visibilitychange']) addEventListener(e, () => { if (e === 'pagehide' || document.hidden) app.flush() })
app.on(what => {
  if (what === 'load') { app.away = false; runNo++; boards.reset(); panel.log = []; panel.only = null; panel.asm.reset(); closeAll(); return }      // a running build or upload belongs to the old project
  if (what === 'project' && app.project) restoreCrates(app)
  if (!app.project || !app.doc) return
  if (what === 'refs') return panel.show('refs')
  if (what === 'apart') { if (!choosing?.open) choosing = D.apart(app, () => S.connect(app)); return }
  if (what === 'width' || what === 'saved') return status(app)
  if (what === 'cursor') { editorHead(app, act); panel.asm.follow(); return tree.render() }
  if (what === 'doc' && innerWidth <= 820) side(false, false)
  cancelAnimationFrame(frame); frame = requestAnimationFrame(draw)
})
app.mount($('editor'))
onBreakdown(e => { if (e.again) toast(`${e.message} What you just asked for was not done.`, 'error'); else { const opening = !window.adaIde; setTimeout(() => D.brokenDown(app, e, opening)) } })      // later: the key that is being pressed must not press a button of the dialog
if (!app.restore()) START()
S.connect(app); addEventListener('focus', () => S.look(app))
draw()
shared.back = () => { if (!app.restore()) START(); S.connect(app) }; shared.recall(); fromAddress(shared)
window.adaIde = { app, setSpeed, commands, offline }     // for the browser tests
offline.start().catch(e => console.warn(e))

