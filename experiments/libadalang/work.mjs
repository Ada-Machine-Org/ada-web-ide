// SPDX-License-Identifier: AGPL-3.0-or-later
// The measurements themselves; the same code runs in Node and in a worker of a browser.
import { Lal } from './lal.mjs'

const clock = f => { const t = performance.now(), r = f(); return [performance.now() - t, r] }
const middle = l => [...l].sort((a, b) => a - b)[l.length >> 1], round = n => Math.round(n * 10) / 10
/** A change that is legal in every package and body: a pragma after the first `is` that ends a line, on the same line. */
export const edited = (text, i) => i % 2 ? text : text.replace(/\bis[ \t]*\n/, 'is pragma Assert (True);\n')

/** case: { name, files, own, edit: names of units to change, ask: [{ name, line, column }] }; -> times in ms, the middle and the longest one */
export function measure(module, c, runs = 7, edits = 12) {
  const t = {}, note = (k, ms) => (t[k] ??= []).push(ms); let lal, all
  for (let i = 0; i < runs; i++) {
    note('start', clock(() => lal = new Lal(module))[0])
    note('take the sources', clock(() => lal.open(c.files))[0])
    note('parse the project', clock(() => lal.call('parse', { names: c.own }))[0])
    const [ms, r] = clock(() => lal.call('resolve', { names: c.own })); note('resolve all names', ms); all = r
    note('resolve again', clock(() => lal.call('resolve', { names: c.own }))[0])
  }
  const memory = lal.memory
  const found = c.ask.map(a => lal.call('references', { ...a, names: c.own }).references.length)
  for (const a of c.ask) for (let i = 0; i < 5; i++) note('references', clock(() => lal.call('references', { ...a, names: c.own }))[0])
  for (const name of c.edit) for (let i = 0; i < edits; i++) {
    const text = edited(c.files[name], i), [set] = clock(() => lal.set(name, text)), [one] = clock(() => lal.call('resolve', { names: [name] })), [rest] = clock(() => lal.call('resolve', { names: c.own }))
    note('edit: parse', set); note('edit: and resolve that unit', set + one); note('edit: and resolve the project', set + one + rest)
    // The usual question after a key: what is the name at the cursor? Everything else can wait.
    lal.set(name, edited(c.files[name], i + 1)); const a = c.ask.find(a => a.name === name)
    if (a) note('edit: one declaration', clock(() => { lal.set(name, text); lal.call('declaration', a) })[0])
    lal.set(name, edited(c.files[name], i + 1)); if (a) note('edit: all references', clock(() => { lal.set(name, text); lal.call('references', { ...a, names: c.own }) })[0])
  }
  // Is an edited context as good as a new one? A name is renamed in its own unit only, so that uses elsewhere lose their declaration.
  let stale = 0, changed = 0; const every = l => { const r = l.call('resolve', { names: c.own, list: true }); return c.own.flatMap(f => r[f].map(x => x.join())) }, before = every(lal)
  for (const a of c.ask) {
    const word = /^\w+/.exec(c.files[a.name].split('\n')[a.line - 1].slice(a.column - 1))[0], text = c.files[a.name].replace(new RegExp(`\\b${word}\\b`, 'g'), word.replace(/.$/, 'X'))
    lal.set(a.name, text); const now = every(lal), anew = new Lal(module); anew.open({ ...c.files, [a.name]: text }); const fresh = every(anew)
    now.forEach((x, i) => { if (x !== fresh[i]) stale++; if (x !== before[i]) changed++ }); lal.set(a.name, c.files[a.name])
  }
  every(lal).forEach((x, i) => { if (x !== before[i]) stale++ })
  return { name: c.name, found, stale, changed, sources: Object.keys(c.files).length, own: c.own.length, lines: c.own.reduce((s, f) => s + c.files[f].split('\n').length, 0), ...all, memory: round(memory), later: round(lal.memory), times: Object.fromEntries(Object.entries(t).map(([k, l]) => [k, [round(middle(l)), round(Math.max(...l))]])) }
}

/** Cuts a unit after every token; or, with `gap`, leaves one token out and keeps the rest (blanks instead, so places stay). -> { cuts, failed, slowest, middle, names: share of the names left that still resolve } */
export function typing(module, c, name, toks, gap = false) {
  let lal, failed = 0, names = 0, resolved = 0, errors = 0; const times = [], messages = {}, fresh = () => { lal = new Lal(module); lal.open(c.files); lal.call('resolve', { names: c.own }) }
  fresh(); const full = new Map(lal.call('resolve', { names: [name], list: true })[name].map(r => [r[0] + ':' + r[1], r])); let wrong = 0
  for (const { from, to } of toks) try {
    const [ms, r] = clock(() => { lal.set(name, gap ? c.files[name].slice(0, from) + ' '.repeat(to - from) + c.files[name].slice(to) : c.files[name].slice(0, to) + '\n'); return lal.call('resolve', { names: [name], list: true })[name] }); times.push(ms)
    for (const x of r) {
      const f = full.get(x[0] + ':' + x[1]); if (f?.length !== 5) continue
      names++; if (x.length === 5) { resolved++; if (x.slice(2).join() !== f.slice(2).join()) wrong++ } else if (x.length === 3) errors++
    }
  } catch (e) { failed++; const m = String(e.message).slice(0, 160); messages[m] = (messages[m] || 0) + 1; fresh() }
  return { name: `${c.name}: ${name}`, cuts: toks.length, failed, middle: round(middle(times)), slowest: round(Math.max(...times)), names, resolved, wrong, errors, memory: round(lal.memory), messages }
}
