// SPDX-License-Identifier: AGPL-3.0-or-later
// Small programs of correct Ada, each made for some constructs. GNAT 16 accepts all of them (-gnatc -gnatX), so nothing in them may be called an error.

/** Name -> the units of the program. */
export const programs = {
  derived: [
    `package P is type C is (Red, Green); type T is tagged record X : Integer; end record; type U is private; procedure Go (V : T; N : Integer := 1); procedure Do_It (V : in out U); function Make return U; private type U is new Integer; end P;`,
    `with P; package R is type D is new P.C; type E is new P.T with null record; type F is new P.U; A : D := Red; end R;`,
    `with R; with P; procedure M is use type R.D; X : R.D := R.Green; Y : R.E; Z : R.F := R.Make; type Mine is new P.C; W : Mine := Green; use all type R.D; type Bits is new Integer; begin R.Go (Y); R.Go (V => Y, N => 2); Y.Go; R.Do_It (Z); if X = R.Red or W = Red then X := Green; end if; end M;`],
  derived_subtypes: [
    `procedure M is package P is type T is range 0 .. 9; subtype U is T range 1 .. 3; type V is private; function F return U is (1); function G (X : access U) return Integer is (1); function H return V; private type V is new Integer; function H return V is (1); end P; type D is new P.T; type E is new P.V; subtype S is D; type Z is new S; A : D := F; B : E := H; C : Z := F; X : aliased D := 1; N : Integer := G (X'Access); begin null; end M;`],
  declare_renames: [
    `procedure M is A : Integer := (declare X : constant Integer := 2; Z renames X; Y : Integer renames X; begin X + Z + Y); begin null; end M;`],
  shifts: [
    `with Interfaces; procedure M is type Reg is new Interfaces.Unsigned_32; X : Reg := 1; begin X := Shift_Left (X, 2) or Rotate_Right (X, Amount => 3); end M;`],
  derived_from_library: [
    `with Interfaces; use Interfaces; with Interfaces.C; with Ada.Strings.Unbounded; with Ada.Calendar; package P is type U is new Unsigned_8; type V is new Interfaces.Unsigned_8; type Int is new Interfaces.C.int; type Char is new Interfaces.C.char; type Str is new Ada.Strings.Unbounded.Unbounded_String; type Time is new Ada.Calendar.Time; end P;`,
    `with Ada.Strings.Unbounded; use Ada.Strings.Unbounded; with Ada.Finalization; use Ada.Finalization; package Q is type Str is new Unbounded_String; type Guard is new Limited_Controlled with null record; end Q;`,
    `with P; use P; procedure M is A : U := Shift_Left (1, 2); B : V := Rotate_Right (1, 2); C : Char := To_C ('x'); D : Character := To_Ada (C); S : Str := To_Unbounded_String ("abc"); N : Natural := Length (S); Y : Integer := Year (Clock); I : Int := 1; begin A := Shift_Right (A, 1); end M;`,
    `with Q; use Q; procedure N is S : Str := To_Unbounded_String ("abc"); L : Natural := Length (S); G : Guard; begin Append (S, "d"); Initialize (G); end N;`],
  derived_from_system: [
    `with System; use System; package P is type Order is new Bit_Order; type Other is new System.Bit_Order; end P;`,
    `with P; use P; procedure M is A : Order := High_Order_First; B : Other := Low_Order_First; begin null; end M;`],
  derived_from_unknown: [
    `with Ada.Strings.Unbounded; package P is type Str is new Ada.Strings.Unbounded.Unbounded_String; end P;`,
    `with P; use P; procedure M is S : Str := To_Unbounded_String ("abc"); N : Natural := Length (S); begin null; end M;`],
  layouts: [
    `with System; package P is type T is private; type D (N : Boolean) is private; private type T is record A, B : Integer; end record; for T use record A at 0 range 0 .. 31; B at 4 range 0 .. 31; end record; type D (N : Boolean) is record C : Integer; end record; for D use record N at 0 range 0 .. 31; C at 4 range 0 .. 31; end record; type E is new D; end P;`],
  overloads_far: [
    `package P is procedure Put (Text : String); procedure Put (Value : Integer; Base : Integer := 10); end P;`,
    `with P; use P; procedure M is type Low is range 0 .. 9; procedure Put (X : Low) is null; procedure Inner is procedure Put (Y : Boolean) is null; begin Put (Y => True); Put (X => 3); Put (Text => "a"); end Inner; begin Put (Text => "a"); Put (300, Base => 2); Put (Value => 3); Inner; end M;`],
  instances: [
    `generic type T is private; with procedure Out_It (X : T); procedure Show (Item : T; Twice : Boolean := False);`,
    `with Show; procedure M is type A is (X, Y); procedure P1 (V : Integer) is null; procedure P2 (V : A) is null; procedure Put is new Show (Integer, P1); procedure Put is new Show (T => A, Out_It => P2); procedure Put (S : String) is null; type R is range 0 .. 5; generic N : Integer; procedure G (V : R); procedure G (V : R) is begin if N = 1 then G (V => 2); end if; end G; procedure H is new G (300); begin Put (3); Put (Item => Y, Twice => True); Put (S => "a"); H (V => 3); end M;`],
  families: [
    `procedure M is type Low is range 0 .. 3; protected P is entry E (1 .. 20) (V : Low); entry E2 (1 .. 20); end P; protected body P is entry E (for I in 1 .. 20) (V : Low) when I > 3 is begin null; end E; entry E2 (for I in 1 .. 20) when I = 1 is begin null; end E2; end P; begin P.E (15) (3); P.E (16) (V => 2); P.E2 (17); end M;`],
  body_overloads: [
    `package P is procedure Put (X : Integer) is null; procedure Put (Y : Boolean); end P;`,
    `package body P is procedure Put (Y : Boolean) is begin Put (X => 1); Put (Y => False); end Put; end P;`],
  with_private: [
    `package P is type A is tagged private; private type A is tagged record X : Integer; end record; end P;`,
    `package P.C is type D is abstract new P.A with private; function F (V : D) return Integer is abstract; private type D is abstract new P.A with record W : Integer; end record; end P.C;`,
    `with P.C; package Q is type E is new P.C.D with record K : Integer; end record; overriding function F (V : E) return Integer is (V.K + 1); end Q;`],
  discr_derived: [
    `procedure M is type A (N : Integer) is record X : Integer; end record; type B (K : Integer) is new A (N => K); type C is new A; subtype S is C (3); V : B (2); W : S; begin V.X := V.K; W.X := W.N; end M;`],
  labels: [
    `procedure M is begin goto L; <<L>> null; end M;`],
  labels_nested: [
    `procedure M is X : Integer := 0; begin <<Again>> X := X + 1; for I in 1 .. 3 loop if X < 3 then goto Again; end if; goto Next; <<Next>> null; end loop; declare Y : Integer := X; begin if Y > 1 then goto Done; end if; X := Y; end; <<Done>> <<Finished>> null; end M;`],
  accepts: [
    `procedure M is X : Integer := 0; task T is entry S (A : Integer); entry F (1 .. 3) (B : in out Integer; C : Boolean := True); entry Q; end T; task body T is begin accept S (A : Integer) do X := A; end S; for K in 1 .. 3 loop accept F (K) (B : in out Integer; C : Boolean := True) do if C then B := B + K; end if; exception when others => B := 0; end F; end loop; select accept S (A : Integer) do X := A + 1; end S; or when X > 1 => accept Q; X := 2; or terminate; end select; end T; Y : Integer := 1; begin T.S (A => 1); T.F (2) (Y, C => False); T.F (2) (Y); T.Q; end M;`],
  handlers: [
    `procedure M is begin null; exception when others => declare Limit : Integer := 3; begin if 1 < Limit then null; end if; end; for I in 1 .. 2 loop if I = 1 then null; end if; end loop; end M;`],
  handler_in_handler: [
    `procedure M is X : exception; begin raise X; exception when E : X => null; when E : others => declare Limit : Integer := 1; begin Limit := 2; exception when F : others => Limit := 4; if E'Size = F'Size then raise; end if; end; end M;`],
  handler_scope: [
    `procedure M is type R is record A : Integer; end record; E : R := (A => 1); begin E.A := 2; exception when E : Constraint_Error => raise; when others => E.A := 3; end M;`],
  uses: [
    `package P is package Q is X : Integer; end Q; end P;`,
    `with P; procedure M is use P; use Q; begin X := 1; end M;`],
  uses_context: [
    `package P is package Q is X : Integer; end Q; end P;`,
    `with P; use P; use P.Q; procedure M is begin X := 1; Q.X := 2; end M;`],
  use_hidden: [
    `package P is X : Integer; end P;`,
    `with P; use P; procedure M is P : Integer := 1; begin X := P; end M;`],
  renamings: [
    `procedure M is package A0 is X : Integer := 1; end A0; package A1 renames A0; package A2 renames A1; package A3 renames A2; package A4 renames A3; package A5 renames A4; package A6 renames A5; package A7 renames A6; package A8 renames A7; package A9 renames A8; package A10 renames A9; package A11 renames A10; package A12 renames A11; begin A12.X := A11.X; end M;`],
  raises: [
    `procedure M is Failed : exception; Name : constant String := "a"; X : Integer := 1; begin if X = 1 then raise Failed with "no " & Name; end if; X := (if X = 1 then 2 else raise Failed with Name); end M;`],
  extension: [
    `procedure M is package P is type A is tagged record X : Integer; end record; type B is new A with record Y, Z : Integer; end record; type C is new B with null record; type D is new C with record W : Boolean; end record; end P; use P; V : A := (X => 1); W : B := (V with Y => 2, Z => 3); U : C := (W with null record); T : D := (U with W => True); S : B := B'(A with Y | Z => 2); R : B := (V with 1, 2); begin W.X := W.Y + U.Y + U.X + T.Z; T.W := False; S.Y := R.Z; W := (W with delta Y => 1, X => 2); end M;`],
  bodies: [
    `procedure M is procedure P (X : Boolean) is begin null; end P; procedure P (X : Integer) is begin null; end P; begin P (True); P (1); end M;`],
  bodies_mixed: [
    `procedure M is type Byte is range 0 .. 255; procedure P (X : Byte); procedure P (X : Integer) is begin null; end P; procedure P (X : Byte) is begin null; end P; begin P (Integer'(300)); P (X => Byte'(3)); end M;`],
  block_task: [
    `procedure M is begin declare task T is entry S; end T; task body T is begin accept S; end T; procedure Q (A : Integer); procedure Q (A : Integer) is begin null; end Q; begin T.S; Q (A => 1); end; end M;`],
  discriminants: [
    `procedure M is type Kind is (A, B); type R (K : Kind := A; N : Natural := 0) is record case K is when A => X : Integer; when B => Y : String (1 .. N); case N is when 0 => null; when others => Z : Boolean; end case; end case; end record; V : R (K => B, N => 3); subtype S is R (B, 3); W : S; type L; type P is access L; type L (D : Integer) is record Next : P; end record; Q : P := new L (3); O : P := new L'(D => 1, Next => null); begin V.Y (1) := 'a'; W.Z := V.N = 3; Q.Next := new L (D => 4); O.Next.Next := null; end M;`],
  arrays: [
    `procedure M is type Day is (Mon, Tue); type V is array (Positive range <>) of Integer; type T is array (Day, 1 .. 2) of Integer; A : V (1 .. 4) := (1 | 2 => 5, 3 .. 4 => 6); B : T := (Mon => (1, 2), Tue => (1 => 3, 2 => 4)); C : array (Day range Mon .. Tue) of V (1 .. 2) := (others => (others => 0)); D : constant V := [for I in 1 .. 3 => I * 2]; S : constant String := (1 .. 3 => 'x'); begin A (A'First .. 2) := A (3 .. A'Last); B (Mon, 1) := C (Tue) (2); for E of A loop E := E + D (1); end loop; for D in Day loop B (D, 2) := Day'Pos (D); end loop; for I in A'Range loop A (I) := S'Length; end loop; end M;`],
  access_types: [
    `procedure M is type F is access function (Left, Right : Integer) return Integer; type P is access all Integer; function Add (Left, Right : Integer) return Integer is (Left + Right); procedure Each (Visit : not null access procedure (Item : Integer)) is begin Visit (Item => 3); Visit.all (4); end Each; G : F := Add'Access; X : aliased Integer := 1; Q : P := X'Access; C : access constant Integer := X'Access; procedure Show (Item : Integer) is null; begin X := G (Left => 1, Right => 2) + G.all (3, 4); Q.all := C.all; Each (Show'Access); end M;`],
  loops: [
    `procedure M is N : Integer := 0; begin Outer : for I in reverse 1 .. 3 loop Inner : while N < 4 loop N := N + Outer.I; exit Outer when N = 3; exit Inner; end loop Inner; end loop Outer; B : declare X : Integer := 1; begin B.X := M.N; end B; for K in 1 .. 9 when K mod 2 = 0 loop N := K; end loop; for C of String'("abc") loop if C = 'a' then N := 1; end if; end loop; end M;`],
  cases: [
    `procedure M is type E is (One, Two, Three); subtype S is E range One .. Two; X : E := One; Y : Integer; begin case X is when S => Y := 1; when Three => Y := (case X is when One | Two => 1, when Three => 2); end case; if X in One | Three then Y := 2; elsif X not in S then Y := 3; end if; Y := (if X = One then 1 elsif X = Two then 2 else 3); end M;`],
  expressions: [
    `procedure M is type V is array (1 .. 3) of Integer; A : V := (1, 2, 3); X : Integer := (declare T : constant Integer := A (1); U : constant Integer := T + 1; begin T * U); B : Boolean := (for all I in A'Range => A (I) > 0) and then (for some E of A => E = X); S : Integer := [for E of A => E]'Reduce ("+", 0); begin X := @ + 1; A (2) := @ * 2; B := not B xor (X = S); end M;`],
  filters: [
    `procedure M is type V is array (Positive range <>) of Integer; A : V (1 .. 3) := (1, 2, 3); B : V := [for E of A when E > 1 => E * 2]; begin B (1) := 1; end M;`],
  returns: [
    `procedure M is type R is record A, B : Integer; end record; function F (X : Integer) return R is begin return Z : R do Z.A := X; Z.B := (if X > 0 then Z.A else 0); end return; end F; function G return R is begin return Z : constant R := F (1); end G; function H return R is (A => 1, B => 2); function I (Q : R) return Integer is (Q.A); X : Integer := F (2).A + I (Q => G) + H.B; begin X := 1; end M;`],
  privates: [
    `package P is type T is private; Zero : constant T; type U (D : Integer) is limited private; type W is tagged private; function Make (X : Integer) return T; procedure Do_It (Self : in out W; By : Integer := 1); function Val (Self : W) return Integer; private type T is record F : Integer; end record; Zero : constant T := (F => 0); type U (D : Integer) is limited record G : Integer := D; end record; type W is tagged record H : Integer := 0; end record; end P;`,
    `package body P is function Make (X : Integer) return T is begin return (F => X); end Make; procedure Do_It (Self : in out W; By : Integer := 1) is begin Self.H := Self.H + By; end Do_It; function Val (Self : W) return Integer is (Self.H); end P;`,
    `with P; procedure M is A : P.T := P.Make (1); V : P.W; U : P.U (3); X : Integer := U.D; use type P.T; begin V.Do_It; V.Do_It (By => 2); X := V.Val + 1; if A = P.Zero then A := P.Make (X => X); end if; end M;`],
  prefixed: [
    `procedure M is package P is type T is tagged record X : Integer := 1; end record; procedure Set (Self : in out T; To : Integer); function Get (Self : T) return Integer is (Self.X); function "+" (L, R : T) return T is ((X => L.X + R.X)); type D is new T with record Y : Integer := 2; end record; overriding function "+" (L, R : D) return D is (L); overriding procedure Set (Self : in out D; To : Integer); procedure All_Of (Self : T'Class); end P; package body P is procedure Set (Self : in out T; To : Integer) is begin Self.X := To; end Set; overriding procedure Set (Self : in out D; To : Integer) is begin T (Self).Set (To); Self.Y := Self.X; end Set; procedure All_Of (Self : T'Class) is C : T'Class := Self; begin C.Set (C.Get); end All_Of; end P; A : P.D; use type P.T; B : P.T; begin A.Set (To => 3); A.X := A.Get + A.Y; A.All_Of; P.T'Class (A).Set (1); B := B + B; end M;`],
  interfaces: [
    `procedure M is package P is type I is limited interface; procedure Go (Self : in out I; N : Integer) is abstract; type J is limited interface and I; type T is limited new J with record X : Integer; end record; overriding procedure Go (Self : in out T; N : Integer); type A is abstract tagged null record; function F (Self : A) return Integer is abstract; type B is new A with null record; overriding function F (Self : B) return Integer is (3); end P; package body P is overriding procedure Go (Self : in out T; N : Integer) is begin Self.X := N; end Go; end P; V : P.T; W : P.B; begin V.Go (N => W.F); P.Go (V, 3); V.X := 1; end M;`],
  generics: [
    `generic type E is private; type I is (<>); type A is array (I range <>) of E; Zero : E; with function "<" (L, R : E) return Boolean is <>; with procedure Swap (L, R : in out E); package G is type T is record X : E; end record; procedure Sort (V : in out A); function First (V : A) return E; end G;`,
    `package body G is procedure Sort (V : in out A) is begin for K in V'First .. I'Pred (V'Last) loop if V (I'Succ (K)) < V (K) then Swap (L => V (K), R => V (I'Succ (K))); end if; end loop; end Sort; function First (V : A) return E is (if V'Length = 0 then Zero else V (V'First)); end G;`,
    `with G; procedure M is type V is array (Positive range <>) of Integer; procedure Sw (L, R : in out Integer) is T : constant Integer := L; begin L := R; R := T; end Sw; package N is new G (E => Integer, I => Positive, A => V, Zero => 0, Swap => Sw); use N; A : V (1 .. 2) := (2, 1); C : N.T := (X => 1); generic type Item is limited private; N1 : in Integer := 3; procedure Nothing (X : in out Item; K : Integer := N1); procedure Nothing (X : in out Item; K : Integer := N1) is begin null; end Nothing; procedure No is new Nothing (Integer); procedure Nope is new Nothing (Item => Boolean, N1 => 4); B : Boolean := True; begin Sort (A); N.Sort (V => A); C.X := First (A); No (C.X, K => 2); Nope (X => B); end M;`],
  formal_packages: [
    `generic type E is private; package G is X : E; type T is record Y : E; end record; end G;`,
    `with G; generic with package P is new G (<>); with package Q is new G (E => Integer); use P; package H is Z : P.T := (Y => P.X); W : T := Z; A : Integer := Q.X; B : T := (Y => X); end H;`,
    `with G; with H; procedure M is package A is new G (Integer); package B is new H (P => A, Q => A); begin B.W := (Y => A.X); B.B.Y := 3; end M;`],
  formal_types: [
    `generic type T (<>) is tagged private; type D is new Integer; type F is digits <>; type X is delta <>; type M is mod <>; type R is range <>; type P is access all T; type S is abstract new T with private; type W is interface; type Q is access function (A : R) return M; type I; package G is procedure Go (A : T; B : D; C : F) is null; function Low return R is (R'First); function Next (V : M) return M is (V + 1); end G;`],
  protecteds: [
    `procedure M is protected type Box (Size : Positive) is procedure Put (V : Integer); entry Get (V : out Integer); entry Fam (Boolean) (V : Integer); function Full return Boolean; private Value : Integer := 0; Has : Boolean := False; Room : Integer := Size; end Box; protected body Box is procedure Put (V : Integer) is begin Value := V; Has := True; end Put; entry Get (V : out Integer) when Has is begin V := Value; Has := False; Box.Value := Size; end Get; entry Fam (for B in Boolean) (V : Integer) when Has or B is begin Value := V; if B and Fam (B)'Count = 0 then requeue Fam (not B) with abort; end if; end Fam; function Full return Boolean is (Has); end Box; X : Box (3); Y : Integer; begin X.Put (V => 1); X.Get (Y); X.Fam (True) (3); if X.Full then null; end if; select X.Get (Y); or delay 1.0; Y := 0; end select; select X.Get (Y); else null; end select; select delay 1.0; then abort Y := 2; end select; end M;`],
  tasks: [
    `procedure M is task type W (Id : Integer) is entry Start (N : Integer); entry Stop; end W; task body W is Count : Integer := Id; begin accept Start (N : Integer) do Count := N; end Start; loop select accept Stop; exit; or delay 0.1; Count := Count + 1; end select; end loop; if W'Terminated then abort W; end if; end W; type P is access W; A : W (1); B : array (1 .. 2) of W (2); C : P := new W (Id => 3); task Single; task body Single is begin null; end Single; begin A.Start (N => 1); B (1).Start (2); C.Start (3); C.all.Stop; abort A, B (2); end M;`],
  children: [
    `package A is type T is private; private type T is record X : Integer; end record; Hidden : Integer := 1; end A;`,
    `package A.B is procedure Go (V : in out T); end A.B;`,
    `package body A.B is procedure Go (V : in out T) is begin V.X := Hidden; A.Hidden := V.X; end Go; end A.B;`,
    `private package A.C is Z : Integer := Hidden; end A.C;`,
    `with A.B; use A.B; procedure M is V : A.T; use A; W : T; begin Go (V); B.Go (V => W); end M;`],
  renames: [
    `package P is type T is (Red, Green); subtype S is T; X : T := Red; function "&" (L, R : T) return Boolean is (L = R); procedure Put (V : T) is null; E : exception; end P;`,
    `with P; procedure M is Y : P.T renames P.X; procedure Show (V : P.T) renames P.Put; function Same (L, R : P.T) return Boolean renames P."&"; function Rouge return P.T renames P.Red; package Q renames P; Oops : exception renames P.E; use type P.S; use all type Q.T; Z renames P.X; begin Show (Y); Show (V => Red); Put (Green); if Same (Rouge, P.Green) or else Y = Q.Red or else P."=" (Y, Z) then raise Oops; end if; exception when Oops | Constraint_Error => null; end M;`],
  operators: [
    `procedure M is package P is type C is record Re, Im : Integer; end record; function "+" (L, R : C) return C is ((L.Re + R.Re, L.Im + R.Im)); function "-" (X : C) return C; function "=" (L : C; R : Integer) return Boolean is (L.Re = R); end P; package body P is function "-" (X : C) return C is begin return (Re => -X.Re, Im => -X.Im); end "-"; end P; use P; A : C := (1, 2); begin A := A + (-A); A := "+" (A, P."-" (A)); if A = 3 and then Standard."=" (A.Re, 1) then A := P."+" (L => A, R => A); end if; end M;`],
  attributes: [
    `procedure M is type E is (A, B); type F is delta 0.1 range 0.0 .. 1.0; X : E := E'First; S : String := E'Image (X) & X'Image; N : Integer := E'Pos (B) + S'Length + E'Width; Y : E := E'Val (N mod 2); Z : F := F'Small; subtype Sub is Integer range Integer'Min (1, 2) .. Integer'Max (3, N); L : constant := Integer'Size; T : array (1 .. 2, 1 .. 3) of Integer; begin N := T'Length (2) + T'First (1); X := E'Succ (Y); X := E'Value ("A"); if X'Valid and N in Sub'Range then N := L; end if; Z := F'Base (0.5); end M;`],
  representation: [
    `procedure M is type Flags is record A, B : Boolean; C : Integer range 0 .. 63; end record; for Flags use record A at 0 range 0 .. 0; B at 0 range 1 .. 1; C at 0 range 2 .. 7; end record; for Flags'Size use 8; type E is (On, Off); for E use (On => 1, Off => 2); type R is record X : Integer; end record with Size => 32, Pack; V : Integer with Size => 32, Volatile; N : constant := 8; type B is mod 2 ** N with Size => N; for V'Alignment use 4; pragma Pack (Flags); begin V := 1; end M;`],
  contracts: [
    `package P is type T is private with Type_Invariant => Is_Ok (T); subtype Even is Integer with Dynamic_Predicate => Even mod 2 = 0; function Is_Ok (X : T) return Boolean; procedure Inc (X : in out Integer) with Pre => X < Limit, Post => X = X'Old + 1; function Half (X : Even) return Integer is (X / 2) with Post => Half'Result * 2 = X; Limit : constant Integer := 100; private type T is record F : Integer := 0; end record; function Is_Ok (X : T) return Boolean is (X.F >= 0); end P;`,
    `package body P is procedure Inc (X : in out Integer) is Start : constant Integer := X; begin while X < Start + 1 loop pragma Loop_Invariant (X >= Start); X := X + 1; end loop; end Inc; end P;`],
  anonymous: [
    `procedure M is type N; type L is access all N; type N is record V : Integer; Next : access N; Prev : L; end record; A : aliased N := (V => 1, Next => null, Prev => null); P : access N := A'Access; function F (X : access N) return access N is (X.Next); procedure Q (X : access constant N; Y : not null L) is null; begin A.Next := P; P.Next.V := 2; if F (P) /= null then F (P).V := 3; end if; P.Prev := A'Unchecked_Access; Q (P, Y => P.Prev); P.all.V := 3; end M;`],
  calls_in_names: [
    `procedure M is type V is array (1 .. 2) of Integer; type R is record A : V; end record; type T is array (1 .. 3) of R; X : T; function F (I : Integer) return T is (X); function Id (I : Integer) return Integer is (I); begin X (Id (1)).A (Id (I => 2)) := F (3) (1).A (2); X (1 .. 2) := X (2 .. 3); X (3) := R'(A => (others => F (1) (2).A (1))); end M;`],
  iterators: [
    `with Ada.Containers.Vectors; procedure M is package V is new Ada.Containers.Vectors (Positive, Integer); L : V.Vector; N : Integer := 0; use V; begin L.Append (1); for E of L loop N := N + E; end loop; for C in L.Iterate loop N := N + V.Element (C); L (C) := N; end loop; for C : Cursor in L.Iterate loop N := Element (C); end loop; for E : Integer of L loop E := 0; end loop; end M;`],
  inits: [
    `procedure M is Pi : constant := 3.14; A, B : Integer := 0; C, D : aliased Integer; type T is record A, B : Integer := 0; C : access Integer := null; end record; X : T := (A | B => 1, others => <>); Y : T := (1, 2, null); type U is array (1 .. 2) of T; Z : U := (1 => X, 2 => (A => 1, others => <>)); type W is record In_1 : T; In_2 : U; end record; Q : W := (In_1 => (A => 1, B => 2, C => null), In_2 => (others => (A | B => 3, C => <>))); begin Q.In_2 (1).A := A + B; Z (2).C := C'Unchecked_Access; D := Integer (Pi); Y := Q.In_1; end M;`],
  overloads: [
    `procedure M is type A is (Red, Blue); type B is (Red, Green); procedure P (X : A) is null; procedure P (X : B) is null; function F return Integer is (1); function F (X : Integer) return Integer is (X); function F return Boolean is (True); X : Integer := F; begin P (A'(Red)); P (Green); P (Blue); X := F (F); X := F (X => 1); if F then null; end if; for I in A loop P (I); end loop; for I in B range Red .. Green loop P (I); end loop; end M;`],
  nested: [
    `procedure M is X : Integer := 1; procedure Outer (N : Integer) is X : Integer := N; procedure Inner; package Q is procedure Go; end Q; package body Q is Y : Integer := X; procedure Go is begin Y := M.X + Outer.X + Y; Inner; end Go; begin Go; end Q; procedure Inner is begin Outer.X := Outer.N; if X > 9 then Outer (N => X); end if; end Inner; begin Q.Go; end Outer; begin Outer (X); end M;`],
  package_body_handler: [
    `package P is procedure Go; end P;`,
    `package body P is X : Integer; procedure Go is null; begin X := 1; <<Again>> X := X + 1; if X < 3 then goto Again; end if; exception when E : others => declare Y : Integer := 2; begin X := Y; end; end P;`],
  with_nested: [
    `package P is package Q is X : Integer; end Q; end P;`,
    `with P; with P; package R is package S renames P.Q; Z : Integer renames S.X; end R;`,
    `with R; use R; use R.S; procedure M is begin X := Z; S.X := 1; declare use R.S; Y : Integer := X; begin X := Y; end; end M;`],
  use_body: [
    `with P; use P; package A is procedure Go; end A;`,
    `package P is package Q is X : Integer; end Q; end P;`,
    `package body A is use Q; procedure Go is begin X := 1; end Go; end A;`],
  allocators: [
    `procedure M is type S is access String; type I is access Integer; A : S := new String'("ab"); B : S := new String (1 .. 3); C : I := new Integer; D : I := new Integer'(4); begin A.all := B.all (1 .. 2); A (1) := B (2); C.all := D.all; if A'Length = 2 and A.all'Length = 2 then null; end if; end M;`],
  delays: [
    `with Ada.Real_Time; use Ada.Real_Time; procedure M is T : Time := Clock; P : constant Time_Span := Milliseconds (10); begin delay until T + P; T := T + 2 * P; delay 0.5; delay To_Duration (P); end M;`],
  params_aspects: [
    `procedure M is procedure P (X : Integer with Unreferenced; Y : Integer) is begin if Y = 1 then null; end if; end P; begin P (1, 2); end M;`],
  target_names: [
    `procedure M is type R is record A : Integer; end record; type V is array (1 .. 2) of R; X : V := (others => (A => 1)); begin X (1).A := @ + @; X (2) := (@ with delta A => 3); X := (X with delta 1 => (A => 2)); end M;`],
  null_records: [
    `procedure M is type A is null record; type B is record null; end record; type C is tagged null record; X : A := (null record); Y : B; Z : C; begin null; end M;`],
  character_literals: [
    `procedure M is type Suit is ('C', 'D', Joker); X : Suit := 'C'; type T is array (Suit) of Integer; A : T := ('C' => 1, 'D' | Joker => 2); begin A ('D') := A (X); case X is when 'C' .. 'D' => null; when Joker => X := 'D'; end case; end M;`],
  body_private: [
    `package P is type T is private; type U is limited private; private type R; type T is access R; type U is record V : T; end record; end P;`,
    `package body P is type R is record A : Integer; N : T; end record; procedure Q (X : T; Y : U) is begin X.A := 1; X.N.A := Y.V.A; end Q; end P;`],
  generic_child: [
    `generic type T is private; package G is X : T; end G;`,
    `generic package G.C is Y : T := X; end G.C;`,
    `with G.C; procedure M is package A is new G (Integer); package B is new A.C; begin B.Y := A.X; end M;`],
  generic_use: [
    `package P is type T is range 1 .. 3; end P;`,
    `with P; generic use P; X : T; package G is Y : T := X; end G;`],
  entry_requeue: [
    `procedure M is protected P is entry A (X : Integer); private entry B (X : Integer); N : Integer := 0; end P; protected body P is entry A (X : Integer) when True is begin requeue B; end A; entry B (X : Integer) when N = 0 is begin N := X; end B; end P; begin P.A (1); end M;`],
  iterated_nested: [
    `procedure M is type T is array (1 .. 2, 1 .. 2) of Integer; A : T := (for I in 1 .. 2 => (for J in 1 .. 2 => I * J)); B : Boolean := (for all I in A'Range (1) => (for some J in A'Range (2) => A (I, J) = I)); C : T := [for I in 1 .. 2 => [for J in 1 .. 2 => (if I = J then 1 else 0)]]; begin A := C; B := not B; end M;`],
  hides_package: [
    `package Stack is type Stack is record N : Integer; end record; procedure Push (S : in out Stack) is null; end Stack;`,
    `with Stack; use Stack; procedure M is S : Stack.Stack; begin Stack.Push (S); S.N := 1; Push (S); end M;`],
  incomplete_inside: [
    `procedure M is type N; type L is access N; type N is record Next : L; end record; package P is type T is private; function "+" (L, R : T) return T; private type T is range 0 .. 9; function "+" (L, R : T) return T is (L); end P; X : P.T; Y : L := new N; begin X := P."+" (X, X); Y.Next := Y; end M;`],
  dispatch: [
    `with Ada.Finalization; package P is type T is new Ada.Finalization.Controlled with record A : Integer := 0; end record; overriding procedure Initialize (X : in out T); overriding procedure Finalize (X : in out T); type L is limited new Ada.Finalization.Limited_Controlled with null record; end P;`,
    `package body P is procedure Initialize (X : in out T) is begin X.A := 1; end Initialize; procedure Finalize (X : in out T) is begin Ada.Finalization.Controlled (X).Finalize; Ada.Finalization.Finalize (Ada.Finalization.Controlled (X)); end Finalize; end P;`],
  storage: [
    `with Ada.Unchecked_Deallocation; with Ada.Unchecked_Conversion; with System; with System.Storage_Elements; use System.Storage_Elements; procedure M is type R is record X : Integer; end record; type P is access R; procedure Free is new Ada.Unchecked_Deallocation (Object => R, Name => P); type B4 is array (1 .. 4) of Storage_Element with Component_Size => 8; function To_Bytes is new Ada.Unchecked_Conversion (Source => Integer, Target => B4); A : P := new R'(X => 1); X : Integer := 1; Y : Integer with Address => X'Address, Import; Z : B4 := To_Bytes (Y); Q : System.Address := System.Null_Address; begin Free (A); Free (X => A); Z (1) := 0; if System."=" (Q, System.Null_Address) then Q := To_Address (16#10#); end if; end M;`],
  io: [
    `with Ada.Text_IO; use Ada.Text_IO; with Ada.Integer_Text_IO; procedure M is package F is new Float_IO (Float); package E is new Ada.Text_IO.Enumeration_IO (Boolean); X : Float := 1.0; T : File_Type; begin Put_Line (Item => "a"); F.Put (Item => X, Fore => 1); E.Put (True); Ada.Integer_Text_IO.Put (3, Width => 2); New_Line (2); Open (File => T, Mode => In_File, Name => "a"); while not End_Of_File (T) loop declare L : constant String := Get_Line (T); begin Put (L (L'First .. L'Last)); end; end loop; exception when E1 : Name_Error | Use_Error => Put ("no"); when Data_Error => null; end M;`],
  modular: [
    `procedure M is type Bits is mod 2 ** 8 with Size => 8; type Reg is record Lo : Bits range 0 .. 15; Hi : Bits; end record with Size => 16; begin null; end M;`,
    `package Z is type Flags is array (0 .. 7) of Boolean with Pack, Default_Component_Value => False; type Big is digits 6 range -1.0 .. 1.0; type Fx is delta 0.01 digits 8; X : Fx := 1.0; end Z;`],
  nested_generic: [
    `package P is generic type T is private; package Stack is procedure Push (X : T); function Pop return T; Empty : exception; end Stack; generic type T is (<>); function Next (X : T) return T; end P;`,
    `package body P is package body Stack is Data : array (1 .. 3) of T; Top : Natural := 0; procedure Push (X : T) is begin Top := Top + 1; Data (Top) := X; end Push; function Pop return T is begin if Top = 0 then raise Empty with "empty"; end if; return R : constant T := Data (Top) do Top := Top - 1; end return; end Pop; end Stack; function Next (X : T) return T is (T'Succ (X)); end P;`,
    `with P; procedure M is package S is new P.Stack (Integer); function N is new P.Next (T => Integer); use S; X : Integer; begin Push (1); S.Push (X => N (2)); X := Pop + N (X => 1); exception when Empty => null; end M;`],
  null_excl: [
    `procedure M is type P is not null access all Integer; type R (D : not null access Integer) is limited null record; X : aliased Integer := 1; A : P := X'Access; B : R (X'Access); procedure Q (Y : not null access Integer := X'Access) is begin Y.all := B.D.all; end Q; begin Q; Q (A); Q (Y => A); end M;`],
  unconstrained: [
    `procedure M is type T is array (Natural range <>, Boolean range <>) of Character; A : T (0 .. 2, False .. True) := (0 => ('a', 'b'), 1 | 2 => (False => 'c', True => 'd')); subtype U is T (0 .. 1, Boolean); S : String (1 .. 5) := (1 => 'x', 2 .. 3 => 'y', others => ' '); W : Wide_String := "ab"; function R (X : String) return String is (X & 'c' & X); begin S (2 .. 4) := S (1 .. 3); if R ("a") = "aca" and then W'Length = 2 and then U'Length (1) = 2 then A (1, True) := S (3); end if; end M;`],
  blocks: [
    `procedure M is begin A : declare X : Integer := 1; use type Standard.String; package B is Y : Integer; end B; procedure C (Z : Integer := X) is null; begin X := B.Y; A.X := 2; C; C (Z => 1); declare X : Boolean := True; begin A.X := 3; if X then null; end if; end; end A; begin null; end; end M;`],
  if_case_loops: [
    `procedure M is X : Integer := 0; type E is (A, B, C); V : E := B; begin if X = 0 then declare Y : Integer := 1; begin X := Y; end; elsif X = 1 then for I in E loop V := I; end loop; else for I in reverse E range A .. B loop exit when I = V; end loop; end if; case V is when A | C => declare Q : Integer := 2; begin X := Q; end; when B => for K in 1 .. 2 loop X := K; end loop; end case; loop X := X + 1; exit when X > 9; end loop; end M;`],
  string_ops: [
    `procedure M is type T is new Integer; function "abs" (X : T) return T is (X); function "and" (L, R : T) return T is (L + R); function "not" (X : T) return Boolean is (X = 0); A : T := abs 3; B : T := A and 4; begin B := "and" (A, "abs" (B)); if not B then A := B ** 2 mod 7 rem 3; end if; end M;`],
  user_literals: [
    `procedure M is package P is type T is private with Integer_Literal => To_T; function To_T (S : String) return T; function "+" (L, R : T) return T; private type T is record V : Integer; end record; function "+" (L, R : T) return T is ((V => L.V + R.V)); end P; package body P is function To_T (S : String) return T is ((V => Integer'Value (S))); end P; X : P.T := 3; use all type P.T; begin X := X + To_T ("4") + 5; end M;`],
  indexing: [
    `package P is type T is tagged private with Constant_Indexing => Get, Variable_Indexing => Ref_To; type R (E : access Integer) is limited null record with Implicit_Dereference => E; function Get (X : T; I : Integer) return Integer; function Ref_To (X : aliased in out T; I : Integer) return R; private type A is array (1 .. 3) of aliased Integer; type T is tagged record D : A; end record; end P;`,
    `package body P is function Get (X : T; I : Integer) return Integer is (X.D (I)); function Ref_To (X : aliased in out T; I : Integer) return R is (R'(E => X.D (I)'Access)); end P;`,
    `with P; procedure M is X : aliased P.T; Y : Integer; begin X (1) := 2; Y := X (2) + X.Get (I => 3); X.Ref_To (1).E.all := Y; end M;`],
  spark: [
    `package P with SPARK_Mode, Abstract_State => (State with External => Async_Writers), Initializes => State is procedure Go (X : in out Integer; Y : Integer) with Global => (In_Out => State), Depends => (X => (X, Y, State), State => State), Pre => Y > 0, Contract_Cases => (X > 0 => X'Old = Y, others => True); G : Integer := 0 with Ghost; function Id (A : Integer) return Integer with Import, Convention => C, External_Name => "id", Post => Id'Result = A; end P;`,
    `package body P with Refined_State => (State => (S1, S2)) is S1 : Integer := 0 with Volatile, Async_Writers; S2 : Integer := 0; procedure Go (X : in out Integer; Y : Integer) with Refined_Global => (In_Out => (S1, S2)) is Tmp : Integer; begin Tmp := S1; for I in 1 .. Y loop pragma Loop_Variant (Increases => I); X := X + Tmp; end loop; pragma Assert (for all J in 1 .. 3 => J > 0); S2 := X; end Go; end P;`],
  pragmas: [
    `pragma Ada_2022; with Interfaces.C; procedure M is procedure Handler; pragma Import (C, Handler, "h"); pragma Unreferenced (Handler); X : Interfaces.C.int := 0; pragma Volatile (X); pragma Warnings (Off, "abc"); pragma Assert (Interfaces.C."=" (X, 0), "x" & X'Image); use type Interfaces.C.int; begin X := X + 1; pragma Inspection_Point (X); end M;`],
  limited_with: [
    `limited with Q; package P is type A is access all Q.B; type C is record X : A; end record; end P;`,
    `with P; package Q is type B is record Y : P.C; end record; end Q;`,
    `with P; with Q; procedure M is V : aliased Q.B; W : P.C := (X => V'Unchecked_Access); begin W.X.Y.X := null; W.X := V'Unchecked_Access; end M;`],
  private_with: [
    `private with Q; package P is pragma Elaborate_Body; type T is limited private; private type T is limited record X : Q.B; end record; end P;`,
    `package Q is type B is range 1 .. 3; end Q;`,
    `package body P is procedure Go (V : in out T) is use type Q.B; begin V.X := V.X + 1; end Go; end P;`],
  child_body: [
    `package A is private X : Integer := 0; type R is record F : Integer; end record; end A;`,
    `package A.B is procedure Go; end A.B;`,
    `with A.D; package body A.B is V : R; procedure Go is begin X := D.Z; V.F := A.X; V := (F => 1); A.B.Go; B.Go; end Go; end A.B;`,
    `package A.D is Z : Integer := 2; end A.D;`],
  access_procs: [
    `procedure M is type H is access procedure (Code : Integer; Text : String); type PH is access protected procedure; type Table is array (1 .. 2) of H; procedure One (Code : Integer; Text : String) is null; T : Table := (others => One'Access); type R is record On : H := null; end record; V : R; protected P is procedure Fire; end P; protected body P is procedure Fire is null; end P; Z : PH := P.Fire'Access; begin T (1) (3, Text => "a"); T (2).all (Code => 4, Text => "b"); V.On := One'Access; V.On (1, "c"); V.On.all (Code => 1, Text => "d"); Z.all; end M;`],
  conv: [
    `procedure M is type A is range 0 .. 9; type B is new A range 1 .. 5; subtype C is B range 2 .. 3; X : A := A (B'(3)); Y : C := C (X); type V is array (1 .. 2) of A; type W is new V; P : V := (1, 2); Q : W := W (P); Z : Integer := Integer (Float (X) * 1.5) + Integer (Y); begin P := V (Q); end M;`],
  enum_shadow: [
    `procedure M is type A is (X, Y, Z); type B is (Y, Z, W); function F (V : A) return Integer is (A'Pos (V)); function F (V : B) return Integer is (B'Pos (V)); N : Integer; T : array (A) of B := (X => W, Y => Z, Z => Y); begin N := F (X) + F (W) + F (B'(Y)); for I in Y .. A'(Z) loop T (I) := Y; end loop; case T (X) is when Y => N := 1; when Z .. W => null; end case; end M;`],
  params_defaults: [
    `procedure M is Def : constant Integer := 3; procedure P (A, B : Integer := Def; C : in out Integer; D : out Integer) is begin D := A + B; C := D; end P; X, Y : Integer := 0; begin P (C => X, D => Y); P (1, C => X, D => Y); P (1, 2, X, Y); P (B => 1, C => X, D => Y); end M;`],
  return_access: [
    `procedure M is type R; type P is access all R; type R is record N : P; V : Integer; end record; H : aliased R := (null, 1); function F return P is (H'Unchecked_Access); function G (X : P) return P is (X.N); begin F.V := 2; F.N := F; F.all.N.V := 3; G (F).V := 4; G (X => F.N).N := null; end M;`],
  real_literals: [
    `procedure M is X : Float := 1.0E-3 + 16#F.F#E1; Y : constant := 2#1010_1010#; Z : Duration := 0.5; A : Integer := 1_000; begin X := Float (Y) * Float (Z) + X ** 2; A := A / 2; end M;`],
  abort_req: [
    `with Ada.Task_Identification; use Ada.Task_Identification; procedure M is task A is entry E (N : Integer); end A; task body A is I : Task_Id := Current_Task; begin select when I'Size > 0 => accept E (N : Integer) do if N = 0 then requeue E; end if; end E; else null; end select; end A; begin select A.E (1); or delay 0.1; end select; exception when Tasking_Error => abort A; end M;`],
  package_use_in_spec: [
    `package P is pragma Elaborate_Body; type T is range 1 .. 9; package Consts is Max : constant T := 9; end Consts; use Consts; X : T := Max; private use type T; Y : Boolean := X = Max; end P;`,
    `package body P is procedure Q is begin X := Max; end Q; end P;`,
    `with P; package R is package Alias renames P.Consts; use Alias; Z : P.T := Max; subtype S is P.T range Alias.Max .. Max; end R;`],
  generic_formal_default: [
    `generic type T is private; with function Image (X : T) return String is <>; with function "=" (L, R : T) return Boolean is <>; with procedure Log (S : String) is null; Def : T; function Find (X : T; Y : T := Def) return String;`,
    `function Find (X : T; Y : T := Def) return String is begin Log (S => "a"); return (if X = Y then Image (X) else Image (X => Y)); end Find;`,
    `with Find; procedure M is function Image (X : Integer) return String is ("i"); function F is new Find (Integer, Def => 3); S : String := F (1) & F (X => 1, Y => 2); begin S (1) := 'a'; end M;`],
  exceptions: [
    `with Ada.Exceptions; procedure M is E1, E2 : exception; O : Ada.Exceptions.Exception_Occurrence; begin begin raise E1; exception when X : E1 | E2 => Ada.Exceptions.Save_Occurrence (O, X); raise E2 with Ada.Exceptions.Exception_Message (X); when Y : others => Ada.Exceptions.Reraise_Occurrence (Y); end; exception when others => null; end M;`],
  slices_of_calls: [
    `procedure M is type R is record S : String (1 .. 4); end record; function F return R is (S => "abcd"); function G (N : Integer) return String is ("abc"); C : Character; begin C := F.S (2); C := G (1) (2); C := G (N => 1) (1 .. 2) (1); C := String'(G (3)) (1); end M;`],
  delta_aggr: [
    `procedure M is type P is record X, Y : Integer; end record; type S is record A, B : P; end record; type T is array (1 .. 3) of P; V : S := (A | B => (X => 1, Y => 2)); W : T := (others => (1, 2)); begin V := (V with delta A => (X => 3, Y => 4), B => (V.B with delta Y => 1)); W := (W with delta 1 | 2 => (1, 1), 3 => (W (3) with delta X => 1)); end M;`],
  protected_iface_use: [
    `with Ada.Real_Time; with Ada.Interrupts.Names; package P is use Ada.Real_Time; protected Obj with Priority => 3 is procedure Tick; pragma Attach_Handler (Tick, Ada.Interrupts.Names.SIGINT); entry Wait; private Go : Boolean := False; Last : Time := Clock; end Obj; end P;`,
    `package body P is protected body Obj is procedure Tick is begin Go := True; Last := Clock; end Tick; entry Wait when Go is begin Go := False; end Wait; end Obj; end P;`],
  func_same_name: [
    `procedure M is type Shape is record Kind : Integer; end record; Shape_1 : Shape; function Kind (S : Shape) return Integer is (S.Kind); Kind_Of : constant Integer := Kind (S => Shape_1); procedure Set (Kind : Integer) is Shape : Integer := Kind; begin Shape_1.Kind := Shape; Shape_1 := (Kind => Kind); end Set; begin Set (Kind => Kind (Shape_1)); end M;`],
  enclosing_names: [
    `package P is X : Integer; procedure Go; end P;`,
    `package body P is procedure Go is X : Boolean; package P is X : Character; end P; begin X := True; Go.X := False; P.X := 'a'; Standard.P.X := 1; end Go; end P;`],
}
