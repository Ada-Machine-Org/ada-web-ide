// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada texts to compare the Ada version with the JavaScript one: the samples, any folders named in CORPUS, and random damage to both.
import fs from 'node:fs'
import path from 'node:path'

export const library = JSON.parse(fs.readFileSync(new URL('../../data/library.json', import.meta.url)))
export function samples() {
  const out = [], take = (n, o) => { for (const [f, s] of Object.entries(o)) typeof s === 'string' ? out.push([`${n}/${f}`, s]) : take(`${n}/${f}`, s) }
  for (const p of library.projects) { take(p.name, p.src); take(p.name, p.boards) }
  for (const c of library.crates) take(c.name, c.specs)
  return out
}
/** Every different Ada file below the folders of CORPUS, separated by colons. */
export function corpus(dirs = (process.env.CORPUS || '').split(':').filter(Boolean)) {
  const seen = new Set(), out = [], visit = p => {
    const s = fs.statSync(p, { throwIfNoEntry: false }); if (!s) return
    if (s.isDirectory()) { for (const f of fs.readdirSync(p).sort()) visit(path.join(p, f)) } else if (/\.ad[bs]$/.test(p)) { const t = fs.readFileSync(p, 'utf8'); if (!seen.has(t)) { seen.add(t); out.push([p, t]) } }
  }
  dirs.forEach(visit); return out
}
/** Small, repeatable random numbers. */
export function random(seed) { let a = seed >>> 0; return n => { a = a + 0x6d2b79f5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) % n } }

const BITS = [' ', '\n', '\n\n', '\t', '\r\n', ';', '(', ')', '[', ']', ',', '.', "'", '"', '--', '--  ', '-- x := 1;', '--  - item', '-----', ':=', '=>', '..', '**', '<>', '<<', '>>', ':', '|', '@', '&', '-', '+', '/=', '1', '16#FF#', '1.5e-3', '1_0', '_', '#', '$', '\u00a0', '\u2003', '\u2028', '\ufeff', '\v', '\f', '\0',
  'end', 'end;', 'end if;', 'end loop;', 'end record;', 'begin', 'is', 'is\n', 'then', 'loop', 'else', 'elsif', 'or', 'or else', 'and then', 'when', 'when others =>', 'null;', 'null', 'record', 'case', 'if', 'for', 'while', 'declare', 'exception', 'private', 'with', 'with Inline', 'use', 'use type', 'type', 'subtype', 'package', 'package body', 'procedure', 'function', 'return', 'generic', 'new', 'separate', 'separate (A.B)', 'renames', 'task', 'task type', 'task body', 'protected', 'protected body', 'entry', 'accept', 'do', 'select', 'then abort', 'abort', 'terminate', 'delay until', 'raise', 'goto', 'exit when', 'pragma', 'overriding', 'not overriding', 'not', 'in', 'not in', 'of', 'all', 'some', 'range', 'mod', 'abstract', 'access', 'limited', 'at', 'reverse', 'xor',
  'X', 'Größe', 'ΣΑΣ', 'İ', 'tas\u212a', 'é', '😀', "'😀'", "'ä'", '"ä😀"', '--  ä 😀 ≤ →', "'''", "Integer'Last", 'A.B', '"+"', 'L1 : loop', 'X : Integer := 1;', 'procedure P;', 'procedure P is null;', 'function F return T is (1);']
/** The text with a few random changes: something put in, cut out, doubled, moved, or the rest missing. */
export function damage(text, next) {
  let s = text
  for (let n = 1 + next(4); n > 0; n--) {
    const a = next(s.length + 1), b = Math.min(s.length, a + next(next(3) ? 12 : 400))
    switch (next(8)) {
      case 0: case 1: case 2: s = s.slice(0, a) + (next(2) ? ' ' : '') + BITS[next(BITS.length)] + (next(2) ? ' ' : '') + s.slice(a); break
      case 3: case 4: s = s.slice(0, a) + s.slice(b); break
      case 5: s = s.slice(0, a) + s.slice(a, b) + s.slice(a); break
      case 6: s = s.slice(0, a) + BITS[next(BITS.length)] + s.slice(b); break
      default: s = next(2) ? s.slice(0, a) : s.slice(a)
    }
  }
  return s.toWellFormed()
}
/** A run of random pieces, which reaches places that damaged programs do not. */
export const rubble = next => Array.from({ length: 1 + next(40) }, () => BITS[next(BITS.length)]).join(next(2) ? ' ' : '')

const EXPRESSIONS = ['1', 'X', "Integer'Last", '(1 + 2) * 3', '-X ** 2', 'A (1 .. 3)', '(A, B, C)', '(1, 2, 3, 4, 5, 6, 7, 8)', '(X => 1, Longer => 2, others => <>)', '(if A then B elsif C then D else E)', '(case X is when 1 | 2 => A, when others => B)', '(for all I in 1 .. 3 => P (I))', '(for some X of L => X = 1)', '[for I in 1 .. 3 => I * I]', '[1, 2]', 'A and then B or else not C', 'X not in 1 .. 3 | 5', 'X in T', 'F (A, B => C).D (1)', '(declare X : constant Integer := 1; begin X)', 'new T\'(1)', '"text ä 😀"', "'😀'", "'ß'", 'Größe_1', '@ + 1', 'A & B & "c"', 'Machine.GPIO.Generic_Digital_In.Level_Type\'Value (Some_Long_Function_Name (Argument_One, Argument_Two))', '(raise Program_Error with "no")', 'A mod B rem C', 'abs X', '(T with X => 1)', '<>']
const REMARKS = ['--  short', '--  a longer remark that has to wrap when the window is narrow, with 1. a number and - a dash, ä ≤ 😀', '-- X := 1;', '--  - item', '--   indented', '--!', '--', '--------', '--  1. one', '--  (a) two ----', '-- begin  -- code']
const STATEMENTS = ['null;', 'X := Y;', 'Put ("x");', 'if A then null; elsif B then null; else null; end if;', 'case X is when 1 => null; when others => null; end case;', 'for I in reverse 1 .. 3 loop null; end loop;', 'L : while A loop exit L when B; end loop L;', 'declare X, Y : Integer := 1; Zz : T; begin null; exception when E : others => raise; end;', 'return X : T do null; end return;', 'accept E (X : in out T) do null; end E;', 'select accept E; or when A => delay 1.0; else null; end select;', 'select delay until T; then abort null; end select;', '<<L>> goto L;', 'raise E with "x";', 'delay until Clock + Seconds (1);', 'pragma Assert (X, "y");', 'loop null; end loop;']
const DECLARATIONS = ['X, Y : aliased constant Integer := 1;', 'type T is range 1 .. 10 with Size => 8, Volatile;', 'type T is record A : Integer; Bb, C : T (1 .. 3) := (others => 0); case D is when 1 => E : F; when others => null; end case; end record with Pack;', 'type T is array (Positive range <>, A range 1 .. 2) of aliased Integer;', 'type T is (A, B, \'c\');', 'type T is new P.Q with private;', 'subtype S is Integer range 1 .. 2;', 'procedure P (A : Integer; Longer : in out T := 1) with Pre => A > 1, Inline;', 'function F (A : Integer) return T is (A + 1) with Post => F\'Result > 1;', 'function "+" (L, R : T) return T renames Machine."+";', 'package P is new Machine.GPIO.Generic_Digital_In (A, B => C);', 'package P renames Q.R;', 'overriding procedure P is null;', 'not overriding function F return access T is abstract;', 'use type A.B, C.D;', 'for T use record at mod 4; A at 0 range 0 .. 7; end record;', "for T'Size use 8;", 'task type T (X : Integer) with Priority => 1 is entry E (1 .. 2) (A : B); end T;', 'protected P is procedure Q; private X : Integer; end P;', 'generic type T is (<>); with function F (X : T) return T is <>; X : Integer; package G is end G;', 'E : exception;', 'X : T renames Y (1);', 'A : access procedure (X : Integer);', 'N : constant := 16#FF#;']
/** The text with changes that mostly leave it Ada: other white space, expressions, names, remarks, statements and declarations. */
export function vary(text, next) {
  const parts = text.split(/(--[^\n]*|"[^"\n]*"|\s+|;)/), pick = l => l[next(l.length)], often = 5 + next(60)
  return parts.map((p, i) => {
    if (next(often) || !p) return p
    if (/^\s+$/.test(p)) return pick([' ', '\n', '\n\n', '   \n\n\n      ', '\t', ' \r\n', `  ${pick(REMARKS)}\n`, `\n${' '.repeat(next(20))}${pick(REMARKS)}\n${next(2) ? '\n' : ''}`, `\n${pick(REMARKS)}\n${pick(REMARKS)}\n`])
    if (p === ';') return pick([`; ${pick(STATEMENTS)}`, `;\n${pick(DECLARATIONS)}\n`, `;  ${pick(REMARKS)}\n`, `;\n\n${pick(STATEMENTS)}`])
    if (/^\d+$/.test(p)) return pick(EXPRESSIONS)
    if (/^[a-z]+$/i.test(p) && !next(3)) return next(2) ? p.toUpperCase() : pick(EXPRESSIONS)
    return p
  }).join('')
}

/** The same text with some names and numbers replaced by others that occur in the texts: still Ada, but with other meanings. */
export function swap(text, words, next) {
  const often = 3 + next(40)
  return text.replace(/--[^\n]*|"[^"\n]*"|'.'|[A-Za-z]\w*|\d[\w#.]*/g, w => next(often) || !/^\w/.test(w) ? w : /^\d/.test(w) ? NUMBERS[next(NUMBERS.length)] : KEPT.test(w) ? w : words[next(words.length)])
}
const NUMBERS = ['0', '1', '7', '8', '99', '256', '1_000', '16#FF#', '2#101#', '16#FFFF_FFFF_FFFF_FFFF#', '18446744073709551615', '123456789012345678901234567890', '9007199254740993', '1.5', '1e3', '3#12#', '36#zz#', '16#1#e2']
const KEPT = /^(abstract|access|aliased|all|and|array|begin|body|case|constant|declare|delay|delta|digits|do|else|elsif|end|entry|exception|exit|for|function|generic|if|in|is|limited|loop|mod|new|not|null|of|or|others|out|package|pragma|private|procedure|protected|raise|range|record|renames|return|reverse|select|separate|subtype|tagged|task|terminate|then|type|until|use|when|while|with|xor)$/i
export const words = text => text.replace(/--[^\n]*|"[^"\n]*"/g, '').match(/[A-Za-z][\w.]*/g)?.filter(w => !KEPT.test(w)) || ['X']

/** A project in which names mean something in every way the analysis knows: overloads, ranges, generics, views, tasks, renamings. */
export const project = {
  'kinds.ads': `package Kinds is
   type Colour is (Red, Green, Blue, 'x', 'X');
   type Level is range 0 .. 100;  subtype Low is Level range 0 .. 9;  type Percent is new Level range 1 .. 16#64#;  type Same is new Low;
   type Byte is mod 256;  type Real is digits 6;  type Fixed is delta 0.1 range 0.0 .. 1.0;  type Big is range 0 .. 18446744073709551615;
   type Secret is private;  None : constant Secret;  type Later;  type Link is access Later;
   type Point is record X, Y : Level := 1; Shade : Colour; end record;
   type Shape (Kind : Colour) is record Centre : Point; case Kind is when Red => Radius : Low; when others => Wide, High : Percent := 50; end case; end record;
   type Later is record Next : Link; Value : Low; end record;
   type Table is array (Level range <>) of Point;  type On_Event is access procedure (Pin : Natural; Now : Level);
   procedure Put (X : Integer);  procedure Put (X : String);  procedure Put (X : Boolean);  procedure Put (X : Colour);  procedure Put (X : Point);  procedure Put (X : Float; Aft : Low := 2);  procedure Put (C : Character; To : Level);
   function Make (X, Y : Level) return Point;  function Make (Shade : Colour) return Point;  function "+" (L, R : Point) return Point;  function Both return Table;
   procedure Both (A : Low; B : Percent := 20);  function Is_Low (L : Level) return Boolean is (L < 10);  procedure Nothing is null;
   Failed : exception;  Limit : constant Level := 101;  Fine : constant Low := 9;  Wrong : Same := 10;
private
   type Secret is record Hidden : Low := 12; Inner : Point; end record;  None : constant Secret := (Hidden => 3, Inner => (1, 2, Red));
end Kinds;`,
  'kinds.adb': `with Lists; with Kinds.Tools;
package body Kinds is
   package Points is new Lists (Element => Point, Room => 8, Image => To_Text);  package Tools_Too renames Kinds.Tools;  use Points;
   function To_Text (P : Point) return String is ("p");  function Helper (S : Secret) return Low is (S.Hidden);
   procedure Put (X : Integer) is begin null; end Put;  procedure Put (X : String) is begin null; end Put;  procedure Put (X : Boolean) is null;  procedure Put (X : Colour) is null;
   procedure Put (X : Point) is begin Put (X.Shade); Put (Boolean'(True)); Put (X => To_Text (X)); Put (3); Put (1.5); Put (1.5, Aft => 11); Put (True); Put ("a"); Put ('a', 7); Put (C => 'b', To => 200); Put (Red); Put (Y => 1); end Put;
   procedure Put (X : Float; Aft : Low := 2) is null;  procedure Put (C : Character; To : Level) is null;
   function Make (X, Y : Level) return Point is ((X => X, Y => Y, Shade => Red));  function Make (Shade : Colour) return Point is (others => <>);
   function "+" (L, R : Point) return Point is (L.X + R.X, L.Y + R.Y, Shade => L.Shade);
   function Both return Table is begin return R : Table (1 .. 2) do R (1).X := 200; R (Make (1, 2).X).Shade := Blue; end return; end Both;
   procedure Both (A : Low; B : Percent := 20) is
      L : List;  S : Shape (Red);  T : Table := (1 => (X => 1, Y => 2, Shade => Green), 2 => Make (Red), 3 => Make (X => 1, Y => 300));  N : Link := new Later'(Next => null, Value => 10);
   begin
      Append (L, (1, 2, Blue));  Points.Append (To => L, E => Make (1, 2));  S.Centre.X := A;  S.Radius := 12;  S := (Kind => Red, Centre => (X | Y => 5, Shade => Red), Radius => 3);
      Both (A => 12, B => 0);  Both (12);  Both (1, 2, 3);  N.Next.Value := Both (1).X;  S := (S with delta Radius => 4);  T (1).Missing := 1;  S.Nowhere := 1;  Tools_Too.Turn (T (2), By => 400);
      for I in T'Range loop Put (T (I)); exit when T (I).X = 100 or else (for some P of T => P.X = 1 and Is_Low (P.Y)); end loop;
      declare Put : Integer := 1; use type Tools.Unit; begin Put := Put + 1; Kinds.Put (Put); Gone.Away (1); end;
      case S.Kind is when Red | Green => null; when Blue => raise Failed; when 'x' .. 'X' => null; end case;
   exception when E : Failed => Put (Msg (E)); when others => null;
   end Both;
end Kinds;`,
  'lists.ads': `generic
   type Element is private;  Room : Positive := 4;  with function Image (E : Element) return String is <>;  with package Other is new Kinds.Tools.Generic_Unit (<>);
package Lists is
   type List is limited private;  procedure Append (To : in out List; E : Element);  function Size (L : List) return Natural;  generic with procedure Visit (E : Element); procedure Each (L : List);
private
   type Store is array (1 .. Room) of Element;  type List is record Data : Store; Count : Natural := 0; end record;
end Lists;`,
  'lists.adb': `package body Lists is
   procedure Append (To : in out List; E : Element) is begin To.Count := To.Count + 1; To.Data (To.Count) := E; Other.Go (Image (E)); end Append;
   function Size (L : List) return Natural is (L.Count);  procedure Each (L : List) is begin for I in 1 .. L.Count loop Visit (L.Data (I)); end loop; end Each;
end Lists;`,
  'kinds-tools.ads': `package Kinds.Tools is
   type Unit is (Metre, Second);  procedure Turn (P : in out Point; By : Level := 3);  generic type T is (<>); package Generic_Unit is procedure Go (S : String); end Generic_Unit;
   Copy : Point renames Origin;  Origin : Point := (0, 0, Red);  Name : String := "x" with Volatile, Alignment => 4;
end Kinds.Tools;`,
  'worker.ads': `with Kinds; use Kinds; with Ada.Real_Time; with Missing.Things;  private with Kinds.Tools;
package Worker with SPARK_Mode, Abstract_State => (State with External) is
   task type Runner (Speed : Low) with Priority => 3 is entry Start (P : Point); entry Stop; end Runner;
   protected Shared is procedure Set (V : Level); function Get return Level; entry Wait (V : out Level); private Value : Level := 0; Is_Set : Boolean := False; end Shared;
   One : Runner (3);  Two : Runner (Speed => 12);  Handler : On_Event;  procedure Do_It (X : Level) with Pre => X < Limit and then Shared.Get = X, Global => (In_Out => State);
end Worker;`,
  'worker.adb': `with System; use type System.Address; use Ada.Real_Time;
package body Worker is
   use all type Colour;  Next : Time := Clock;
   protected body Shared is procedure Set (V : Level) is begin Value := V; Is_Set := True; end Set; function Get return Level is (Value); entry Wait (V : out Level) when Is_Set is begin V := Value; Is_Set := False; end Wait; end Shared;
   task body Runner is Where : Point; Next : Level; begin accept Start (P : Point) do Where := P; end Start; loop select accept Stop; exit; or delay until Clock + Milliseconds (10); end select; Shared.Set (Where.X); Shared.Wait (Next); Shared.Value := 1; end loop; Put (Speed); end Runner;
   procedure Do_It (X : Level) is Old : constant Level := Shared.Get; procedure Inner (Y : Level) is begin Do_It (X => Y); end Inner; begin One.Start (Make (X, Old)); One.Start ((1, 2, Red)); Inner (Old); Two.Stop; Kinds.Tools.Turn (Kinds.Tools.Origin, 5); pragma Assert (X = Old, "same"); System.Halt; Interfaces.Go; end Do_It;
end Worker;`,
  'main.adb': `with Worker; with Kinds.Tools; with Lists;
procedure Main is use Kinds.Tools; use Kinds; X : Colour := Red; begin Worker.Do_It (5); Worker.Do_It (500); Kinds.Put (X); Put (Metre); Turn (Origin); Main.X := Blue; Kinds.Red.Foo; Put (Origin.X'Image & Name); end Main;`,
}
