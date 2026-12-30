// SPDX-License-Identifier: AGPL-3.0-or-later
// Things that float: toast, menu, palette, the refactoring box, dialogs.
import { h, $, fill, icon, keyLabel } from './dom.js'
import { inline } from './code.js'

/** Where the keyboard goes when the element it came from is gone. */
let home = () => {}
export const setHome = f => { home = f }
const goBack = el => { if (el?.isConnected && el !== document.body && !el.disabled) el.focus(); else home(el) }

let toastT
export function toast(msg, kind = '', action) {
  const el = $('toast'); clearTimeout(toastT)
  fill(el, h('span', msg), action && h('button', { onclick: () => { el.hidden = true; action.run() } }, action.label))
  el.className = kind; el.hidden = false; if (el.showPopover) { if (el.matches(':popover-open')) el.hidePopover(); el.showPopover() }      // above an open dialog
  toastT = setTimeout(() => { el.hidden = true }, kind === 'error' ? 8000 : 5000)
}

let closeFloat = null, openAt = null, asking = null, due = 0
export const closeAll = () => { const c = closeFloat; closeFloat = null; openAt = null; asking = null; c?.() }
/** Somebody else has changed the source: what the open refactoring box shows is worked out anew. */
export const recheck = () => { if (asking && !due) due = setTimeout(() => { due = 0; asking?.() }, 120) }
function float(el, anchor, { focusBack = true } = {}) {
  const again = closeFloat && openAt === anchor; closeAll(); if (again) return null       // its own button closes it
  const back = document.activeElement; openAt = anchor
  document.body.append(el)
  const m = 8; let r
  const place = () => { if (!r || anchor.isConnected !== false) r = anchor.getBoundingClientRect(); const w = el.offsetWidth, ht = el.offsetHeight
  el.style.left = Math.max(m, Math.min(r.left, innerWidth - w - m)) + 'px'
  const top = r.bottom + 6 + ht > innerHeight - m && r.top - ht - 6 > m ? r.top - ht - 6 : Math.min(r.bottom + 6, Math.max(m, innerHeight - ht - m))
  el.style.top = top + 'px' }
  place(); const ro = new ResizeObserver(place); ro.observe(el); const later = () => { place(); setTimeout(place, 150) }; addEventListener('resize', later)      // the editor lays its text out a moment later
  const out = e => { if (!el.contains(e.target) && !anchor.contains?.(e.target)) closeAll() }
  const esc = e => { if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); closeAll() } }
  const left = e => { if (e.relatedTarget && !el.contains(e.relatedTarget) && !anchor.contains?.(e.relatedTarget)) closeAll() }
  setTimeout(() => { if (el.isConnected) addEventListener('pointerdown', out, true) }); addEventListener('keydown', esc, true); el.addEventListener('focusout', left)
  anchor.setAttribute?.('aria-expanded', 'true')
  closeFloat = () => { ro.disconnect(); removeEventListener('resize', later); removeEventListener('pointerdown', out, true); removeEventListener('keydown', esc, true); el.removeEventListener('focusout', left); const had = el.contains(document.activeElement); el.remove(); anchor.setAttribute?.('aria-expanded', 'false'); if (had && focusBack) goBack(back) }
  return el
}

/** items: { label, key, run, disabled, note } or 'line' or { head } */
export function menu(anchor, items, label = 'Menu') {
  const run = it => { closeAll(); it.run() }
  const el = h('div.float.menu', { role: 'menu', 'aria-label': label }, items.filter(Boolean).map(it => it === 'line' ? h('hr') : it.head ? h('div.head', it.head) :
    h('button', { role: 'menuitem', 'aria-disabled': it.disabled ? 'true' : null, onclick: () => !it.disabled && run(it) }, h('span', it.label, it.note && h('small', it.note)), it.key && h('kbd', keyLabel(it.key)))))
  const move = d => { const b = [...el.querySelectorAll('button')], i = b.indexOf(document.activeElement); b[(i + d + b.length) % b.length]?.focus() }
  el.addEventListener('keydown', e => {
    if (e.key === 'ArrowDown') move(1); else if (e.key === 'ArrowUp') move(-1); else if (e.key === 'Escape') closeAll(); else if (e.key === 'Tab') closeAll()
    else if (/^\w$/.test(e.key) && !e.ctrlKey) [...el.querySelectorAll('button')].find(b => b.textContent.toLowerCase().startsWith(e.key.toLowerCase()))?.focus(); else return
    if (e.key !== 'Tab') { e.preventDefault(); e.stopPropagation() }
  })
  float(el, anchor); el.querySelector('button')?.focus(); return el
}
export function popover(anchor, label, ...kids) {
  const el = h('div.float.pop', { role: 'dialog', 'aria-label': label }, kids)
  el.addEventListener('keydown', e => { if (e.key === 'Escape') { e.stopPropagation(); closeAll() } })
  float(el, anchor); el.querySelector('input,button')?.focus(); return el
}

/** One side of a change: a line of Ada, or a word that says what happened to a whole package. */
const side = (c, k, tag) => c[k] !== undefined && h(tag, c.whole ? c[k] : inline(c[k], { names: c.names?.(k) }))
/** One text field whose outcome is computed while typing. compute(value, ...whether each of checks is ticked) -> { error } | { summary, changes } */
export function ask(anchor, { title, value = '', action, hint, compute, run, options = [], checks = [] }) {
  const flags = checks.map(c => c.value ?? false); let timer, result = null, wanted = 0      // when Enter was pressed although it did not work at that moment
  const input = h('input', { id: 'ask', type: 'text', autocomplete: 'off', spellcheck: 'false', 'aria-describedby': 'ask-out', list: options.length ? 'ask-list' : null })
  input.value = value
  const out = h('div.out', { id: 'ask-out', 'aria-live': 'polite' }), detail = h('div.changes'), ok = h('button.primary', { type: 'submit' }, action)
  const ticks = checks.map((c, i) => h('label.tick', h('input', { id: c.id || 'ask-check', type: 'checkbox', checked: flags[i], onchange: e => { flags[i] = e.target.checked; now() } }), c.label))
  const now = () => {
    clearTimeout(timer); result = compute(input.value.trim(), ...flags)
    out.className = 'out' + (result.error && input.value.trim() !== value ? ' bad' : ''); out.textContent = result.error || result.text || ''
    ok.disabled = !!result.error; fill(detail, (result.changes || []).slice(0, 40).map((c, i, l) => h('div.change', c.where !== l[i - 1]?.where && h('b', c.where), side(c, 'was', 'del'), side(c, 'now', 'ins'))))
    detail.hidden = !result.changes?.length
  }
  const send = () => { now(); if (result.error) { wanted = Date.now(); return } const r = result; closeAll(); run(r, input.value.trim()) }
  const form = h('form.float.ask', { onsubmit: e => { e.preventDefault(); send() } },
    h('label', { for: 'ask' }, title), h('div.row', input, ok), options.length > 0 && h('datalist', { id: 'ask-list' }, options.map(o => h('option', { value: o }))), hint && h('p.dim', hint), ticks, out, detail)
  form.addEventListener('keydown', e => { if (e.key === 'Escape') { e.stopPropagation(); closeAll() } })
  // The button may be off for a moment: right after typing, or while the text of somebody else is half written. Enter counts all the same.
  input.addEventListener('keydown', e => { if (e.key !== 'Enter' || e.isComposing || !ok.disabled) return; e.preventDefault(); send() })
  input.addEventListener('input', () => { wanted = 0; ok.disabled = true; clearTimeout(timer); timer = setTimeout(now, 120) })
  float(form, anchor); asking = () => { if (!form.isConnected) return; now(); if (!result.error && Date.now() - wanted < 3000) send() }; now(); input.focus(); input.select(); return form
}

// ---- palette ---------------------------------------------------------------
function score(q, s) {
  if (!q) return 1; const a = s.toLowerCase(); let i = a.indexOf(q); if (i >= 0) return 100 - i - (a.length - q.length) * 0.2 + (i === 0 || /[._ ]/.test(a[i - 1]) ? 30 : 0)
  let k = 0, n = 0, last = -2; for (let j = 0; j < a.length && k < q.length; j++) if (a[j] === q[k]) { n += j === last + 1 ? 3 : j === 0 || /[._ ]/.test(a[j - 1]) ? 4 : 0; last = j; k++ }
  return k === q.length ? n - a.length * 0.1 : -1e9
}
export function palette(start, sources) {
  closeAll()
  const back = document.activeElement, dlg = h('dialog.palette', { 'aria-label': 'Go to symbol or run command' })
  const input = h('input', { id: 'palette-input', type: 'text', role: 'combobox', 'aria-expanded': 'true', 'aria-controls': 'palette-list', autocomplete: 'off', spellcheck: 'false', 'aria-label': 'Symbol or command' }), list = h('ul', { id: 'palette-list', role: 'listbox' })
  let rows = [], at = 0
  const show = i => { at = (i + rows.length) % (rows.length || 1); [...list.children].forEach((x, j) => x.setAttribute('aria-selected', j === at)); list.children[at]?.scrollIntoView({ block: 'nearest' }); input.setAttribute('aria-activedescendant', rows.length ? 'pal-' + at : '') }
  const run = r => { dlg.close(); r.run() }
  const update = () => {
    const mode = /^[>@]/.test(input.value) ? input.value[0] : '', q = input.value.slice(mode ? 1 : 0).trim().toLowerCase()
    input.placeholder = 'Go to symbol. Type > for commands, @ for this package'
    rows = sources[mode || 'all']().map(r => [Math.max(score(q, r.name), r.path && q.includes('.') ? score(q, r.path + '.' + r.name) : -1e9) + (r.boost || 0), r]).filter(x => x[0] > -1e8).sort((a, b) => q ? b[0] - a[0] : (b[1].boost || 0) - (a[1].boost || 0)).slice(0, 60).map(x => x[1])
    fill(list, rows.map((r, i) => h('li', { role: 'option', id: 'pal-' + i, onclick: () => run(r), onpointermove: () => i !== at && show(i) }, r.mark, h('span.name', r.name), h('span.path', r.path || ''), r.sig && h('span.sig', inline(r.sig)), r.key && h('kbd', keyLabel(r.key)))))
    if (!rows.length) fill(list, h('li.none', 'Nothing by that name.')); show(0)
  }
  input.addEventListener('input', update)
  input.addEventListener('keydown', e => { if (e.key === 'ArrowDown') show(at + 1); else if (e.key === 'ArrowUp') show(at - 1); else if (e.key === 'Enter') { if (rows[at]) run(rows[at]) } else return; e.preventDefault() })
  dlg.append(input, list); dlg.addEventListener('close', () => { dlg.remove(); if (!document.activeElement || document.activeElement === document.body) goBack(back) }); dlg.addEventListener('pointerdown', e => { if (e.target === dlg) dlg.close() })
  document.body.append(dlg); dlg.showModal(); input.value = start; update(); input.focus(); return dlg
}

/** For dialogs that need the network, when there is none. */
export const offline = (what = 'This needs a network.') => navigator.onLine === false && h('p.note', { role: 'status' }, `You are offline. ${what}`)

/** body(close) returns the content; buttons: [{ label, primary, run(fail, signal) -> false keeps it open, submit }]. The signal is aborted once the dialog is closed. */
export function dialog(title, body, buttons = [], { wide = false } = {}) {
  closeAll(); const back = document.activeElement, dlg = h(`dialog.sheet${wide ? '.wide' : ''}`, { 'aria-labelledby': 'dlg-title' }), close = () => dlg.close(), closed = new AbortController()
  const err = h('p.bad', { role: 'alert', hidden: true }), fail = m => { err.textContent = m; err.hidden = !m; return false }
  let busy = false      // a button that asks a server must not be pressed twice
  const press = async b => { if (!b.run) return close(); if (busy) return; busy = true; form.setAttribute('aria-busy', 'true'); fail(''); try { if (await b.run(fail, closed.signal) !== false) close() } finally { busy = false; form.removeAttribute('aria-busy') } }
  const form = h('form', { onsubmit: e => { e.preventDefault(); const b = buttons.find(x => x.primary); if (b) press(b) } },
    h('header', h('h2', { id: 'dlg-title' }, title), h('button.quiet', { type: 'button', 'aria-label': 'Close', onclick: close }, icon('close'))),
    h('div.body', body(close, dlg)), err,
    buttons.length > 0 && h('footer', buttons.map(b => h(`button${b.primary ? '.primary' : ''}`, { type: b.primary ? 'submit' : 'button', onclick: b.primary ? null : () => press(b) }, b.label))))
  dlg.append(form); dlg.addEventListener('close', () => { closed.abort(); dlg.remove(); if (!document.activeElement || document.activeElement === document.body) goBack(back) }); document.body.append(dlg); dlg.showModal()
  dlg.querySelector('.body input, .body button, .body select')?.focus(); return dlg
}

/** Trimmed lines, and where they begin */
const lines = s => { let at = 0; const l = s.split('\n'); return [l.map(x => x.trim()), l.map(x => { const from = at + x.search(/\S|$/); at += x.length + 1; return from })] }
/** Line changes between two versions of the project, for previews: { id, where, was, now, at: { was, now } }, at: where these lines begin. whole: was or now tells about the package. */
export function changesOf(a, b, label) {
  const out = []
  for (const id of new Set([...Object.keys(a), ...Object.keys(b)])) {
    if (a[id] === b[id]) continue
    if (a[id] === undefined) { out.push({ id, whole: true, where: label(id), now: 'new' }); continue }
    if (b[id] === undefined) { out.push({ id, whole: true, where: label(id), was: 'removed' }); continue }
    const [x, X] = lines(a[id]), [y, Y] = lines(b[id]), n = x.length, m = y.length
    const L = Array.from({ length: n + 1 }, () => new Uint16Array(m + 1)); for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i][j] = x[i] === y[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1])
    let i = 0, j = 0; while (i < n || j < m) { if (i < n && j < m && x[i] === y[j]) { i++; j++; continue } const del = [], ins = [], p = i, q = j; while ((i < n || j < m) && !(i < n && j < m && x[i] === y[j])) { if (j >= m || (i < n && L[i + 1][j] >= L[i][j + 1])) del.push(x[i++]); else ins.push(y[j++]) } for (let k = 0; k < Math.max(del.length, ins.length); k++) if (del[k] || ins[k]) out.push({ id, where: label(id), was: del[k] || undefined, now: ins[k] || undefined, at: { was: X[p + k], now: Y[q + k] } }) }
  }
  // Lines that only moved say nothing new.
  const gone = new Map(); for (const c of out) if (c.was) gone.set(c.was, (gone.get(c.was) || 0) + 1)
  const moved = new Map(); for (const c of out) if (c.now && gone.get(c.now) > (moved.get(c.now) || 0)) { moved.set(c.now, (moved.get(c.now) || 0) + 1); c.now = undefined }
  for (const c of out) if (c.was && moved.get(c.was) > 0) { moved.set(c.was, moved.get(c.was) - 1); c.was = undefined }
  return out.filter(c => c.was || c.now)
}
