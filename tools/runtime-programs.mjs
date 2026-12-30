// SPDX-License-Identifier: AGPL-3.0-or-later
// For each statement of the descriptions of the runtimes: small programs that the compiler accepts or refuses with a runtime.
// All programs of a statement must have the same outcome. The words for it are in src/platform/runtimes.js.
const main = (decl, code, withs = '') => ({ 'main.adb': `${withs}\nprocedure Main is\n${decl}\nbegin\n${code}\nend Main;\n` })
/** A package W next to Main. */
const pack = (spec, body, code = 'null;', decl = '', withs = '') => ({ ...main(decl, code, 'with W;'), 'w.ads': `${withs}\npackage W is\n${spec}\nend W;\n`, ...(body && { 'w.adb': `package body W is\n${body}\nend W;\n` }) })
const N = 'N : Integer := 5 with Volatile;', idle = 'task body T is begin loop null; end loop; end T;'

export const EMPTY = main('', 'null;')
/** The smallest program in which a task waits. */
export const TASK = pack('task T;', 'task body T is begin loop delay 1.0; end loop; end T;')

/** An interrupt of the board that the runtime leaves to programs, as Ada.Interrupts.Names has it. */
const interrupt = 'UART1_Interrupt'
export const PROGRAMS = {
  tasks: [pack('task T;', idle), pack('task type T; A, B : T;', idle)],
  protected: [pack('protected P is entry Wait; procedure Set; private Ready : Boolean := False; end P;', 'protected body P is entry Wait when Ready is begin Ready := False; end Wait; procedure Set is begin Ready := True; end Set; end P;', 'W.P.Set; W.P.Wait;'),
    pack('protected P is procedure Set; private Ready : Boolean := False; end P;', 'protected body P is procedure Set is begin Ready := True; end Set; end P;', 'W.P.Set;')],
  delay: [main('', 'delay 0.5;')],
  clock: [main('T : Time := Clock;', 'T := T + Milliseconds (5); delay until T;', 'with Ada.Real_Time; use Ada.Real_Time;')],
  interrupts: [pack(`protected P is procedure Handle with Attach_Handler => Ada.Interrupts.Names.${interrupt}; end P;`, 'protected body P is procedure Handle is null; end P;', 'null;', '', 'with Ada.Interrupts.Names;')],
  rendezvous: [pack('task T is entry E; end T;', 'task body T is begin loop accept E; end loop; end T;', 'W.T.E;'), pack('protected P is entry E; private Ready : Boolean := False; end P;', 'protected body P is entry E when Ready is begin null; end E; end P;', 'select W.P.E; else null; end select;'), pack('task T;', idle, 'abort W.T;')],
  dynamic: [main('task T; task body T is begin null; end T;', 'null;'), pack('task type T; type Ref is access T;', idle, 'null;', 'R : W.Ref := new W.T;')],
  handler: [main(`Bad : exception; ${N}`, 'if N = 5 then raise Bad; end if;\nexception when Bad => N := 1;')],
  propagation: [main(`Bad : exception; ${N} procedure P is begin if N = 5 then raise Bad; end if; end P;`, 'P;\nexception when Bad => N := 1;')],
  checks: [main(`type Small is range 1 .. 10; S : Small := 1 with Volatile; ${N}`, 'S := Small (N * 3);')],
  finalization: [pack('type T is new Ada.Finalization.Controlled with null record;', '', 'null;', 'X : W.T;', 'with Ada.Finalization;')],
  heap: [main('type Ref is access Integer; R : Ref with Volatile;', 'R := new Integer; R.all := 1;')],
  results: [main(`${N} function F (K : Integer) return String is (1 .. K => 'x');`, "N := F (N)'Length;")],
  tagged: [pack('type I is interface; function F (X : I) return Integer is abstract; type A is new I with null record; overriding function F (X : A) return Integer is (1); type B is new A with null record; overriding function F (X : B) return Integer is (2); function Any (X : I\'Class) return Integer is (F (X));', '', 'N := W.Any (X);', `X : W.B; ${N}`)],
  image: [main(N, "N := Integer'Image (N)'Length;"), main(`type Colour is (Red, Green); C : Colour := Red with Volatile; ${N}`, "N := C'Image'Length;"), main(`F : Float := 5.0 with Volatile; ${N}`, "N := F'Image'Length;"), main(`S : String (1 .. 2) := "12" with Volatile; ${N}`, "N := Integer'Value (S);"),
    main(`L : Long_Long_Integer := 5 with Volatile; ${N}`, "N := L'Image'Length;"), main('F : Float with Volatile; S : String (1 .. 3) := "1.5" with Volatile;', "F := Float'Value (S);")],
  float: [main('F : Float := 5.0 with Volatile; L : Long_Float := 5.0 with Volatile;', 'F := F * 2.5 + 1.0; L := L / 3.0;')],
  maths: [main('F : Float := 5.0 with Volatile;', 'F := Sqrt (F) + Sin (F);', 'with Ada.Numerics.Elementary_Functions; use Ada.Numerics.Elementary_Functions;')],
  strings: [main(N, 'N := Ada.Strings.Fixed.Index ("abc", "b");', 'with Ada.Strings.Fixed;'), main(`package B is new Ada.Strings.Bounded.Generic_Bounded_Length (9); S : B.Bounded_String; ${N}`, 'S := B.To_Bounded_String ("ab"); N := B.Length (S);', 'with Ada.Strings.Bounded;')],
  text: [main('', 'Ada.Text_IO.Put_Line ("Hello");', 'with Ada.Text_IO;')],
  containers: [main('package V is new Ada.Containers.Vectors (Positive, Integer); X : V.Vector;', 'X.Append (1);', 'with Ada.Containers.Vectors;'), main('package V is new Ada.Containers.Bounded_Vectors (Positive, Integer); X : V.Vector (3);', 'X.Append (1);', 'with Ada.Containers.Bounded_Vectors;')],
  wide: [main("W : Wide_Character := 'a' with Volatile;", "W := 'b';")],
}
