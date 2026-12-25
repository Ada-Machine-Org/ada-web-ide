// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// The source view: one unit at a time, always laid out for the width it has.
import {
  EditorState, StateField, StateEffect, Annotation, Transaction, EditorSelection, Prec,
  EditorView, Decoration, keymap, highlightActiveLine, drawSelection, hoverTooltip, tooltips,
  history, defaultKeymap, historyKeymap, undoDepth, redoDepth, undo, redo, invertedEffects, acceptCompletion, selectedCompletionIndex,
  autocompletion, completionKeymap, completionStatus, closeCompletion, selectedCompletion, closeBrackets, closeBracketsKeymap,
  search, searchKeymap, openSearchPanel, toggleComment, setDiagnostics, bracketMatching, indentUnit,
} from '../../vendor/codemirror.js'
import { lex, parse, KEYWORDS } from '../ada/syntax.js'
import { formatEdits, applyEdits } from '../ada/format.js'
import { World, declare, signature, docOf } from '../ada/model.js'
import { others } from './others.js'

export const reflow = Annotation.define()
const setNames = StateEffect.define()

const mark = c => Decoration.mark({ class: c })
const CLASS = { kw: mark('a-kw'), num: mark('a-num'), str: mark('a-str'), char: mark('a-str'), com: mark('a-com'), type: mark('a-type'), package: mark('a-pkg'), subprogram: mark('a-sub'), decl: mark('a-decl') }, SYMBOL = mark('a-op'), POWER = mark('a-op a-pow'), EXPONENT = mark('a-exp')
/** The token after the operand that starts at token k: a literal, a name with its selectors and arguments, or a parenthesis. */
function operandEnd(T, k) {
  const close = i => { let d = 0; for (; i < T.length; i++) { if (T[i].s === '(') d++; else if (T[i].s === ')' && !--d) return i + 1 } return 0 }
  if (T[k]?.s === '(') return close(k)
  if (T[k]?.k === 'num') return k + 1
  if (T[k]?.k !== 'id') return 0
  for (k++; T[k];) { if (T[k].s === '(') { k = close(k); if (!k) return 0 } else if (/^['.]$/.test(T[k].s) && T[k + 1]) k += T[k + 1].s === '(' ? 1 : 2; else break }
  return k
}
function paint(text, names) {
  const L = lex(text), out = [], com = c => out.push(CLASS.com.range(c.from, c.to))
  for (const [k, t] of L.toks.entries()) {
    t.lead.forEach(com)
    if (CLASS[t.k]) out.push(CLASS[t.k].range(t.from, t.to))
    else if (t.s === '**') {
      const e = operandEnd(L.toks, k + 1), to = e && L.toks[e - 1].to, one = e && !text.slice(t.from, to).includes('\n')      // an exponent across lines stays as it is
      out.push((one ? POWER : SYMBOL).range(t.from, t.to)); if (one) out.push(EXPONENT.range(L.toks[k + 1].from, to))
    } else if (t.k === 'op' && t.to - t.from === 2) out.push(SYMBOL.range(t.from, t.to))      // := => <= >= /= .. ** <> << >>
    else if (t.k === 'id') { const n = names?.get(t.from); if (n && CLASS[n]) out.push(CLASS[n].range(t.from, t.to)) }
    t.trail.forEach(com)
  }
  L.tail.forEach(com)
  return Decoration.set(out, true)
}
const colours = StateField.define({
  create: s => paint(s.doc.toString()),
  update(v, tr) {
    for (const e of tr.effects) if (e.is(setNames)) return paint(tr.state.doc.toString(), e.value)
    if (!tr.docChanged) return v
    // Keep semantic colours through the edit, recompute lexical ones.
    const names = new Map()
    v.between(0, tr.startState.doc.length, (from, to, d) => { const c = d.spec.class; if (/a-(type|pkg|sub)/.test(c)) names.set(tr.changes.mapPos(from, 1), c === 'a-pkg' ? 'package' : c === 'a-sub' ? 'subprogram' : 'type') })
    return paint(tr.state.doc.toString(), names)
  },
  provide: f => EditorView.decorations.from(f),
})
// Each step of the history also remembers the whole text before it, line breaks included.
const layoutWas = StateEffect.define()
const keepLayout = invertedEffects.of(tr => (tr.docChanged || tr.effects.some(e => e.is(layoutWas))) && !tr.annotation(reflow) ? [layoutWas.of(tr.startState.doc.toString())] : [])
// Ends that Enter wrote, until somebody edits them.
const setMade = StateEffect.define()
const made = StateField.define({
  create: () => [],
  update(v, tr) {
    if (tr.docChanged) v = v.map(m => ({ from: tr.changes.mapPos(m.from, 1), to: tr.changes.mapPos(m.to, -1) })).filter(m => m.to > m.from)
    for (const e of tr.effects) if (e.is(setMade)) v = [...v, e.value]
    return v
  },
})
const setMarks = StateEffect.define()
const sameSymbol = StateField.define({
  create: () => Decoration.none,
  update(v, tr) { for (const e of tr.effects) if (e.is(setMarks)) return Decoration.set(e.value.map(o => mark(o.write ? 'a-same write' : 'a-same').range(o.from, o.to)), true); return tr.docChanged ? v.map(tr.changes) : v },
  provide: f => EditorView.decorations.from(f),
})

export class Editor {
  /** app: { analysis(), library, onEdit(text), onCursor(pos), definition(pos), describe(pos), readOnly(id) } */
  constructor(parent, app) {
    this.app = app; this.width = 79; this.doc = null; this.dirtyAt = -1
    this.view = new EditorView({ parent, state: EditorState.create({ doc: '' }) })
    this.ro = new ResizeObserver(() => this.measure()); this.ro.observe(parent)
    this.view.contentDOM.setAttribute('aria-label', 'Ada source')
    document.fonts?.ready.then(() => this.measure())
  }
  extensions(readOnly) {
    const app = this.app
    return [
      history(), keepLayout, made, drawSelection(), highlightActiveLine(), bracketMatching({ brackets: '()' }), closeBrackets(), indentUnit.of('   '), EditorState.tabSize.of(3), search({ top: true }),
      EditorView.lineWrapping, colours, sameSymbol, others, tooltips({ position: 'fixed' }),
      EditorState.languageData.of(() => [{ commentTokens: { line: '--' }, closeBrackets: { brackets: ['('] } }]),
      // A parenthesis in a comment or in '(' stands alone.
      Prec.high(EditorView.inputHandler.of((v, from, to, s) => { if (s !== '(' || (!inComment(v.state.doc.toString(), from) && !/(^|[^\w])'$/.test(v.state.sliceDoc(Math.max(0, from - 2), from)))) return false; v.dispatch(v.state.update({ changes: { from, to, insert: s }, selection: { anchor: from + 1 }, userEvent: 'input.type' })); return true })),
      EditorState.readOnly.of(readOnly),
      autocompletion({ override: [c => this.complete(c)], icons: false, activateOnTyping: true, defaultKeymap: false }),
      hoverTooltip((view, pos) => { const d = app.describe(pos); return d && { pos: d.from, end: d.to, above: true, create: () => ({ dom: d.dom }) } }, { hoverTime: 350 }),
      Prec.high(keymap.of([{ key: 'Enter', run: v => this.enter(v) }, { key: 'Tab', run: v => this.tab(v) }])),
      keymap.of([...closeBracketsKeymap, ...completionKeymap, ...defaultKeymap.filter(k => !/^(Alt-Arrow|Alt-l|Ctrl-Alt)/.test(k.key || '')), ...historyKeymap.filter(k => !/z|y/.test(k.key || k.mac || '')), ...searchKeymap]),
      EditorView.domEventHandlers({
        mousedown: (e, v) => { if (!(e.ctrlKey || e.metaKey) || e.button) return false; const p = v.posAtCoords({ x: e.clientX, y: e.clientY }); if (p === null) return false; e.preventDefault(); app.definition(p); return true },
        blur: () => { this.layout() },
      }),
      EditorView.updateListener.of(u => this.updated(u)),
    ]
  }
  /** Fresh state for a text, laid out for the current width. */
  make(text, { readOnly = false, anchor = 0 } = {}) {
    const e = formatEdits(text, this.width) || []
    let s = EditorState.create({ doc: text, extensions: this.extensions(readOnly), selection: { anchor: Math.min(anchor, text.length) } })
    if (e.length) s = s.update({ changes: e, annotations: [Transaction.addToHistory.of(false), reflow.of(true)] }).state
    return s
  }
  show(id, state) {
    this.doc = null; this.view.setState(state); this.doc = id
    this.dirtyAt = -1; this.layout(true); this.app.onCursor(this.pos)
  }
  /** The history restores what was typed; this restores the line breaks that layout had added or taken since. */
  settle(want) {
    if (want !== null) {
      const laid = applyEdits(want, formatEdits(want, this.width) || []), e = respace(this.text, laid)
      if (e?.length) this.view.dispatch({ changes: e, annotations: [Transaction.addToHistory.of(false), reflow.of(true)] })
    }
    this.layout()
  }
  get pos() { return this.view.state.selection.main.head }
  get text() { return this.view.state.doc.toString() }

  measure() {
    const v = this.view, w = v.scrollDOM.clientWidth
    if (!w || !v.defaultCharacterWidth) return
    const pad = innerWidth <= 560 ? 20 : 36, cols = Math.max(24, Math.floor((w - pad) / v.defaultCharacterWidth))
    if (cols === this.width) return
    this.width = cols; this.layout(true); this.app.onWidth?.(cols)
  }
  /** Lay the text out again. Only white space moves, so cursor and history stay put. */
  layout(force = false) {
    if (!this.doc) return
    const st = this.view.state, text = st.doc.toString(), pos = st.selection.main.head
    const edits = formatEdits(text, this.width, force ? -1 : pos)
    this.dirtyAt = -1; this.app.onLayout?.(edits !== null)
    if (!edits?.length) return
    this.view.dispatch({ changes: edits, annotations: [Transaction.addToHistory.of(false), reflow.of(true)], scrollIntoView: !force })
  }
  updated(u) {
    if (!this.doc) return
    // An undo puts back the oldest text of its step, which is the last one stored.
    const back = u.transactions.filter(t => t.isUserEvent('undo') || t.isUserEvent('redo')), undone = back.length > 0
    if (undone) { const e = back.at(-1).effects.filter(x => x.is(layoutWas)).at(-1); queueMicrotask(() => this.settle(e ? e.value : null)) }
    if (u.docChanged) {
      const own = u.transactions.every(t => t.annotation(reflow))
      if (!own) {
        this.dirtyAt = u.state.selection.main.head
        const typed = u.transactions.some(t => t.isUserEvent('input.type')) && u.state.sliceDoc(this.dirtyAt - 1, this.dirtyAt) === ';'
        const paste = u.transactions.some(t => t.isUserEvent('input.paste') )
        if (!undone && (typed || paste)) queueMicrotask(() => { if (typed) this.dropTwin(); this.layout() })
      }
      this.app.onEdit(this.doc, u.state.doc.toString(), own, undone)
    }
    if (u.selectionSet || u.docChanged) {
      this.app.onCursor(this.pos)
      // Leaving the line that was edited settles its layout.
      if (!u.docChanged && this.dirtyAt >= 0 && completionStatus(u.state) !== 'active') {
        const d = u.state.doc, a = d.lineAt(Math.min(this.dirtyAt, d.length)).number, b = d.lineAt(this.pos).number
        if (a !== b) queueMicrotask(() => this.layout())
      }
    }
  }

  /** Enter: new statement on a fresh line, and the matching end where a block has none. */
  enter(view) {
    if (view.state.readOnly) return true
    if (completionStatus(view.state) === 'active') {
      // A word that is already complete needs no completing: Enter starts the next line.
      const at = view.state.selection.main.head, word = /\w*$/.exec(view.state.sliceDoc(Math.max(0, at - 80), at))[0].toLowerCase()
      if (!(KEYWORDS.has(word) && selectedCompletionIndex(view.state) === 0) && selectedCompletion(view.state)?.label.toLowerCase() !== word) return false
      closeCompletion(view)
    }
    if (this.reuse(view)) return true
    const st = view.state, { from, to } = st.selection.main, line = st.doc.lineAt(from), before = st.sliceDoc(line.from, from), indent = /^ */.exec(line.text)[0]
    if (/^\s*--\s*$/.test(line.text)) { view.dispatch(st.update({ changes: { from: line.from, to: line.to, insert: indent }, selection: { anchor: line.from + indent.length }, userEvent: 'input' })); return true }      // an empty comment line ends the comment
    if (/^\s*--/.test(before)) { view.dispatch(st.update({ changes: { from, to, insert: `\n${indent}--  ` }, selection: { anchor: from + indent.length + 5 }, userEvent: 'input' })); return true }
    const opens = /\b(then|else|loop|is|begin|record|declare|private|exception|do)\s*$|=>\s*$/i.test(before.replace(/--.*$/, '')), pad = indent + (opens ? '   ' : '')
    const full = st.doc.toString(); let tail = ''
    if (opens && /^\s*$/.test(st.sliceDoc(to, line.to)) && parse(full).errors.length) {
      const kw = /\b(if|case|loop|record|begin|declare)\b/i.exec(before), head = opens && headOf(full.slice(0, from)), loop = /(\w+)\s*:\s*(?:(?:for|while)\b.*)?\bloop\s*$/i.exec(before)
      const tries = [/\bthen\s*$/i.test(before) && 'end if;', /\bloop\s*$/i.test(before) && (loop ? `end loop ${loop[1]};` : 'end loop;'), /\brecord\s*$/i.test(before) && 'end record;', kw?.[1].toLowerCase() === 'case' && 'end case;',
        /\bis\s*$/i.test(before) && head && (head.pack ? `end ${head.name};` : `begin\n${indent}   null;\n${indent}end ${head.name};`), /\bbegin\s*$/i.test(before) && 'end;'].filter(Boolean)
      for (const t of tries) { const s = full.slice(0, from) + '\n' + pad + (/record|case|then|loop/.test(before) && !/begin/.test(t) ? 'null;' : '') + '\n' + indent + t + full.slice(to); if (!parse(s).errors.length) { tail = '\n' + indent + t; break } }
    }
    view.dispatch(st.update({ changes: { from, to, insert: '\n' + pad + tail }, selection: { anchor: from + 1 + pad.length }, effects: tail ? setMade.of({ from: from + 1 + pad.length + tail.search(/\S/), to: from + 1 + pad.length + tail.length }) : [], userEvent: 'input', scrollIntoView: true }))
    return true
  }
  /** `begin` typed by hand in front of a generated `begin null; end Foo;` takes its place. */
  reuse(view) {
    const s = view.state, at = s.selection.main.head, text = s.doc.toString(), line = s.doc.lineAt(at)
    if (!s.selection.main.empty || !/^\s*begin\s*$/i.test(s.sliceDoc(line.from, at)) || line.to !== at) return false
    const m = /^\s*begin\s+(null\s*;\s*)?(?=end\b)/i.exec(text.slice(at)); if (!m || !parse(text).errors.length) return false
    const pad = /^ */.exec(line.text)[0], mid = `\n${pad}   `, rest = `\n${pad}`
    if (parse(text.slice(0, at) + mid + 'null;' + rest + text.slice(at + m[0].length)).errors.length) return false
    view.dispatch(s.update({ changes: { from: at, to: at + m[0].length, insert: mid + rest }, selection: { anchor: at + mid.length }, userEvent: 'input' })); return true
  }
  /** A construct finished by hand in front of its generated end: that end goes, however it is spelled. */
  dropTwin() {
    const s = this.view.state, at = s.selection.main.head, text = s.doc.toString(), line = s.doc.lineAt(at), own = /^\s*(end\b[^;]*;)$/i.exec(s.sliceDoc(line.from, at))
    const flat = x => x.toLowerCase().replace(/\s+/g, ' '), m = /^\s*((?:begin\s+null\s*;\s*)?end\b[^;]*;)/i.exec(text.slice(at)); if (!m) return
    const start = at + m[0].length - m[1].length, end = at + m[0].length
    if (!(own && flat(m[1]) === flat(own[1])) && !s.field(made).some(x => x.from === start && x.to === end)) return
    if (!parse(text).errors.length || parse(text.slice(0, at) + text.slice(end)).errors.length) return
    this.view.dispatch(s.update({ changes: { from: at, to: end }, userEvent: 'input' }))
  }
  tab(view) { if (view.state.readOnly) return false; if (completionStatus(view.state) === 'active') { acceptCompletion(view); return true } if (!view.state.selection.main.empty) return true; view.dispatch(view.state.replaceSelection('   ')); return true }

  complete(ctx) {
    const word = ctx.matchBefore(/[A-Za-z]\w*/), at = word ? word.from : ctx.pos, dot = ctx.state.sliceDoc(at - 1, at) === '.'
    if (!word && !dot && !ctx.explicit) return null
    if (word && !dot && !ctx.explicit && (word.to - word.from < 2 || KEYWORDS.has(word.text.toLowerCase()))) return null
    const an = this.app.analysis(), u0 = an?.units.get(this.doc); if (!u0) return null
    const text = ctx.state.doc.toString()
    if (inComment(text, at)) return null
    const tail = text.slice(ctx.pos).replace(/^\w*/, '')
    const probe = text.slice(0, at) + 'Zz_Probe' + (/^\s*[;,)(:=]/.test(tail) ? '' : ';') + tail
    const unit = declare(probe, { ...u0, tree: undefined, withedIn: undefined }), seen = new Map()
    const k = unit.tree.toks.findIndex(t => t.from === at); if (k < 0) return null
    for (const w0 of an.worlds.values()) {
      if (!w0.refs.has(this.doc)) continue
      const w = new World(w0.units.map(x => x.doc === this.doc ? unit : x), w0.target)
      let list
      if (dot) { let a = k; while (unit.tree.toks[a - 1]?.v === '.') a -= 2; const r = w.nameAt(unit, a), part = r.parts.find(p => p.tok === k); list = part?.from ? w.membersOf(part.from) : [] } else list = w.visible(unit, k)
      for (const s of list) { if (s.name === 'Zz_Probe') continue; const e = seen.get(s.lower) || seen.set(s.lower, { s, n: new Set() }).get(s.lower); e.n.add(w0.target.short) }
    }
    const all = [...an.worlds.values()].filter(w => w.refs.has(this.doc)).length
    const options = [...seen.values()].map(({ s, n }) => ({
      label: s.name, type: s.kind, detail: n.size < all ? `${[...n].join(', ')} only` : short(s), boost: s.unit === unit ? 2 : s.kind === 'literal' ? -1 : 0,
      info: () => { const d = document.createElement('div'); d.className = 'sig'; d.textContent = signature(s); const doc = docOf(s); if (doc) { const p = document.createElement('p'); p.textContent = doc.slice(0, 260); d.append(p) } return d },
    }))
    if (!dot) for (const w of KEYWORDS) if (w.length > 2) options.push({ label: w, type: 'keyword', boost: -3 })
    return { from: at, options, validFor: /^\w*$/ }
  }

  annotate(problems, names, marks) {
    const v = this.view, len = v.state.doc.length
    v.dispatch({ effects: [setNames.of(names), setMarks.of(marks)] })
    v.dispatch(setDiagnostics(v.state, problems.map(p => ({ from: Math.min(p.from, len), to: Math.min(Math.max(p.to, p.from), len), severity: p.severity, message: p.text }))))
  }
  marks(list) { this.view.dispatch({ effects: setMarks.of(list) }) }
  select(from, to = from, focus = true) {
    const len = this.view.state.doc.length
    this.view.dispatch({ selection: EditorSelection.single(Math.min(to, len), Math.min(from, len)), effects: EditorView.scrollIntoView(Math.min(from, len), { y: 'center' }) })
    if (focus) this.view.focus()
  }
  coords(pos = this.pos) { return this.view.coordsAtPos(pos) || this.view.dom.getBoundingClientRect() }
  comment() { this.view.focus(); toggleComment(this.view) }
  find() { openSearchPanel(this.view) }
  undo() { return undoDepth(this.view.state) > 0 && undo(this.view) }
  redo() { return redoDepth(this.view.state) > 0 && redo(this.view) }
}
export { undoDepth, redoDepth }
const short = s => s.kind === 'subprogram' ? (s.function ? 'function' : 'procedure') : s.kind === 'object' ? (s.constant ? 'constant' : 'variable') : s.kind
/** The unit whose `is` ends this text: { name, pack }, or null for types, cases and the like. */
function headOf(text) {
  const T = lex(text).toks; let k = T.length - 1; if (T[k]?.v !== 'is') return null
  for (let d = 0; --k >= 0;) {
    if (T[k].v === ')') d++; else if (T[k].v === '(') d--
    if (d > 0) continue
    if (d < 0 || T[k].v === ';' || /^(type|subtype|case|begin|then|loop)$/.test(T[k].v)) return null
    if (/^(procedure|function|package|task|protected|entry)$/.test(T[k].v)) {
      let n = k + 1; while (/^(body|type)$/.test(T[n]?.v)) n++
      if (T[n]?.k !== 'id' && T[n]?.k !== 'str') return null
      let name = T[n].s; while (T[n + 1]?.v === '.') { n += 2; name += '.' + T[n].s }
      return { name, pack: /^(package|protected)$/.test(T[k].v) || (T[k].v === 'task' && T[k + 1].v !== 'body') }
    }
  }
  return null
}
/** Edits that give a the line breaks of b; null if they differ in more than white space and the wrapping of comments. */
function respace(a, b) {
  const side = s => ({ s, i: 0, com: false, str: false })
  const gap = x => { const from = x.i; for (;;) { while (x.i < x.s.length && /\s/.test(x.s[x.i])) x.i++; if (x.com && x.s.startsWith('--', x.i) && x.s.slice(from, x.i).includes('\n')) { x.i += 2; continue } break } return [from, x.i] }
  const eat = x => {
    const c = x.s[x.i]; if (c === '\n') x.com = false
    if (!x.com && !x.str && x.s.startsWith('--', x.i)) x.com = true
    else if (!x.com && c === '"' && !(x.s[x.i - 1] === "'" && x.s[x.i + 1] === "'")) x.str = !x.str
    x.i++
  }
  const out = [], x = side(a), y = side(b)
  while (x.i < a.length || y.i < b.length) {
    const [f, t] = gap(x), [g, u] = gap(y), was = a.slice(f, t), now = b.slice(g, u)
    if (was !== now) out.push({ from: f, to: t, insert: now })
    const ends = z => z.com && /\n/.test(z.s.slice(z === x ? f : g, z.i)) && !/--\s*$/.test(z.s.slice(z === x ? f : g, z.i))
    if (ends(x)) x.com = false
    if (ends(y)) y.com = false
    if (x.i >= a.length && y.i >= b.length) break
    if (a[x.i] !== b[y.i] || x.com !== y.com) return null
    eat(x); eat(y)
  }
  return out
}
function inComment(text, at) { const l = text.lastIndexOf('\n', at - 1) + 1, s = text.slice(l, at).replace(/"[^"]*"/g, m => ' '.repeat(m.length)); return s.includes('--') || (s.match(/"/g)?.length || 0) % 2 === 1 }
