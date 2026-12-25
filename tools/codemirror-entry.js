// SPDX-License-Identifier: AGPL-3.0-or-later
export { EditorState, StateField, StateEffect, Compartment, Annotation, Transaction, EditorSelection, RangeSetBuilder, Prec, ChangeSet } from '@codemirror/state'
export { EditorView, Decoration, ViewPlugin, WidgetType, keymap, lineNumbers, highlightActiveLine, highlightActiveLineGutter, drawSelection, dropCursor, hoverTooltip, showTooltip, tooltips, gutter, GutterMarker, placeholder } from '@codemirror/view'
export { history, historyKeymap, defaultKeymap, undo, redo, undoDepth, redoDepth, toggleComment, isolateHistory, invertedEffects } from '@codemirror/commands'
export { autocompletion, completionKeymap, startCompletion, closeBrackets, closeBracketsKeymap, acceptCompletion, completionStatus, closeCompletion, selectedCompletion, selectedCompletionIndex } from '@codemirror/autocomplete'
export { search, searchKeymap, highlightSelectionMatches, openSearchPanel } from '@codemirror/search'
export { setDiagnostics, lintGutter } from '@codemirror/lint'
export { StreamLanguage, syntaxHighlighting, HighlightStyle, bracketMatching, indentUnit, indentService } from '@codemirror/language'
export { tags } from '@lezer/highlight'
