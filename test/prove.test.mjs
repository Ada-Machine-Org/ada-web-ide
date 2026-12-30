// SPDX-License-Identifier: AGPL-3.0-or-later
// The rules that tools/prove-ada.sh enforces, without GNATprove: the sources in ada/ keep them, and each one is noticed when broken.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'
import { code, results, rules, sources } from '../tools/ada-rules.mjs'

const spec = `--  pragma Assume; SPARK_Mode => Off
pragma Ada_2022;
pragma Assertion_Policy (Pre => Check);
package P with SPARK_Mode => On is
   function Next (N : Integer) return Integer with Pre => N < Integer'Last;
end P;`
const body = `pragma Ada_2012;
package body P with SPARK_Mode => On is
   pragma Suppress (All_Checks);
   Hint : constant String := "pragma Assume (False); ""SPARK_Mode => Off""";
   function Next (N : Integer) return Integer is (N + 1);
end P;`
const broken = (s, b) => rules({ 'm/p.ads': s, 'm/p.adb': b }).broken

test('the Ada sources keep the rules for proved units', () => assert.deepEqual(rules(sources(fileURLToPath(new URL('../ada', import.meta.url)))).broken, []))
test('the workflow proves every folder that has such units', () => {
  const at = f => fileURLToPath(new URL('../' + f, import.meta.url)), list = /^ +module: \[(.*)\]$/m.exec(fs.readFileSync(at('.github/workflows/pages.yml'), 'utf8'))[1].split(', ')
  assert.deepEqual(list, [...new Set(rules(sources(at('ada'))).units.map(u => u.module))].sort())
})
test('comments, strings and characters are not code', () => {
  assert.equal(code(`X := '"'; Y := "a""--"; Z := T'('-'); -- "x`), `X := ''; Y := ""; Z := T'(''); `)
  assert.equal(code(`N'Length & "'" & ''' & S'Last`), `N'Length & "" & '' & S'Last`)
})
test('a proved unit without run-time checks is accepted', () => {
  const r = rules({ 'm/p.ads': spec, 'm/p.adb': body, 'm/q.ads': 'pragma Ada_2012; package Q is\nend Q;', 'm/j.ads': 'pragma Ada_2012; package J with SPARK_Mode => Off is\nend J;' })
  assert.deepEqual(r.broken, []); assert.deepEqual(r.units.map(u => u.name), ['p'])
  assert.deepEqual(rules({ 'm/p.ads': spec, 'm/p.adb': body.replace(';', '; with Ada.Tags, A.B;'), 'common/a-b.ads': 'pragma Ada_2012; package A.B with SPARK_Mode is\nend A.B;' }).broken, [])
  assert.deepEqual(broken(spec.replace('pragma Assertion_Policy (Pre => Check);', '').replace(/ with Pre[^;]*/, ''), body), [])
})
for (const [what, s, b, message] of [
  ['Suppress in a unit outside SPARK', spec.replace(' with SPARK_Mode => On', ''), body.replace(' with SPARK_Mode => On', ''), /needs SPARK_Mode => On/],
  ['Suppress with a spec outside SPARK', spec.replace(' with SPARK_Mode => On', ''), body, /p\.ads: .*needs SPARK_Mode => On/],
  ['Suppress with a body that is not marked', spec, body.replace(' with SPARK_Mode => On', ''), /p\.adb: .*needs SPARK_Mode => On/],
  ['Suppress without a spec', '', body, /missing/],
  ['Suppress of a single check', spec, body.replace('SPARK_Mode => On', 'SPARK_Mode => Off').replace('All_Checks', 'Index_Check'), /needs SPARK_Mode => On/],
  ['SPARK_Mode => Off inside', spec, body.replace('(N + 1)', '(N + 1) with SPARK_Mode => Off'), /SPARK_Mode => Off/],
  ['pragma SPARK_Mode (Off) inside', spec.replace('end P', 'private\n   pragma SPARK_Mode (Off);\nend P'), body, /SPARK_Mode => Off/],
  ['pragma Assume', spec, body.replace('end P', 'begin\n   pragma Assume (True);\nend P'), /pragma Assume/],
  ['pragma Annotate', spec, body.replace('end P', '   pragma Annotate\n     (GNATprove, Intentional, "x", "y");\nend P'), /Annotate/],
  ['aspect Annotate', spec.replace('with Pre', 'with Annotate => (GNATprove, Always_Return), Pre'), body, /Annotate/],
  ['an imported subprogram', spec.replace('end P', '   procedure Lemma with Import;\nend P'), body, /imported/],
  ['preconditions without a policy', spec.replace('pragma Assertion_Policy (Pre => Check);', ''), body, /need "pragma Assertion_Policy/],
  ['a policy after the preconditions', spec.replace('pragma Assertion_Policy (Pre => Check);', '').replace('end P', 'pragma Assertion_Policy (Pre => Check);\nend P'), body, /before them/],
  ['a policy that is taken back', spec.replace('is\n', 'is\n   pragma Assertion_Policy (Ignore);\n'), body, /switches preconditions off/],
  ['Check_Policy', spec.replace('is\n', 'is\n   pragma Check_Policy (Pre, Off);\n'), body, /Check_Policy/],
  ['a predicate on a parameter', spec.replace('is\n', 'is\n   subtype Low is Integer with Dynamic_Predicate => Low < 5;\n'), body, /predicates/],
  ['no version', spec, body.replace('pragma Ada_2012;', ''), /p\.adb: needs pragma Ada_2012/],
  ['a version that is too low', spec.replace('Ada_2022', 'Ada_2005'), body, /p\.ads: needs pragma Ada_2012/],
  ['a version that does not come first', spec, 'with Ada.Tags; ' + body, /p\.adb: needs pragma Ada_2012/],
  ['a proved body with checks', spec, body.replace('pragma Suppress (All_Checks);', ''), /p\.adb: .*switches its run-time checks off/],
  ['a unit that is not marked', spec, 'with Ada.Text_IO, Helper;\n' + body, /p\.adb: uses helper/],
]) test(`refused: ${what}`, () => assert.match(broken(s, b).join('\n'), message))

test('a spec has no checks only if proved bodies alone use it', () => {
  const s = 'pragma Ada_2012;\npackage T with SPARK_Mode is\n   pragma Suppress (All_Checks);\n   function F (N : Integer) return Integer with Pre => N > 0;\nend T;', user = body.replace(';', '; with T;'), b = more => rules({ 'm/t.ads': s, 'm/p.ads': spec, 'm/p.adb': user, ...more }).broken.join('\n')
  assert.equal(b({}), '')
  assert.match(b({ 'm/q.adb': 'pragma Ada_2012; with T; procedure Q is null;' }), /m\/t\.ads: .*ada\/m\/q\.adb uses/)
  assert.match(b({ 'n/q.adb': 'pragma Ada_2012; with T; procedure Q is null;' }), /n\/q\.adb uses/)
  assert.match(b({ 'm/p.ads': spec.replace(/2022;/, '2022; with T;') }), /p\.ads uses/)
  assert.match(b({ 'm/t-c.ads': 'pragma Ada_2012; package T.C is end T.C;' }), /t-c\.ads uses/)
  assert.match(b({ 'm/p.adb': user.replace('pragma Suppress (All_Checks);', '') }), /p\.adb uses/)
  assert.match(b({ 'm/t.ads': s.replace(' with SPARK_Mode', '') }), /needs SPARK_Mode => On/)
})
test('a proved body switches off all checks, and has no separate parts', () => {
  const all = 'pragma Suppress (All_Checks);'
  for (const x of ['pragma Suppress (Index_Check);', 'pragma Suppress (All_Checks, On => X);', all + ' pragma Unsuppress (All_Checks);', all + ' pragma Suppress (Range_Check);']) assert.match(broken(spec, body.replace(all, x)).join(), /p\.adb: only "pragma Suppress \(All_Checks\);"/, x)
  const part = 'pragma Ada_2012; with Helper; separate (P) procedure Q is null;', f = b => rules({ 'm/p.ads': spec, 'm/p.adb': b, 'm/p-q.adb': part }).broken.join()
  assert.match(f(body), /p-q\.adb: a separate part of ada\/m\/p\.adb/); assert.equal(rules({ 'm/p.adb': 'pragma Ada_2012; package body P is procedure Q is separate; end P;', 'm/p-q.adb': part }).broken.join(), '')
})
test('no switch turns the checks off or sets the version of Ada', () => {
  const read = f => fs.readFileSync(fileURLToPath(new URL('../' + f, import.meta.url)), 'utf8')
  for (const f of ['tools/build-ada.sh', 'ada/prove.gpr', 'ada/build/plans.adb', 'ada/build/kits.adb', 'ada/delivery/manifests.adb']) assert.doesNotMatch(read(f), /-gnatp/, f)
  for (const f of ['tools/build-ada.sh', 'ada/prove.gpr']) assert.doesNotMatch(read(f), /-gnat(20|05|12|22|95|83)/, f)
})

const check = (severity, file = 'p.adb') => ({ severity, file, line: 1, col: 1, message: { text: 'index check' } })
const units = rules({ 'm/p.ads': spec, 'm/p.adb': body }).units
const spark = more => ({ p: { progress: 'PROGRESS_PROOF', stop_reason: 'STOP_REASON_NONE', spark: { 1: 'all' }, entities: { 1: { name: 'P' } }, flow: [], proof: [check('info')], ...more } })
const out = (total = 1, justified = '.', unproved = '.') => `Summary of SPARK analysis\nSPARK Analysis results   Total  Flow  Provers  Justified  Unproved\nTotal   ${total}   .   ${total} (100%)  ${justified}  ${unproved}\n`
const faults = (s, o = out()) => results(units, s, o).faults.join('\n')
test('results of GNATprove: only a complete proof passes', () => {
  assert.equal(faults(spark({})), ''); assert.deepEqual(results(units, spark({}), out()).lines, ['m/p: 1 checks, 1 proved'])
  assert.match(faults(spark({ proof: [check('medium')] })), /not proved/)
  assert.match(faults(spark({}), out(1, '.', '1 (100%)')), /1 unproved/)
  assert.match(faults(spark({}), out(1, '1 (100%)')), /1 checks justified/)
  assert.match(faults(spark({}), out(2)), /counts 2 checks/)
  assert.match(faults(spark({}), ''), /no summary/)
  assert.match(faults({}), /not analysed/)
  assert.match(faults(spark({ proof: [] }), out('.')), /no checks/)
  assert.match(faults(spark({ spark: { 1: 'spec' } })), /not proved as a whole/)
  assert.match(faults(spark({ progress: 'PROGRESS_FLOW' })), /analysis stopped/)
  assert.match(faults(spark({ warn_error: [{ ...check('warning'), rule: 'assumed-global-null' }] })), /warning/)
  assert.match(faults(spark({ flow: [{ ...check('warning'), rule: 'IMPOSSIBLE_TO_INITIALIZE_STATE' }] })), /warning/)
  assert.equal(faults(spark({ flow: [{ ...check('warning'), rule: 'INEFFECTIVE' }] })), '')
  assert.equal(faults(spark({ warn_error: [{ ...check('warning'), rule: 'operator-reassociation' }] })), '')
})
test('freeing memory has no body to prove, other subprograms have', () => {
  const free = body.replace('   Hint', '   procedure Free is new Ada.Unchecked_Deallocation (T, A);\n   Hint'), u = rules({ 'm/p.ads': spec, 'm/p.adb': free }).units
  const at = line => results(u, spark({ spark: { 1: 'all', 2: 'spec' }, entities: { 2: { name: 'P.X', sloc: [{ file: 'p.adb', line, column: 4 }] } } }), out()).faults.join()
  assert.equal(at(4), ''); assert.match(at(6), /P\.X is not proved as a whole/)
})
test('a generic counts as proved only through an instance', () => {
  const generic = rules({ 'm/g.ads': 'generic\n   type E is private;\npackage G with SPARK_Mode is\nend G;', 'm/g.adb': 'package body G with SPARK_Mode is\nend G;', 'm/p.ads': spec, 'm/p.adb': body }).units
  const g = { stop_reason: 'STOP_REASON_GENERIC_UNIT', warn_error: [{ ...check('warning'), rule: 'generic-not-analyzed' }] }
  assert.deepEqual(results(generic, { ...spark({ proof: [check('info'), check('info', 'g.adb')] }), g }, out(2)).faults, [])
  assert.match(results(generic, { ...spark({}), g }, out()).faults.join('\n'), /g: no checks; is there an instance/)
})
