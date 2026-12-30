#!/usr/bin/env node
// SPDX-License-Identifier: AGPL-3.0-or-later
// Rules for the Ada code: each file names the version of Ada it needs, and only proved files have no run-time checks. Also reads GNATprove's results. Used by tools/prove-ada.sh.
// Usage: node tools/ada-rules.mjs                        checks the sources, prints the bodies and specs to prove: module file...
//        node tools/ada-rules.mjs report <module> <obj>  checks what GNATprove left in <obj>/gnatprove, prints a line for each unit
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

/** Ada text without comments, strings and character literals; line breaks stay. */
export const code = text => text.replace(/--[^\n]*|"(?:[^"\n]|"")*"|(?<![\w)])'[^\n]'/g, m => m.startsWith('--') ? '' : m[0] + m[0])

const PRE = /\bPre\s*=>|\bpragma\s+Precondition\b/i, PRE_CHECKED = /\bpragma\s+Assertion_Policy\s*\([^)]*\bPre\s*=>\s*Check\b/i
const ON = /\bSPARK_Mode\b(?!\s*(?:=>|\()\s*(?:Off|Auto)\b)/i, OFF = /\bSPARK_Mode\s*(?:=>|\()\s*Off\b/i, SUPPRESS = /\bpragma\s+Suppress(?:_All)?\b/i, ALL = /\bpragma\s+Suppress\s*\(\s*All_Checks\s*\)\s*;/gi
/** The version of Ada comes first, so that a compiler that is too old says so. The compiler gets no switch for it. */
export const VERSION = /^\s*pragma\s+Ada_(?:2012|2022)\s*;/i
const PREDICATE = /\b(?:Static_Predicate|Dynamic_Predicate|Ghost_Predicate|Predicate|Type_Invariant|Invariant)(?:'Class)?\b/i
const LIBRARY = /^(?:ada|interfaces|system|gnat)(?:\.|$)/  // GNAT's own library: its contracts are trusted
/** The units named by the with clauses before a unit, as names in lower case. */
const withed = text => [...text.split(/\b(?:package|generic|procedure|function|separate)\b/i)[0].matchAll(/\bwith\s+([\w.,\s]+);/gi)].flatMap(m => m[1].toLowerCase().split(',').map(n => n.trim()))
const FORBIDDEN = [[/\bpragma\s+Assume\b/i, 'pragma Assume'], [/\bpragma\s+Annotate\s*\(\s*GNATprove\b|\bAnnotate\s*=>\s*\(+\s*GNATprove\b/i, 'pragma Annotate (GNATprove, ...)']]

// Warnings of GNATprove that say nothing about what is proved. Any other one counts as a fault, above all assumed-...
const HARMLESS = ['operator-reassociation', 'array-initialization', 'INEFFECTIVE', 'UNUSED_VARIABLE', 'UNUSED_INITIAL_VALUE']

/** files: path below ada/ -> text. Returns the units marked SPARK_Mode (On) and the broken rules. */
export function rules(files) {
  const units = new Map(), broken = []
  for (const file of Object.keys(files).filter(f => /\.ad[bs]$/.test(f)).sort()) {
    const key = file.replace(/\.ad[bs]$/, ''), [module, name] = key.split('/'), u = units.get(key) || { module, name, spec: '', body: '' }
    u[file.endsWith('s') ? 'spec' : 'body'] = code(files[file]); units.set(key, u)
  }
  for (const [key, u] of units) {
    const say = (part, what) => { const f = `${key}.ad${part === 'spec' ? 's' : 'b'}`; broken.push(`ada/${f}: ${what}`) }
    for (const part of ['spec', 'body']) if (u[part] && !VERSION.test(u[part])) say(part, 'needs pragma Ada_2012 or Ada_2022 first, the lowest that it compiles with')
    for (const part of ['spec', 'body']) if (/\bpragma\s+(?:Suppress|Unsuppress)/i.test(u[part].replace(ALL, ''))) say(part, 'only "pragma Suppress (All_Checks);" is allowed')
    const parent = /^\s*(?:(?:pragma|with|use)\b[^;]*;\s*)*separate\s*\(\s*([\w.]+)\s*\)/i.exec(u.body)?.[1].toLowerCase(), above = [...units.values()].find(o => o.module === u.module && parent && (o.name + '-').startsWith(parent.split('.')[0] + '-') && ON.test(o.body))
    if (above) say('body', `a separate part of ada/${above.module}/${above.name}.adb, which is proved: nobody would check this part`)
    const open = SUPPRESS.test(u.spec), bare = SUPPRESS.test(u.body); u.suppressed = open || bare; u.marked = ON.test(u.spec) || ON.test(u.body); u.generic = /^\s*generic\b/im.test(u.spec.split(/\bpackage\b|\bprocedure\b|\bfunction\b/i)[0])
    for (const part of ['spec', 'body']) {
      for (const [re, what] of FORBIDDEN) if (re.test(u[part])) say(part, `${what} is not allowed`)
      // GNATprove believes the contract of a unit that is not marked, and says nothing about it.
      if (u.marked) for (const n of withed(u[part])) if (!LIBRARY.test(n) && ![...units].some(([k, o]) => k.split('/')[1] === n.replaceAll('.', '-') && (o.module === u.module || o.module === 'common') && ON.test(o.spec))) say(part, `uses ${n}, whose spec is not marked SPARK_Mode, so its contracts are not proved`)
      if (!u.suppressed || !u[part] && !bare) continue
      if (!ON.test(u[part])) say(part, u[part] ? 'pragma Suppress needs SPARK_Mode => On in spec and body' : 'missing, but pragma Suppress needs spec and body in SPARK')
      if (OFF.test(u[part])) say(part, 'SPARK_Mode => Off in a unit with pragma Suppress')
      if (/\bImport\b/i.test(u[part])) say(part, 'an imported subprogram in a unit with pragma Suppress: its contract is not proved')
    }
    if (u.marked && u.body && ON.test(u.body) && !bare) say('body', 'a proved body switches its run-time checks off: pragma Suppress (All_Checks)')
    if (open) {
      // The checks of a spec protect the unit from its callers, so all of these have to be proved. Who names it in a spec may pass it on.
      const proved = (o, part) => part === 'body' && ON.test(o.body) && !OFF.test(o.body) && SUPPRESS.test(o.body), uses = (o, part) => withed(o[part]).includes(u.name.replaceAll('-', '.')) || !!o[part] && o.name.startsWith(u.name + '-')
      for (const [k, o] of units) for (const part of ['spec', 'body']) if (o !== u && uses(o, part) && !proved(o, part)) say('spec', `pragma Suppress in a spec that ada/${k}.ad${part === 'spec' ? 's' : 'b'} uses, which is not a proved body`)
      continue
    }
    if (!bare) continue
    // Callers may be unproved: what the proof takes for granted has to be checked when they call.
    const pre = u.spec.search(PRE), policy = u.spec.search(PRE_CHECKED)
    if (pre >= 0 && (policy < 0 || policy > pre)) say('spec', 'preconditions of a body with pragma Suppress need "pragma Assertion_Policy (Pre => Check);" before them')
    if (/\bPre'Class\b/i.test(u.spec)) say('spec', "Pre'Class is not checked by Assertion_Policy (Pre => Check)")
    if (/\bpragma\s+Assertion_Policy\s*\((?:[^)]*\bPre\s*=>(?!\s*Check\b)|\s*(?!Check\b)\w+\s*\))/i.test(u.spec)) say('spec', 'Assertion_Policy switches preconditions off')
    if (/\bpragma\s+Check_Policy\b/i.test(u.spec)) say('spec', 'pragma Check_Policy could switch preconditions off')
    if (PREDICATE.test(u.spec)) say('spec', 'predicates and invariants are not checked when an unproved unit calls; use a precondition')
  }
  return { units: [...units.values()].filter(u => u.marked), broken }
}

/** units: those of one module; sparks: unit -> its .spark file or undefined; out: gnatprove.out. */
export function results(units, sparks, out) {
  const faults = [], count = new Map(units.map(u => [u.name, { checks: 0, proved: 0 }])); let sum = 0
  // Instances of Ada.Unchecked_Deallocation have no body to analyse; GNATprove knows them and checks their calls for leaks.
  const frees = e => { const [p] = e?.sloc || [], u = units.find(u => p?.file.replace(/\.ad[bs]$/, '') === u.name); return !!u && /\bis\s+new\s+Ada\.Unchecked_Deallocation\b/i.test(u[p.file.endsWith('s') ? 'spec' : 'body'].split('\n')[p.line - 1]) }
  for (const u of units) {
    const s = sparks[u.name]; if (!s) { faults.push(`${u.name}: not analysed`); continue }
    const generic = u.generic && s.stop_reason === 'STOP_REASON_GENERIC_UNIT'
    if (!generic && (s.progress !== 'PROGRESS_PROOF' || s.stop_reason !== 'STOP_REASON_NONE')) faults.push(`${u.name}: analysis stopped, ${s.progress}, ${s.stop_reason}`)
    if (!generic && !Object.keys(s.spark || {}).length) faults.push(`${u.name}: nothing was analysed`)
    for (const [id, mode] of Object.entries(s.spark || {})) if (mode !== 'all' && !frees(s.entities?.[id])) faults.push(`${u.name}: ${s.entities?.[id]?.name || id} is not proved as a whole (${mode})`)
    for (const what of ['skip_proof', 'skip_flow_proof', 'pragma_assume']) if (s[what]?.length) faults.push(`${u.name}: ${what} in GNATprove's result`)
    const place = m => `${m.file}:${m.line}:${m.col}: ${m.message?.text}`
    const messages = [...s.flow || [], ...s.proof || []], remark = m => m.severity === 'warning'  // flow analysis has some that are no checks
    for (const m of [...s.warn_error || [], ...messages.filter(remark)]) if (m.severity !== 'info' && !HARMLESS.includes(m.rule) && !(generic && m.rule === 'generic-not-analyzed')) faults.push(`${m.severity}: ${place(m)}`)
    for (const m of messages.filter(m => !remark(m))) {
      const c = count.get(m.file.replace(/\.ad[bs]$/, '')) || count.get(u.name), proved = m.severity === 'info' && !m.suppressed
      sum++; c.checks++; if (proved) c.proved++; else faults.push(`not proved: ${place(m)}`)
    }
  }
  // Without any check in a body, or in an instance of a generic, nothing was proved. A spec of constants may have none.
  for (const u of units) if ((u.body || u.generic) && !count.get(u.name).checks) faults.push(`${u.name}: no checks${u.generic ? '; is there an instance in a unit with SPARK_Mode?' : ''}`)
  const total = /^Total\s+(.*)$/m.exec(out.split('Summary of SPARK analysis')[1]?.replace(/^SPARK Analysis results.*$/m, '') || '')?.[1].replace(/\([^)]*\)/g, ' ').trim().split(/\s+/).map(x => x === '.' ? 0 : +x)
  if (total?.length !== 5 || total.some(x => !Number.isInteger(x))) faults.push('gnatprove.out has no summary that can be read')
  else {
    if (total[3] || total[4]) faults.push(`gnatprove.out: ${total[3]} checks justified, ${total[4]} unproved`)
    if (total[0] !== sum) faults.push(`gnatprove.out counts ${total[0]} checks, the units' results ${sum}`)
  }
  return { lines: units.map(u => { const c = count.get(u.name); return `${u.module}/${u.name}: ` + (c.checks || u.body || u.generic ? `${c.checks} checks, ${c.proved} proved${u.generic ? ', in instances' : ''}` : 'nothing to check, only declarations') }), faults }
}

/** The Ada files below a folder like ada/. */
export function sources(dir) {
  const files = {}
  for (const d of fs.readdirSync(dir, { withFileTypes: true })) if (d.isDirectory()) for (const f of fs.readdirSync(path.join(dir, d.name))) if (/\.ad[bs]$/.test(f)) files[`${d.name}/${f}`] = fs.readFileSync(path.join(dir, d.name, f), 'utf8')
  return files
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { units, broken } = rules(sources(fileURLToPath(new URL('../ada', import.meta.url)))), [, , command, module, obj] = process.argv
  let faults = broken
  if (command === 'report') {
    const mine = units.filter(u => u.module === module), dir = path.join(obj, 'gnatprove'), read = f => fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : ''
    const r = results(mine, Object.fromEntries(mine.map(u => [u.name, JSON.parse(read(path.join(dir, u.name + '.spark')) || 'null')])), read(path.join(dir, 'gnatprove.out')))
    r.lines.forEach(l => console.log(l)); faults = r.faults
  } else for (const m of new Set(units.map(u => u.module))) console.log([m, ...units.filter(u => u.module === m).map(u => u.name + (u.body ? '.adb' : '.ads'))].join(' '))
  for (const f of faults) console.error(f)
  if (faults.length) process.exitCode = 1
}
