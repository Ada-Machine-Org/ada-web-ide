// SPDX-License-Identifier: AGPL-3.0-or-later
// One test per defect found in review, so that none of them comes back.
import test from 'node:test'
import assert from 'node:assert/strict'
import { project, problems, library, at } from './helpers.mjs'
import * as R from '../src/ada/refactor.js'
import { parse } from '../src/ada/syntax.js'
import { format } from '../src/ada/format.js'
import { boardManifest } from '../src/platform/project.js'

const make = (main, packs = {}) => ({ ...project('blink', ['pico']), docs: { ...Object.fromEntries(Object.entries(project('blink').docs).filter(([k]) => /^board@pico/.test(k))), 'main#body': format(main), ...Object.fromEntries(Object.entries(packs).map(([k, v]) => [k, format(v)])) } })
const span = (p, d, a, b) => { const i = at(p, d, a), j = p.docs[d].indexOf(b, i) + b.length; return [i, j] }
const errors = p => problems(p).filter(x => x.severity === 'error').map(x => x.msg)
const MAIN = body => `procedure Main is\n   Total : Integer := 0;\n   Limit : constant := 5;\n   procedure Tick is\n   begin\n      Total := Total + 1;\n   end Tick;\n   function Level return Integer is (Total);\nbegin\n${body}\nend Main;\n`

test('a missing semicolon between statements is reported', () => {
  for (const s of ['Board.Setup Climate.Start (Healthy);', 'Healthy := True null;', 'X := 1 Y := 2;']) assert.match(parse(`procedure Main is\nbegin\n   ${s}\nend Main;\n`).errors[0]?.msg || '', /missing ";"/, s)
  for (const s of ['X := not null_Id;', "X := Integer'Last;", 'Put ("a", B => 2);', 'delay until Next;', 'X := (if A then B else C);']) assert.deepEqual(parse(`procedure Main is\nbegin\n   ${s}\nend Main;\n`).errors, [], s)
})
test('commented-out code keeps its lines', () => {
  const s = 'procedure Main is\nbegin\n   -- Board.Setup;\n   -- Healthy := Status = Sensor.Ok;\n   null;\nend Main;\n'; assert.ok(format(s).includes('   -- Board.Setup;\n   -- Healthy := Status = Sensor.Ok;\n'))
})
test('extract constant refuses values that change', () => {
  const p = make(MAIN('   for K in 1 .. 3 loop\n      Total := Level + K;\n   end loop;\n   Total := Total * 2;\n   Total := Limit * 4;')), go = (a, b) => R.extractConstant(p, library, 'main#body', ...span(p, 'main#body', a, b), 'Fixed')
  assert.match(go('Level + K', 'K').error, /called again|variable/); assert.match(go('Total * 2', '2').error, /variable/); assert.ok(!go('Limit * 4', '4').error)
})
test('extract procedure leaves variables alone that a nested subprogram changes', () => {
  const p = make(MAIN('   Total := 10;\n   Tick;\n   Total := Total * 2;')), r = R.extractProcedure(p, library, 'main#body', ...span(p, 'main#body', 'Total := 10', 'Total * 2;'), 'Work')
  assert.ifError(r.error); assert.match(r.next.docs['main#body'], /procedure Work is/)
})
test('rename follows a private type and refuses what it cannot tell apart', () => {
  const packs = { 'units#spec': 'package Units is\n   type Pair is private;\n   function Low_Of (P : Pair) return Integer;\nprivate\n   type Pair is record\n      Low : Integer := 0;\n   end record;\nend Units;\n', 'units#body': 'package body Units is\n   function Low_Of (P : Pair) return Integer is\n   begin\n      return P.Low;\n   end Low_Of;\nend Units;\n' }
  const p = make('with Units;\nprocedure Main is\n   P : Units.Pair;\nbegin\n   if Units.Low_Of (P) = 0 then\n      null;\n   end if;\nend Main;\n', packs)
  let r = R.rename(p, library, 'units#spec', at(p, 'units#spec', 'Pair'), 'Span'); assert.ifError(r.error); assert.doesNotMatch(Object.values(r.next.docs).join(), /\bPair\b/)
  r = R.rename(p, library, 'units#body', at(p, 'units#body', 'P.Low', 2), 'First'); assert.ifError(r.error); assert.match(r.next.docs['units#spec'], /First\s*: Integer/)
})
test('names that exist already are refused everywhere', () => {
  const p = make(MAIN('   Total := 10;\n   Tick;'))
  assert.ok(R.rename(p, library, 'main#body', at(p, 'main#body', 'Limit'), 'Total').error); assert.ok(R.extractConstant(p, library, 'main#body', at(p, 'main#body', '10'), at(p, 'main#body', '10', 2), 'Total').error)
  assert.match(errors({ ...p, docs: { ...p.docs, 'main#body': p.docs['main#body'].replace('Limit', 'Total') } }).join(), /already declared/)
  const c = project('climate_station', ['pico']); for (const n of ['System', 'Integer', 'RP2040', 'Machine']) assert.ok(R.rename(c, library, 'signals#spec', at(c, 'signals#spec', 'Signals'), n).error, n)
})
test('move takes the body away when nothing needs it any more', () => {
  const p = make('with A;\nprocedure Main is\nbegin\n   A.Go;\nend Main;\n', { 'a#spec': 'package A is\n   procedure Go;\nend A;\n', 'a#body': 'package body A is\n   procedure Go is\n   begin\n      null;\n   end Go;\nend A;\n' })
  const r = R.moveSubprogram(p, library, 'a#spec', at(p, 'a#spec', 'Go'), 'B'); assert.ifError(r.error); assert.equal(r.next.docs['a#body'], undefined); assert.deepEqual(errors(r.next), [])
})
test('move does not expose private components', () => {
  const p = make('with Q;\nprocedure Main is\n   B : Q.Buffer;\nbegin\n   Q.Put (B);\nend Main;\n', { 'q#spec': 'package Q is\n   type Buffer is private;\n   procedure Put (To : in out Buffer);\nprivate\n   type Buffer is record\n      N : Integer := 0;\n   end record;\nend Q;\n', 'q#body': 'package body Q is\n   procedure Put (To : in out Buffer) is\n   begin\n      To.N := To.N + 1;\n   end Put;\nend Q;\n' })
  assert.match(R.moveSubprogram(p, library, 'q#spec', at(p, 'q#spec', 'Put'), 'Other').error, /only package Q can see/)
})
test('an object named like its package does not hang the analysis', () => {
  const p = project('climate_station', ['pico']); for (const [a, b] of [['Now', 'Climate'], ['Now', 'Machine']]) assert.doesNotThrow(() => R.rename(p, library, 'main#body', at(p, 'main#body', a), b))
})
test('missing bodies can be created for several subprograms at once', () => {
  const p = make('with A;\nprocedure Main is\nbegin\n   A.Go;\n   A.Stop;\nend Main;\n', { 'a#spec': 'package A is\n   procedure Go;\n   procedure Stop;\nend A;\n' }), r = R.createBody(p, library, 'a#spec'); assert.ifError(r.error); assert.deepEqual(errors(r.next), [])
})
test('names from a used package without source are not called undefined', () => {
  assert.deepEqual(errors({ ...make('with Ada.Real_Time;\nuse Ada.Real_Time;\nprocedure Main is\n   Next : Time := Clock;\nbegin\n   delay until Next;\nend Main;\n'), profile: 'light-tasking' }), [])
})
test('Main is a procedure with a body and without parameters', () => {
  for (const s of ['procedure Main (X : Integer) is\nbegin\n   null;\nend Main;\n', 'function Main return Integer is (1);\n']) assert.match(errors(make(s)).join(), /where the program starts/)
})
test('a broken Board variant concerns its own target, while that is selected', () => {
  const p = project('blink', ['pico', 'uno']); p.docs['board@uno#body'] = p.docs['board@uno#body'].replace(';', '')
  assert.ok(problems(p).length && problems(p).every(x => x.targets.join() === 'uno')); assert.deepEqual(problems({ ...p, targets: ['pico'] }), [])
})
test('crates and finalization are checked against targets and runtime', () => {
  const p = project('blink', ['pico', 'uno']); p.crates = ['cortex_m']; const l = problems(p).filter(x => x.code === 'crate-target'); assert.equal(l.length, 1); assert.deepEqual(l[0].targets, ['uno']); assert.match(boardManifest(p, 'uno'), /Not supported here: cortex_m/)
  assert.match(errors(make('with Ada.Finalization;\nprocedure Main is\n   X : Ada.Finalization.Controlled;\nbegin\n   null;\nend Main;\n')).join(), /embedded runtime/)
  assert.deepEqual(errors(make('with Machine.Async;\nprocedure Main is\nbegin\n   null;\nend Main;\n')), [])
})

// ---- second review: valid Ada that was called wrong ----
const M = 'procedure Main is\nbegin\n   null;\nend Main;\n'
const VALID = {
priv:make(M,{'aa#spec':'package Aa is\n   function Ready return Boolean;\n   function Cnt (P : Integer) return Natural;\nprivate\n   function Cnt (P : Integer) return Natural is (P + 1);\n   Flag : Boolean := False;\n   function Ready return Boolean is (Flag);\nend Aa;\n'}),
tick:make(M,{'ab#spec':'package Ab is\n procedure Run;\nprivate\n procedure Tick (N : Natural);\nend Ab;\n','ab#body':'package body Ab is\n procedure Tick (N : Natural) is\n begin\n null;\n end Tick;\n procedure Run is\n begin\n Tick (3);\n end Run;\nend Ab;\n'}),
over:make('with Log;\nprocedure Main is\nbegin\n Log.Put (3);\n Log.Put (True);\nend Main;\n',{'log#spec':'package Log is\n procedure Put (X : Integer);\n procedure Put (X : Boolean);\nend Log;\n','log#body':'package body Log is\n procedure Put (X : Boolean) is\n begin\n null;\n end Put;\n procedure Put (X : Integer) is\n begin\n null;\n end Put;\nend Log;\n'}),
use:make(M,{'hw#spec':'with Interfaces; use Interfaces;\npackage Hw is\n procedure Set (V : Unsigned_32);\nend Hw;\n','hw#body':'package body Hw is\n Shadow : Unsigned_32 := 0;\n procedure Set (V : Unsigned_32) is\n begin\n Shadow := V;\n end Set;\nend Hw;\n'}),
cb:make(M,{'cb#spec':'package Cb is\n type Handler is access procedure (Pin : Natural);\n type Isr is access protected procedure (A, B : Integer);\n procedure Each (Do_It : not null access procedure (V : Integer); X : Integer);\n type Cmp is access function (Left, Right : Integer) return Boolean;\nend Cb;\n','cb#body':'package body Cb is\n procedure Each (Do_It : not null access procedure (V : Integer); X : Integer) is\n begin\n Do_It (X);\n end Each;\nend Cb;\n'}),
exc:make('with Ada.Exceptions;\nwith Ada.Text_IO;\nprocedure Main is\nbegin\n null;\nexception\n when E : Constraint_Error =>\n Ada.Text_IO.Put_Line (Ada.Exceptions.Exception_Name (E));\n when E : others =>\n Ada.Text_IO.Put_Line (Ada.Exceptions.Exception_Name (E));\nend Main;\n'),
gen:make(M,{'ut#spec':'package Ut is\n generic\n type T is private;\n Zero : T;\n procedure Clear (A : out T);\nend Ut;\n','ut#body':'package body Ut is\n procedure Clear (A : out T) is\n begin\n A := Zero;\n end Clear;\nend Ut;\n'}),
imp:make(M,{'cc#spec':'package Cc is\n procedure Wfi;\n pragma Import (C, Wfi, "wfi");\nend Cc;\n'}),
abs:make(M,{'dev#spec':'package Dev is\n type Sensor is interface;\n function Read (S : Sensor) return Integer is abstract;\nend Dev;\n'}),
inc:make(M,{'st#spec':'package St is\n type Item is private;\n procedure Go (I : in out Item);\nprivate\n type Impl;\n type Item is access all Impl;\nend St;\n','st#body':'package body St is\n type Impl is record\n N : Integer := 0;\n end record;\n procedure Go (I : in out Item) is\n begin\n I.N := I.N + 1;\n end Go;\nend St;\n'}),
idx:make('procedure Main is\n type Cell is record\n X, Y : Integer := 0;\n end record;\n type Cells is array (1 .. 4) of Cell;\n Data : Cells;\n Slot : constant Integer := 2;\n Sum : Integer := 0;\nbegin\n Data (Slot).X := 4;\n for I in Data\'Range loop\n Data (I).X := Data (I).Y * 2;\n Sum := Sum + Data (I).X;\n end loop;\nend Main;\n'),
}
test('valid Ada is not called wrong', () => { for (const [k, p] of Object.entries(VALID)) assert.deepEqual(errors({ ...p, profile: 'embedded' }), [], k) })
test('generic child packages see the names of their parent', () => {
  assert.deepEqual(errors(make(M, { 'bus#spec': 'package Bus is\n   type Byte is mod 256;\nend Bus;\n', 'bus.port#spec': 'generic\n   with procedure Send (B : Byte);\npackage Bus.Port is\n   procedure Twice (B : Byte);\nend Bus.Port;\n', 'bus.port#body': 'package body Bus.Port is\n   procedure Twice (B : Byte) is\n   begin\n      Send (B);\n      Send (B);\n   end Twice;\nend Bus.Port;\n' })), [])
})
test('rename tells overloads apart by type, whatever the order of the bodies', () => {
  const p = VALID.over, r = R.rename(p, library, 'log#spec', at(p, 'log#spec', 'Put'), 'Print'); assert.ifError(r.error); assert.match(r.next.docs['main#body'], /Log\.Print \(3\);\s+Log\.Put \(True\);/); assert.match(r.next.docs['log#body'], /Print \(X : Integer\)/)
})
test('the index in Table (I).Field counts', () => {
  const p = VALID.idx; assert.ok(!problems(p).some(x => /never used/.test(x.msg))); assert.ifError(R.rename(p, library, 'main#body', at(p, 'main#body', 'Slot'), 'Place').error)
  assert.match(errors({ ...p, docs: { ...p.docs, 'main#body': p.docs['main#body'].replace('(Slot)', '(Slto)') } }).join(), /"Slto" is undefined/)
})
test('extracting under a use clause works, exits of outer loops are refused', () => {
  const p = make('with Ada.Text_IO;\nuse Ada.Text_IO;\nprocedure Main is\n   N : Integer := 0;\nbegin\n   Outer : for I in 1 .. 3 loop\n      for J in 1 .. 3 loop\n         exit Outer when J = 2;\n      end loop;\n   end loop Outer;\n   N := N + 1;\nend Main;\n'), go = (a, b) => R.extractProcedure(p, library, 'main#body', ...span(p, 'main#body', a, b), 'New_Step').error
  assert.ifError(go('N := N + 1', ';')); assert.match(go('for J', 'end loop;'), /exit/)
})
test('a private child unit is a unit, not a with clause', () => {
  for (const s of ['private package Motor.Ramp is\n   Limit : Integer := 3;\nend Motor.Ramp;\n', 'private procedure Motor.Stop;\n', 'private with Ada.Calendar;\nprivate package Motor.Ramp is new G (Integer);\n']) { assert.equal(parse(s).error ?? null, null, s); assert.equal(format(s), s) }
})
