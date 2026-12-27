// SPDX-License-Identifier: AGPL-3.0-or-later
/** h('button.primary', { onclick }, 'Text', child) */
export function h(tag, attrs, ...kids) {
  const [name, ...cls] = tag.split('.'), el = document.createElement(name || 'div')
  if (cls.length) el.className = cls.join(' ')
  if (attrs && (typeof attrs !== 'object' || attrs.nodeType || Array.isArray(attrs))) { kids.unshift(attrs); attrs = null }
  for (const [k, v] of Object.entries(attrs || {})) {
    if (v === undefined || v === null || v === false) continue
    if (k.startsWith('on')) el.addEventListener(k.slice(2), v)
    else if (k === 'class') el.className += ' ' + v
    else if (k in el && typeof v !== 'string') el[k] = v
    else el.setAttribute(k, v === true ? '' : v)
  }
  el.append(...kids.flat(9).filter(x => x !== null && x !== undefined && x !== false))
  return el
}
export const $ = id => document.getElementById(id)
export const fill = (el, ...kids) => { el.replaceChildren(...kids.flat(9).filter(x => x !== null && x !== undefined && x !== false)); return el }

/** Redraw part of the page without losing the keyboard's place in it. */
export function keepFocus(el, draw, fallback) {
  const a = document.activeElement; if (!a || a === el || !el.contains(a)) return draw()
  const same = () => [...el.querySelectorAll(a.tagName)].filter(x => x.textContent === a.textContent && x.className === a.className), id = a.id, n = same().indexOf(a), all = [...el.querySelectorAll('button')].indexOf(a)
  draw(); if (a.isConnected && document.activeElement === a) return
  const b = (id && document.getElementById(id)) || same()[Math.max(0, n)] || (all >= 0 && el.querySelectorAll('button')[all]); (b && !b.disabled ? b : fallback)?.focus({ preventScroll: true })
}

const ICONS = {
  check: 'M4 10.5 8.2 15 16 5.5', upload: 'M4 10h11M10.5 5l5 5-5 5', plus: 'M10 4v12M4 10h12', close: 'M5 5l10 10M15 5 5 15',
  save: 'M10 3.500V12.500M6.500 9.500l3.500 3.500 3.500-3.500M4 16.500h12', chevron: 'M7 5l5 5-5 5', down: 'M5 7.5l5 5 5-5', search: 'M9 4a5 5 0 1 0 0 10A5 5 0 0 0 9 4zM12.7 12.7 17 17', usb: 'M10 17V4M7.5 6.5 10 3.5l2.500 3M10 13 6 10.500V8M10 11l4-2V6.500',
  people: 'M7.500 9.500a2.700 2.700 0 1 0 0-5.400 2.700 2.700 0 0 0 0 5.400zM2.500 16c0-3 2-4.500 5-4.500s5 1.500 5 4.500M13 9.200a2.300 2.300 0 1 0-1-4.400M14.500 11.700c2 .4 3 1.800 3 4.300',
  menu: 'M3 5.500h14M3 10h14M3 14.500h14', monitor: 'M3 4h14v9H3zM7 16.500h6', branch: 'M6 4v12M6 12c0-4 8-2 8-7M4.500 4h3M4.500 16h3M12.500 5h3', folder: 'M3 5h5l2 2h7v9H3z', back: 'M12 4 6 10l6 6', fwd: 'M8 4l6 6-6 6', dots: 'M5 10h.01M10 10h.01M15 10h.01', wand: 'M4 16 13 7M12 3v3M17 8h-3M15.500 4.500 14 6',
}
export function icon(name, size = 18) {
  const s = document.createElementNS('http://www.w3.org/2000/svg', 'svg')
  s.setAttribute('viewBox', '0 0 20 20'); s.setAttribute('width', size); s.setAttribute('height', size); s.setAttribute('aria-hidden', 'true'); s.classList.add('icon')
  const p = document.createElementNS('http://www.w3.org/2000/svg', 'path'); p.setAttribute('d', ICONS[name]); s.append(p); return s
}
export const kb = n => n < 1000 ? plural(n, 'byte') : n >= 1024 * 1024 ? `${+(n / 1048576).toFixed(1)} MB` : `${n >= 10240 ? Math.round(n / 1024) : (n / 1024).toFixed(1)} KB`
/** An element that is made for the width of the window, and made anew when that changes, as long as it is on the page. */
export function fitted(make) {
  if (!makers) { makers = new WeakMap(); addEventListener('resize', () => { for (const el of document.querySelectorAll('.fitted')) el.replaceWith(fitted(makers.get(el))) }) }
  const el = make(); el.classList.add('fitted'); makers.set(el, make); return el
}
let makers = null      // weak: make can hold a whole analysis, and pop-ups come and go with each word
export const plural = (n, w, ws = w + 's') => `${n} ${n === 1 ? w : ws}`
export const isMac = /Mac|iP(hone|ad)/.test(navigator.platform)
export const keyLabel = k => k.split('+').map(x => ({ Mod: isMac ? '⌘' : 'Ctrl', Shift: isMac ? '⇧' : 'Shift', Alt: isMac ? '⌥' : 'Alt', ArrowLeft: '←', ArrowRight: '→', ArrowUp: '↑', ArrowDown: '↓', ' ': 'Space' })[x] || x.toUpperCase().replace(/^(.{2,})$/, x)).join(isMac ? '' : '+')
