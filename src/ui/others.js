// SPDX-License-Identifier: AGPL-3.0-or-later
// Cursors and selections of the other people in a shared session, drawn into the source view.
import { StateField, StateEffect, Decoration, EditorView, WidgetType } from '../../vendor/codemirror.js'
import { h } from './dom.js'
import { reflow } from './editor.js'

export const setOthers = StateEffect.define()
class Cursor extends WidgetType {
  constructor(o) { super(); this.o = o }
  eq(x) { return x.o.who === this.o.who && x.o.moved === this.o.moved && x.o.name === this.o.name }
  toDOM() { return h(`span.other.p${this.o.colour}`, { 'aria-hidden': 'true', title: this.o.name }, h('span.flag', this.o.name)) }      // the flag fades after a moment, see styles.css
  ignoreEvent() { return true }
}
/** Where this person has edited since it was last asked for: { from, to, asked }. What others did and new layouts only move it. */
const edited = StateField.define({
  create: () => null,
  update(v, tr) {
    if (!tr.docChanged) return v
    let r = v && !v.asked ? { from: tr.changes.mapPos(v.from, 1), to: tr.changes.mapPos(v.to, -1) } : null; if (r && r.to < r.from) r = { from: r.to, to: r.from }
    if (!tr.annotation(reflow)) tr.changes.iterChangedRanges((a, b, from, to) => { r = r ? { from: Math.min(r.from, from), to: Math.max(r.to, to) } : { from, to } })
    return r
  },
})
export const takeEdited = state => { const v = state.field(edited, false); if (!v || v.asked) return null; v.asked = true; return [v.from, v.to] }
const cursors = StateField.define({
  create: () => Decoration.none,
  update(v, tr) {
    for (const e of tr.effects) if (e.is(setOthers)) {
      const len = tr.state.doc.length, at = p => Math.min(p, len)
      return Decoration.set(e.value.flatMap(o => { const a = at(Math.min(o.anchor, o.head)), b = at(Math.max(o.anchor, o.head)); return [a < b && Decoration.mark({ class: `other-sel p${o.colour}` }).range(a, b), Decoration.widget({ widget: new Cursor(o), side: 1 }).range(at(o.head))].filter(Boolean) }), true)
    }
    return tr.docChanged ? v.map(tr.changes) : v
  },
  provide: f => EditorView.decorations.from(f),
})
export const others = [edited, cursors]
