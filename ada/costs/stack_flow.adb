--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Ordered_Maps;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Interfaces;

--  Follow runs the subprogram with States instead of values. For each instruction it keeps one State that holds for all
--  paths that lead there: where paths meet, the depth is the greatest, and a register is only known if all paths agree
--  (Join). An instruction whose State changed is looked at again, until nothing changes any more. This comes to an end:
--  registers only go from known to unknown and depths only grow, and a depth that grows without limit is stopped after
--  300 changes at one instruction.
--
--  Two sequences explain most of what a State holds:
--    AVR moves the stack pointer through a pair of registers.  "in r28, 0x3d" and "in r29, 0x3e" make them Low and High
--    of the present depth.  "subi r28, lo8 (N)" only sets Pending, because the carry belongs to the high byte;
--    "sbci r29, hi8 (N)" then subtracts N from both.  "out 0x3d, r28" makes that the depth.
--    Thumb-1 may return with "pop {r3}" and "bx r3".  The pop at the depth where lr was pushed (Saved) makes r3 the
--    return address (Back), so that bx is the end of a path and not a jump to an unknown place.
--    RISC-V makes large frames with "lui t0, 1" and "sub sp, sp, t0". A switch adds the scaled selector to the address of
--    a table (Near), loads a word from there (Entry_Of) and jumps to it, or to a place that far from the table; the table
--    is then read from the file.
package body Stack_Flow with SPARK_Mode => Off is

   use Program_Image, Interfaces;

   --  What is known about a register. Thumb and RISC-V registers have 32 bits, AVR registers 8.
   --  Stack: the entry value of the stack pointer plus Amount. Low, High: a byte of such a sum. After "subtract low
   --  byte", Low and High disagree until the high byte is done too; Pending is the low byte of what was added.
   --  Back: the return address. Near: the address Amount plus something unknown; on Thumb it is still in the subprogram,
   --  which begins at Amount. Only on RISC-V: Entry_Of is a word loaded from an address that is Near, plus Pending. Where Fixed is the sum of an address and an index, Pending is the
   --  address.
   type Kinds is (Unknown, Fixed, Stack, Low, High, Back, Near, Entry_Of);
   type Value is record
      Kind    : Kinds := Unknown;
      Amount  : Integer := 0;                               --  Fixed: 0 .. 255 on AVR, else bits of the word
      Pending : Integer := 0;
   end record;
   type Registers is array (0 .. 31) of Value;

   type State is record
      --  Bytes pushed since entry
      Depth : Integer := 0;

      --  Thumb: the depth at which the return address was stored, 0 if it was not
      Saved : Integer := 0;

      R     : Registers;
   end record;

   --  An instruction that was reached, with what is known before it
   type Step is record
      Address : Word;
      S       : State;
      Visits  : Natural := 0;
      Waiting : Boolean := False;                           --  it is in the queue
   end record;
   package Step_Vectors is new Ada.Containers.Vectors (Positive, Step);
   package Address_Vectors is new Ada.Containers.Vectors (Positive, Word);
   package Address_Maps is new Ada.Containers.Ordered_Maps (Word, Positive);
   package Place_Vectors is new Ada.Containers.Vectors (Positive, Positive);

   SP : constant := 13;
   LR : constant := 14;
   PC : constant := 15;

   RA : constant := 1;                                      --  the names of RISC-V's x1, x2 and x5
   Pointer : constant := 2;
   T0 : constant := 5;

   --  No stack of these processors is as large, in bytes. A sum beyond that is no place in the stack, and its negation
   --  might not even be an Integer.
   Most : constant := 2 ** 24;

   --  Words as numbers with a sign in two's complement, and arithmetic that wraps around like the processor's.
   --  Difference is not Sum (A, -B), because Integer'First has no negation.
   function To_Integer (W : Word) return Integer is (if W < 2 ** 31 then Integer (W) else -Integer (not W) - 1);
   function To_Word (I : Integer) return Word is (if I >= 0 then Word (I) else not Word (-(I + 1)));
   function Sum (A, B : Integer) return Integer is (To_Integer (To_Word (A) + To_Word (B)));
   function Difference (A, B : Integer) return Integer is (To_Integer (To_Word (A) - To_Word (B)));
   function Bits (W : Word; First, Count : Natural) return Natural
     is (Natural (Shift_Right (W, First) and (2 ** Count - 1)));

   --  Thumb's lsl, lsr and asr by a constant; for the latter two, 0 stands for 32.
   function Shifted (W : Word; Operation, By : Natural) return Word is
     (case Operation is
         when 0      => Shift_Left (W, By),
         when 1      => (if By = 0 then 0 else Shift_Right (W, By)),
         when others => Shift_Right_Arithmetic (W, (if By = 0 then 32 else By)));

   function Signed (N, Width : Natural) return Integer is (if N >= 2 ** (Width - 1) then N - 2 ** Width else N);
   function Offset (Address : Word; By : Integer) return Word is (Address + To_Word (By));

   --  Thumb: 32-bit instructions start with 11101, 11110 or 11111. AVR: call, jmp, lds and sts take two words. RISC-V:
   --  compressed ones do not end in 11.
   function Length (Address : Word) return Word is
      I : constant Word := Word (Code (Address));
   begin
      if Processor = Thumb then
         return (if I >= 16#E800# then 4 else 2);
      elsif Processor = RISC_V then
         return (if (I and 3) = 3 then 4 else 2);
      else
         return (if (I and 16#FE0C#) = 16#940C# or else (I and 16#FC0F#) = 16#9000# then 4 else 2);
      end if;
   end Length;

   function Instructions (Index : Natural) return Natural is
      P     : Subprogram renames Subprograms (Index);
      A     : Word := P.Address;
      Count : Natural := 0;
   begin
      while A < P.Address + Word (P.Size) loop
         if Is_Code (A) then
            Count := Count + 1;
            A := A + Length (A);
         else
            A := A + 2;
         end if;
      end loop;
      return Count;
   end Instructions;

   type Step_Numbers is array (Natural range <>) of Natural;

   --  As the result of a function they do not lie on the stack: a large subprogram needs many.
   function No_Steps (Last : Positive) return Step_Numbers is
   begin
      return R : constant Step_Numbers (0 .. Last) := [others => 0];
   end No_Steps;

   function Follow (Index : Natural) return Result is
      Self  : constant Subprogram := Subprograms (Index);
      Named : constant String := Ada.Strings.Unbounded.To_String (Self.Name);
      R     : Result;
      Steps : Step_Vectors.Vector;
      Queue : Place_Vectors.Vector;

      --  Where a step for an address is, by distance to the first code. Most subprograms stay in their own range.
      --  Seen has indices of Steps, 0 for none. Outside has those of the steps outside the subprogram: few,
      --  but for one that only jumps to a large one.
      Seen_First : constant Word := Self.Address;
      Seen       : Step_Numbers := No_Steps (Integer'Max (1, Self.Size / 2));

      Outside    : Address_Maps.Map;

      --  A switch: the targets of a jump through a table are the places in the subprogram that nothing else reaches.
      Switched : Boolean := False;

      --  RISC-V: jumps whose target is not known so far. What is known about one can change until all paths to it were
      --  followed; so they are looked at again at the end (Final), and only then taken for calls to an unknown place.
      Unsure : Place_Vectors.Vector;
      Final  : Boolean := False;

      Addresses : Address_Vectors.Vector;                   --  see Collect_Addresses
      Collected : Boolean := False;

      At_Switch : State;

      function Inside (Address : Word) return Boolean
        is (Address >= Self.Address and then Address < Self.Address + Word (Self.Size));

      function Place_Of (Address : Word) return Natural is
      begin
         if Inside (Address) then
            return Seen (Integer (Address - Seen_First) / 2);
         end if;
         return (if Outside.Contains (Address) then Outside (Address) else 0);
      end Place_Of;

      procedure Note_Depth (Address : Word; Depth : Integer) is
      begin
         R.Followed := Natural'Max (R.Followed, Integer'Max (0, Depth));
         if Inside (Address) then
            R.Frame := Natural'Max (R.Frame, Integer'Max (0, Depth));
         end if;
      end Note_Depth;

      --  RISC-V: Near the table, for an address in it. Thumb: Near the subprogram, for an address in it: the division
      --  of the runtime works out where to jump into its own steps. Else unknown, as always on AVR.
      function Table_Of (V : Value) return Value is
        (if V.Kind = Near then V
         elsif Processor = Thumb
         then (if V.Kind = Fixed and then Inside (To_Word (V.Amount)) then (Near, To_Integer (Self.Address), 0)
               else (others => <>))
         elsif V.Kind = Fixed and then V.Pending /= 0 then (Near, V.Pending, 0) else (others => <>));

      --  What holds on both paths. Two selectors, known or not, still select from the same table.
      procedure Join (Into : in out State; From : State) is
      begin
         Into.Depth := Integer'Max (Into.Depth, From.Depth);
         if Into.Saved /= From.Saved then
            Into.Saved := 0;
         end if;
         for I in Into.R'Range loop
            if Into.R (I) /= From.R (I) then
               if Table_Of (Into.R (I)) = Table_Of (From.R (I)) then
                  Into.R (I) := Table_Of (Into.R (I));
               else
                  Into.R (I) := (others => <>);
               end if;
            end if;
         end loop;
      end Join;

      Here : Word := 0;                                     --  the instruction being looked at

      --  An instruction is looked at again when more is known about the paths to it; its call is noted once.
      procedure Add_Call (Target : Word; Known : Boolean; Depth : Integer; Jump : Boolean := False) is
         D : constant Natural := Integer'Max (0, Depth);
      begin
         for C of R.Calls loop
            if C.From = Here and then C.Target = Target and then C.Known = Known then
               C.Depth := Natural'Max (C.Depth, D);
               return;
            end if;
         end loop;
         R.Calls.Append (Call'(From => Here, Target => Target, Known => Known, Depth => D, Jump => Jump));
      end Add_Call;

      procedure Note_Dynamic is
      begin
         if Inside (Here) then
            R.Dynamic := True;
         else
            R.Dynamic_Later := True;
         end if;
      end Note_Dynamic;

      --  The instruction at Address may be next, with S before it.
      procedure Go (Address : Word; S : State) is
         P : Natural;
      begin
         if not Is_Code (Address) then
            return;                                         --  after a call that does not return
         end if;
         P := Place_Of (Address);
         if P = 0 then
            Steps.Append (Step'(Address, S, 1, True));
            P := Steps.Last_Index;
            Queue.Append (P);
            if Inside (Address) then
               Seen (Integer (Address - Seen_First) / 2) := P;
            else
               Outside.Insert (Address, P);
            end if;
         else
            declare
               Now : State := Steps (P).S;
            begin
               Join (Now, S);
               if Now /= Steps (P).S then
                  Steps (P).S := Now;
                  Steps (P).Visits := Steps (P).Visits + 1;
                  if Steps (P).Visits > 300 then            --  a loop that pushes more each time round
                     Note_Dynamic;
                  elsif not Steps (P).Waiting then
                     Steps (P).Waiting := True;
                     Queue.Append (P);
                  end if;
               end if;
            end;
         end if;
      end Go;

      --  Follows a jump. One to the start of another subprogram is noted as a call too, for the path that is shown.
      --  Code that is not in the file, such as the ROM of the chip, is an unknown place.
      procedure Jump (Target : Word; S : State) is
      begin
         if not Is_Code (Target) then
            Add_Call (0, False, S.Depth);
            return;
         end if;
         if not Inside (Target) and then Starting (Target) /= None then
            Add_Call (Target, True, S.Depth, Jump => True);
         end if;
         Go (Target, S);
      end Jump;

      --  A jump through a table was found; its targets are looked for at the end of Follow.
      procedure Switch (S : State) is
      begin
         if Switched then
            Join (At_Switch, S);
         else
            At_Switch := S;
            Switched := True;
         end if;
      end Switch;

      --  If the last instruction of a subprogram is a call, it does not return. This also holds in those that Self
      --  jumps to. Subprograms without a size may run into the next one.
      procedure After_Call (Address, Next : Word; S : State) is
         H : constant Integer := (if Inside (Address) then None else Holder (Address));
         Last : constant Boolean := (if Inside (Address) then Self.Sized and then not Inside (Next)
                                     else H /= None and then Subprograms (H).Sized
                                       and then Next = Subprograms (H).Address + Word (Subprograms (H).Size));
      begin
         if not Last then
            Go (Next, S);
         end if;
      end After_Call;

      --  Thumb --------------------------------------------------------------------------------------------------------

      --  The effect of the instruction at A. The first case is over the top five bits of its first halfword.
      procedure Thumb_Step (A : Word; Before : State) is
         I    : constant Word := Word (Code (A));
         S    : State := Before;
         Next : constant Word := A + Length (A);

         function Get (N : Natural) return Value is
           (if N = SP then (Stack, -S.Depth, 0) elsif N = PC then (Fixed, To_Integer (A + 4), 0) else S.R (N));

         procedure Set (N : Natural; V : Value) is
         begin
            if N /= SP then
               S.R (N) := V;
            elsif V.Kind = Stack and then V.Amount in -Most .. Most then
               S.Depth := -V.Amount;
               Note_Depth (A, S.Depth);
            else
               Note_Dynamic;                           --  and the depth stays what is known for certain
            end if;
         end Set;

         function Plus (X, Y : Value) return Value is
           (if X.Kind in Fixed | Stack and then Y.Kind = Fixed then (X.Kind, Sum (X.Amount, Y.Amount), 0)
            elsif X.Kind = Fixed and then Y.Kind = Stack then (Stack, Sum (X.Amount, Y.Amount), 0)
            elsif X.Kind = Near and then Y.Kind = Fixed then X else (others => <>));
         function Minus (X, Y : Value) return Value is
           (if X.Kind in Fixed | Stack and then Y.Kind = Fixed then (X.Kind, Difference (X.Amount, Y.Amount), 0)
            elsif X.Kind = Near and then Y.Kind = Fixed then X else (others => <>));
         function Number (N : Integer) return Value is ((Fixed, N, 0));

         procedure Forget (First, Last : Natural) is
         begin
            for N in First .. Last loop
               S.R (N) := (others => <>);
            end loop;
         end Forget;

         --  What a call may change by the calling convention: r0 to r3, r12 and lr
         procedure Called is
         begin
            Forget (0, 3);
            Forget (12, 12);
            Forget (LR, LR);
         end Called;

         --  bx, or a write to the program counter
         procedure Leave (V : Value; Table : Boolean) is
         begin
            case V.Kind is
               when Back   => null;
               when Fixed  => Jump (To_Word (V.Amount) and not 1, S);
               when Near   => Switch (S);
               when others =>
                  if Table then
                     Switch (S);
                  else
                     Add_Call (0, False, S.Depth);
                  end if;
            end case;
         end Leave;

         Rd : constant Natural := Bits (I, 0, 3);
         Rs : constant Natural := Bits (I, 3, 3);
      begin
         Note_Depth (A, S.Depth);
         case Bits (I, 11, 5) is
            when 0 | 1 | 2 =>                               --  shift by a constant
               S.R (Rd) := (if S.R (Rs).Kind = Fixed
                            then Number (To_Integer
                              (Shifted (To_Word (S.R (Rs).Amount), Bits (I, 11, 2), Bits (I, 6, 5))))
                            elsif Bits (I, 6, 10) = 0 then S.R (Rs) else (others => <>));      --  shift by 0 is a move
            when 3 =>                                       --  add, sub: register or 3-bit constant
               declare
                  Y : constant Value := (if Bits (I, 10, 1) = 1 then Number (Bits (I, 6, 3)) else S.R (Bits (I, 6, 3)));
               begin
                  S.R (Rd) := (if Bits (I, 9, 1) = 0 then Plus (S.R (Rs), Y) else Minus (S.R (Rs), Y));
               end;
            when 4 => S.R (Bits (I, 8, 3)) := Number (Bits (I, 0, 8));
            when 5 => null;                                 --  cmp
            when 6 => S.R (Bits (I, 8, 3)) := Plus (S.R (Bits (I, 8, 3)), Number (Bits (I, 0, 8)));
            when 7 => S.R (Bits (I, 8, 3)) := Minus (S.R (Bits (I, 8, 3)), Number (Bits (I, 0, 8)));
            when 8 =>
               if Bits (I, 10, 1) = 0 then                  --  data processing
                  case Bits (I, 6, 4) is
                     when 8 | 10 | 11 => null;              --  tst, cmp, cmn
                     when 9      =>                         --  neg
                       S.R (Rd) := (if S.R (Rs).Kind = Fixed then Number (Difference (0, S.R (Rs).Amount))
                                    else (others => <>));
                     when 15     =>
                       S.R (Rd) := (if S.R (Rs).Kind = Fixed then Number (To_Integer (not To_Word (S.R (Rs).Amount)))
                                    else (others => <>));
                     when others => S.R (Rd) := (others => <>);
                  end case;
               else
                  declare
                     D : constant Natural := Rd + 8 * Bits (I, 7, 1);
                     M : constant Natural := Bits (I, 3, 4);
                  begin
                     case Bits (I, 8, 2) is
                        when 0 =>
                           if D = PC then
                              Leave (Plus (Get (PC), Get (M)), Table => True);
                              return;
                           end if;
                           Set (D, Plus (Get (D), Get (M)));
                        when 1 => null;                     --  cmp
                        when 2 =>
                           if D = PC then
                              Leave (Get (M), Table => M /= LR);
                              return;
                           end if;
                           Set (D, Get (M));
                        when others =>
                           if Bits (I, 7, 1) = 0 then       --  bx
                              if M /= LR then
                                 Leave (Get (M), Table => False);
                              end if;
                              return;
                           end if;
                           Add_Call (To_Word (Get (M).Amount) and not 1, Get (M).Kind = Fixed
                                     and then Is_Code (To_Word (Get (M).Amount) and not 1), S.Depth);
                           Called;
                           After_Call (A, Next, S);
                           return;
                     end case;
                  end;
               end if;
            when 9 =>                                       --  ldr from next to the code
               declare
                  V : Word;
               begin
                  S.R (Bits (I, 8, 3)) := (if Constant_At (((A + 4) and not 3) + 4 * Word (Bits (I, 0, 8)), V)
                                           then Number (To_Integer (V)) else (others => <>));
               end;
            when 10 | 11 =>                                 --  load and store with a register offset
               if Bits (I, 9, 3) in 3 .. 7 then
                  S.R (Rd) := (others => <>);
               end if;
            when 13 | 15 | 17 => S.R (Rd) := (others => <>);                   --  loads
            when 19 => S.R (Bits (I, 8, 3)) := (others => <>);
            when 12 | 14 | 16 | 18 => null;                                    --  stores
            when 20 => S.R (Bits (I, 8, 3)) := Number (To_Integer (((A + 4) and not 3) + 4 * Word (Bits (I, 0, 8))));
            when 21 => S.R (Bits (I, 8, 3)) := Plus (Get (SP), Number (4 * Bits (I, 0, 8)));
            when 22 | 23 =>
               if Bits (I, 8, 4) = 0 then
                  Set (SP, (Stack, -S.Depth + (if Bits (I, 7, 1) = 0 then 4 else -4) * Bits (I, 0, 7), 0));
               elsif Bits (I, 9, 3) = 2 then                --  push; the return address is at the top
                  if Bits (I, 8, 1) = 1 and then S.R (LR).Kind = Back then
                     S.Saved := S.Depth + 4;
                  end if;
                  for N in 0 .. 8 loop
                     S.Depth := S.Depth + 4 * Bits (I, N, 1);
                  end loop;
                  Note_Depth (A, S.Depth);
               elsif Bits (I, 9, 3) = 6 then                --  pop
                  for N in 0 .. 7 loop
                     if Bits (I, N, 1) = 1 then
                        S.R (N) := (if S.Saved > 0 and then S.Depth = S.Saved then (Back, 0, 0) else (others => <>));
                        S.Depth := S.Depth - 4;
                     end if;
                  end loop;
                  if S.Depth < S.Saved then
                     S.Saved := 0;
                  end if;
                  if Bits (I, 8, 1) = 1 then
                     return;
                  end if;
               elsif Bits (I, 8, 4) in 2 | 10 then          --  sign and zero extension, byte order
                  S.R (Rd) := (others => <>);
               end if;                                      --  else cps, bkpt, hints

            --  stm writes its address back
            when 24 => S.R (Bits (I, 8, 3)) := Plus (S.R (Bits (I, 8, 3)), (others => <>));
            when 25 =>
               for N in 0 .. 7 loop
                  if Bits (I, N, 1) = 1 then
                     S.R (N) := (others => <>);
                  end if;
               end loop;
               S.R (Bits (I, 8, 3)) := (others => <>);
            when 26 | 27 =>
               if Bits (I, 8, 4) = 14 then
                  return;                                   --  udf
               elsif Bits (I, 8, 4) /= 15 then              --  svc goes on
                  Jump (Offset (A + 4, 2 * Signed (Bits (I, 0, 8), 8)), S);
               end if;
            when 28 =>
               Jump (Offset (A + 4, 2 * Signed (Bits (I, 0, 11), 11)), S);
               return;
            when 30 =>
               declare
                  J    : constant Word := Word (Code (A + 2));
                  Sign : constant Natural := Bits (I, 10, 1);
                  T    : Word;
               begin
                  if Bits (J, 14, 2) = 3 and then Bits (J, 12, 1) = 1 then     --  bl
                     T := Shift_Left (Word (Bits (I, 0, 10)), 12) or Shift_Left (Word (Bits (J, 0, 11)), 1)
                       or Shift_Left (Word (1 - (Bits (J, 13, 1) + Sign) mod 2), 23)
                         or Shift_Left (Word (1 - (Bits (J, 11, 1) + Sign) mod 2), 22);
                     T := A + 4 + T - (if Sign = 1 then 2 ** 24 else 0);
                     if Inside (T) and then T /= Self.Address then             --  a far jump
                        S.R (LR) := (others => <>);
                        Go (T, S);
                        return;
                     end if;
                     Add_Call (T, Is_Code (T), S.Depth);
                     Called;
                     if Starting (T) /= None
                       and then Ada.Strings.Unbounded.Index (Subprograms (Starting (T)).Name, "__gnu_thumb1_case") = 1
                     then
                        Switch (S);                         --  a table follows, not code
                        return;
                     end if;
                     After_Call (A, Next, S);
                     return;
                  elsif Bits (I, 5, 6) = 2#011111# then     --  mrs
                     S.R (Bits (J, 8, 4)) := (others => <>);
                  elsif Bits (I, 5, 6) = 2#011100# and then Bits (J, 0, 8) in 0 .. 9 and then Bits (J, 3, 5) = 1 then
                     R.Replaced := True;                    --  msr to msp or psp
                  end if;
               end;
            when others => null;
         end case;
         Go (Next, S);
      end Thumb_Step;

      --  AVR ----------------------------------------------------------------------------------------------------------

      --  The effect of the instruction at A. The first case is over the top four bits of its first word.
      procedure AVR_Step (A : Word; Before : State) is
         I    : constant Word := Word (Code (A));
         S    : State := Before;
         Next : constant Word := A + Length (A);
         D    : constant Natural := Bits (I, 4, 5);         --  destination of most instructions
         M    : constant Natural := Bits (I, 0, 4) + 16 * Bits (I, 9, 1);
         H    : constant Natural := 16 + Bits (I, 4, 4);    --  destination of those with a constant
         K    : constant Natural := Bits (I, 0, 4) + 16 * Bits (I, 8, 4);

         procedure Forget (N : Natural) is
         begin
            S.R (N) := (others => <>);
         end Forget;

         --  Over the next instruction, or not
         procedure Skip is
         begin
            Go (Next, S);
            Go (Next + Length (Next), S);
         end Skip;

         --  Add_Low and Add_High: add a constant to the low byte, then to the high byte with the carry of the first
         procedure Add_Low (N, By : Natural) is
            V : constant Value := S.R (N);
         begin
            S.R (N) := (case V.Kind is
                           when Fixed  => (Fixed, (V.Amount + By) mod 256, 0),
                           when Low    => (Low, V.Amount, By mod 256),
                           when others => (others => <>));
         end Add_Low;
         procedure Add_High (N, By : Natural; Subtracted : Boolean) is
            V : constant Value := S.R (N);
            L : constant Value := (if N > 0 then S.R (N - 1) else (others => <>));
         begin
            if V.Kind = High and then L.Kind = Low and then L.Amount = V.Amount then
               declare
                  --  Subtracted: L.Pending is minus the low byte, By is minus the high byte
                  Total : constant Integer :=
                    (if Subtracted then -Signed (256 * ((-By) mod 256) + (-L.Pending) mod 256, 16)
                     else Signed (256 * (By mod 256) + L.Pending, 16));
               begin
                  S.R (N) := (High, V.Amount + Total, 0);
                  S.R (N - 1) := (Low, V.Amount + Total, 0);
               end;
            else
               Forget (N);
            end if;
         end Add_High;

         procedure Add_Word (N, By : Integer) is
         begin
            if S.R (N).Kind = Low and then S.R (N + 1).Kind = High and then S.R (N).Pending = 0 then
               S.R (N).Amount := S.R (N).Amount + By;
               S.R (N + 1).Amount := S.R (N + 1).Amount + By;
            else
               Forget (N);
               Forget (N + 1);
            end if;
         end Add_Word;

         --  What a call may change by the calling convention: r18 to r27, r30, r31 and r0. r1 is 0 after it.
         procedure Called is
         begin
            for N in 18 .. 27 loop
               Forget (N);
            end loop;
            Forget (0);
            Forget (30);
            Forget (31);
            S.R (1) := (Fixed, 0, 0);
         end Called;

         procedure To_Call (Target : Word; Known : Boolean) is
         begin
            --  the return address counts as the callee's
            R.Followed := Natural'Max (R.Followed, Integer'Max (0, S.Depth + 2));
            Add_Call (Target, Known, S.Depth + 2);
            Called;
            After_Call (A, Next, S);
         end To_Call;

         --  Registers 30 and 31, which hold the target of icall and ijmp, in words
         function Z_Known return Boolean is (S.R (30).Kind = Fixed and then S.R (31).Kind = Fixed);
         function Z return Word is (2 * Word (S.R (30).Amount + 256 * S.R (31).Amount));

         function From (Address : Word) return String is
            P : constant Integer := Holder (Address);
         begin
            return (if P = None then "" else Ada.Strings.Unbounded.To_String (Subprograms (P).Name));
         end From;

         T : Word;
      begin
         Note_Depth (A, S.Depth);
         case Bits (I, 12, 4) is
            when 0 =>
               case Bits (I, 10, 2) is
                  when 0 =>
                     if Bits (I, 8, 2) = 1 then             --  movw
                        S.R (2 * Bits (I, 4, 4)) := S.R (2 * Bits (I, 0, 4));
                        S.R (2 * Bits (I, 4, 4) + 1) := S.R (2 * Bits (I, 0, 4) + 1);
                     elsif Bits (I, 8, 2) > 1 then          --  multiplications
                        Forget (0);
                        Forget (1);
                     end if;
                  when 1 => null;                           --  cpc
                  when 2 =>                                 --  sbc
                     if S.R (M).Kind = Fixed then
                        Add_High (D, (-S.R (M).Amount) mod 256, True);
                     else
                        Forget (D);
                     end if;
                  when others =>                            --  add
                     if S.R (M).Kind = Fixed then
                        Add_Low (D, S.R (M).Amount);
                     else
                        Forget (D);
                     end if;
               end case;
            when 1 =>
               case Bits (I, 10, 2) is
                  when 0 =>
                     Skip;                                  --  cpse
                     return;
                  when 1 => null;                           --  cp
                  when 2 =>                                 --  sub
                     if S.R (M).Kind = Fixed then
                        Add_Low (D, (-S.R (M).Amount) mod 256);
                     else
                        Forget (D);
                     end if;
                  when others =>                            --  adc
                     if S.R (M).Kind = Fixed then
                        Add_High (D, S.R (M).Amount, False);
                     else
                        Forget (D);
                     end if;
               end case;
            when 2 =>
               if Bits (I, 10, 2) = 3 then
                  S.R (D) := S.R (M);                       --  mov
               elsif Bits (I, 10, 2) = 1 and then D = M then
                  S.R (D) := (Fixed, 0, 0);                 --  eor of a register with itself
               else
                  Forget (D);
               end if;
            when 3 => null;                                 --  cpi
            when 4 => Add_High (H, (-K) mod 256, True);     --  sbci
            when 5 => Add_Low (H, (-K) mod 256);            --  subi
            when 6 | 7 => Forget (H);
            when 14 => S.R (H) := (Fixed, K, 0);            --  ldi
            when 8 | 10 =>                                  --  ldd, std
               if Bits (I, 9, 1) = 0 then
                  Forget (D);
               end if;
            when 9 =>
               case Bits (I, 8, 4) is
                  when 0 .. 3 =>
                     declare
                        Mode : constant Natural := Bits (I, 0, 4);
                     begin
                        if Bits (I, 9, 1) = 0 then
                           if Mode = 15 then
                              S.Depth := S.Depth - 1;       --  pop
                           end if;
                           Forget (D);
                        elsif Mode = 15 then
                           S.Depth := S.Depth + 1;          --  push
                           Note_Depth (A, S.Depth);
                        end if;
                        if Mode in 1 | 2 | 5 | 7 then       --  through Z, which moves; also lpm
                           Forget (30);
                           Forget (31);
                        elsif Mode in 9 | 10 then
                           Forget (28);
                           Forget (29);
                        elsif Mode in 13 | 14 then
                           Forget (26);
                           Forget (27);
                        end if;
                     end;
                  when 4 | 5 =>
                     case Bits (I, 0, 4) is
                        when 12 | 13 =>                     --  jmp
                           Jump (2 * (Word (Code (A + 2)) + 65536 * Word (Bits (I, 0, 1) + 2 * Bits (I, 4, 5))), S);
                           return;
                        when 14 | 15 =>                     --  call
                           To_Call (2 * (Word (Code (A + 2)) + 65536 * Word (Bits (I, 0, 1) + 2 * Bits (I, 4, 5))),
                                    True);
                           return;
                        when 8 =>
                           if I = 16#9508# or else I = 16#9518# then
                              return;                       --  ret, reti
                           elsif I = 16#95C8# then
                              Forget (0);
                           end if;
                        when 9 =>
                           if I = 16#9509# then             --  icall
                              T := (if Z_Known then Z else 0);
                              To_Call (T, Z_Known and then Is_Code (T));
                              return;
                           elsif I = 16#9409# then          --  ijmp
                              if Z_Known then
                                 Jump (Z, S);
                              elsif Ada.Strings.Fixed.Index (From (A), "__tablejump") = 1 then
                                 Switch (S);
                              else
                                 Add_Call (0, False, S.Depth);
                              end if;
                              return;
                           end if;
                        when 11 => null;                    --  des
                        when others => Forget (D);
                     end case;
                  when 6 => Add_Word (24 + 2 * Bits (I, 4, 2), Bits (I, 0, 4) + 16 * Bits (I, 6, 2));
                  when 7 => Add_Word (24 + 2 * Bits (I, 4, 2), -(Bits (I, 0, 4) + 16 * Bits (I, 6, 2)));
                  when 9 | 11 =>                            --  sbic, sbis
                     Skip;
                     return;
                  when 8 | 10 => null;
                  when others =>                            --  mul
                     Forget (0);
                     Forget (1);
               end case;
            when 11 =>
               declare
                  Port : constant Natural := Bits (I, 0, 4) + 16 * Bits (I, 9, 2);
               begin
                  if Bits (I, 11, 1) = 0 then
                     S.R (D) := (case Port is when 16#3D# => (Low, -S.Depth, 0), when 16#3E# => (High, -S.Depth, 0),
                                 when others => (others => <>));
                  elsif Port = 16#3D# then
                     --  the low byte decides; the high byte is written next to it
                     if S.R (D).Kind = Low and then S.R (D).Pending = 0 then
                        S.Depth := -S.R (D).Amount;
                        Note_Depth (A, S.Depth);
                     elsif S.R (D).Kind = Fixed then
                        R.Replaced := True;                 --  the start of the program
                     else
                        Note_Dynamic;
                     end if;
                  end if;
               end;
            when 12 =>
               Jump (Offset (Next, 2 * Signed (Bits (I, 0, 12), 12)), S);
               return;
            when 13 =>
               T := Offset (Next, 2 * Signed (Bits (I, 0, 12), 12));
               if T = Next then                             --  makes room of two bytes
                  S.Depth := S.Depth + 2;
                  Note_Depth (A, S.Depth);
               else
                  To_Call (T, True);
                  return;
               end if;
            when others =>
               if Bits (I, 11, 1) = 0 then                  --  conditional jumps
                  Jump (Offset (Next, 2 * Signed (Bits (I, 3, 7), 7)), S);
               elsif Bits (I, 9, 3) = 4 then
                  Forget (D);                               --  bld
               elsif Bits (I, 9, 3) >= 6 then               --  sbrc, sbrs
                  Skip;
                  return;
               end if;
         end case;
         Go (Next, S);
      end AVR_Step;

      --  RISC-V -------------------------------------------------------------------------------------------------------

      --  The addresses the subprogram makes with "auipc r" and "addi r, r", one after the other
      procedure Collect_Addresses is
         A    : Word := Self.Address;
         I, J : Word;
         function Whole (At_Address : Word) return Word is
           (Word (Code (At_Address)) or Shift_Left (Word (Code (At_Address + 2)), 16));
      begin
         while A + 8 <= Self.Address + Word (Self.Size) loop
            if Length (A) = 4 and then Length (A + 4) = 4 then
               I := Whole (A);
               J := Whole (A + 4);
               if Bits (I, 0, 7) = 2#0010111# and then Bits (J, 0, 7) = 2#0010011# and then Bits (J, 12, 3) = 0
                 and then Bits (I, 7, 5) = Bits (J, 7, 5) and then Bits (I, 7, 5) = Bits (J, 15, 5) then
                  Addresses.Append (Offset (A + (I and 16#FFFF_F000#), Signed (Bits (J, 20, 12), 12)));
               end if;
            end if;
            A := A + Length (A);
         end loop;
         Collected := True;
      end Collect_Addresses;

      --  The effect of the instruction at A: RV32I with M, C and Zicsr. Compressed instructions are short forms of the
      --  others and use the same procedures below. All others make the figures a lower bound.
      procedure RISC_V_Step (A : Word; Before : State) is
         Next : constant Word := A + Length (A);
         I    : constant Word := Word (Code (A)) or (if Next = A + 4 then Shift_Left (Word (Code (A + 2)), 16) else 0);
         S    : State := Before;

         function Number (N : Integer) return Value is ((Fixed, N, 0));
         function Get (N : Natural) return Value is
           (if N = 0 then Number (0) elsif N = Pointer and then S.R (N).Kind /= Fixed then (Stack, -S.Depth, 0)
            else S.R (N));

         procedure Set (N : Natural; V : Value) is
         begin
            if N = Pointer then
               if V.Kind = Stack and then V.Amount in -Most .. Most then
                  S.Depth := -V.Amount;
                  Note_Depth (A, S.Depth);
               elsif V.Kind = Fixed then                    --  the start of the program: another stack, still empty
                  R.Replaced := True;
                  S.Depth := 0;
                  --  "auipc sp" is only the first half of the address; "addi sp, sp" follows.
                  S.R (N) := (if S.R (N).Kind = Unknown and then Bits (I, 0, 7) in 2#0010111# | 2#0110111# then V
                              else (others => <>));
               else
                  Note_Dynamic;                             --  and the depth stays what is known for certain
               end if;
            elsif N /= 0 then
               S.R (N) := V;
            end if;
         end Set;

         --  Operations of the processor, by their number in the instruction (funct3)
         Plus : constant := 0;
         Conjunction : constant := 7;

         function Added (X, Y : Value) return Value is
           (if Y = Number (0) then X                        --  also how registers are copied
            elsif X = Number (0) then Y
            elsif X.Kind in Fixed | Stack | Near and then Y.Kind = Fixed then (X.Kind, Sum (X.Amount, Y.Amount), 0)
            elsif X.Kind = Fixed and then Y.Kind in Stack | Near then (Y.Kind, Sum (X.Amount, Y.Amount), 0)
            elsif X.Kind = Entry_Of and then Y.Kind = Fixed then (Entry_Of, X.Amount, Sum (X.Pending, Y.Amount))
            elsif X.Kind = Fixed and then Y.Kind = Entry_Of then (Entry_Of, Y.Amount, Sum (Y.Pending, X.Amount))
            elsif X.Kind = Fixed and then Y.Kind = Unknown then (Near, X.Amount, 0)
            elsif X.Kind = Unknown and then Y.Kind = Fixed then (Near, Y.Amount, 0)
            else (others => <>));

         --  The sum of two registers. If both are known, the larger number is taken for an address, the
         --  other for an index, which may be negative.
         function Added_Registers (N, M : Natural) return Value is
            X : constant Value := Get (N);
            Y : constant Value := Get (M);
         begin
            return V : Value := Added (X, Y) do
               if N /= 0 and then M /= 0 and then X.Kind = Fixed and then Y.Kind = Fixed then
                  V.Pending := Integer'Max (X.Amount, Y.Amount);
               end if;
            end return;
         end Added_Registers;

         --  A place in the stack, rounded down to a multiple of To. On entry the stack pointer is a multiple of 16. How
         --  it stands to larger powers of two depends on the callers; the deepest of these places counts.
         function Aligned (V : Value; To : Positive) return Value is
           (if V.Amount not in -Most .. Most then (others => <>)
            elsif To <= 16 then (Stack, V.Amount - V.Amount mod To, 0)
            else (Stack, V.Amount - V.Amount mod 16 - (To - 16), 0));
         function Masked (X, Mask : Value) return Value is
           (if X.Kind = Stack and then Mask.Kind = Fixed and then Mask.Amount in -4096 .. -1
              and then (To_Word (-Mask.Amount) and To_Word (-Mask.Amount - 1)) = 0
            then Aligned (X, -Mask.Amount) else (others => <>));

         --  Other: subtract instead of add, or shift with the sign
         function Result_Of (Operation : Natural; Other : Boolean; X, Y : Value) return Value is
         begin
            if Operation = Plus then
               if not Other then
                  return Added (X, Y);
               elsif Y.Kind = Fixed then
                  return Added (X, Number (Difference (0, Y.Amount)));
               end if;
            elsif X.Kind = Fixed and then Y.Kind = Fixed then
               declare
                  P  : constant Word := To_Word (X.Amount);
                  Q  : constant Word := To_Word (Y.Amount);
                  By : constant Natural := Natural (Q and 31);
               begin
                  return Number (To_Integer (case Operation is
                     when 1      => Shift_Left (P, By),
                     when 2      => (if X.Amount < Y.Amount then 1 else 0),
                     when 3      => (if P < Q then 1 else 0),
                     when 4      => P xor Q,
                     when 5      => (if Other then Shift_Right_Arithmetic (P, By) else Shift_Right (P, By)),
                     when 6      => P or Q,
                     when others => P and Q));
               end;
            elsif Operation = Conjunction then
               return (if X.Kind = Stack then Masked (X, Y) else Masked (Y, X));
            end if;
            return (others => <>);
         end Result_Of;

         procedure Load (Rd, Base, Displacement : Integer) is
            V : constant Value := Table_Of (Get (Base));
         begin
            --  The kernel's change of tasks: a task saves its stack pointer here and has it again when it goes on. So this
            --  takes nothing on its stack.
            if Rd = Pointer and then Named = "__gnat_context_switch" then
               return;
            end if;
            Set (Rd, (if V.Kind = Near then (Entry_Of, Sum (V.Amount, Displacement), 0) else (others => <>)));
         end Load;

         procedure Stranger is
         begin
            R.Strange := True;
         end Stranger;

         --  On to the next instruction. If data stands there, somebody wrote an instruction as a number.
         procedure Go_On is
         begin
            if not Is_Code (Next) then
               Stranger;
            end if;
            Go (Next, S);
         end Go_On;

         --  What a call may change by the calling convention: ra, t0 to t6, a0 to a7. A return address in one of the
         --  others than ra stays: code that uses it after a call knows that the callee leaves it alone, as libgcc's
         --  division does.
         procedure Called is
         begin
            S.R (RA) := (others => <>);
            for N in 5 .. 31 loop
               if N not in 8 .. 9 | 18 .. 27 and then S.R (N).Kind /= Back then
                  S.R (N) := (others => <>);
               end if;
            end loop;
         end Called;

         --  Jumps to a place that is not known
         procedure Give_Up is
         begin
            if Final then
               Add_Call (0, False, S.Depth);
               Switch (S);                                  --  it may be a table that was not recognised
            elsif not Unsure.Contains (Place_Of (A)) then
               Unsure.Append (Place_Of (A));
            end if;
         end Give_Up;

         --  A jump through a table: its words from Base on plus Distance, as far as that gives places in this
         --  subprogram. LLVM's tables hold addresses. There, too many of them do no harm: they are targets of the
         --  subprogram's next table. GCC's hold distances from the table, so the next table, with other distances, has
         --  to be the end.
         procedure Through_Table (Base, Distance : Word) is
            At_Entry : Word := Base;
            Target   : Word;
            Found    : Boolean := False;
         begin
            if Distance /= 0 and then not Collected then
               Collect_Addresses;
            end if;
            while Word_At (At_Entry, Target) and then Inside (Target + Distance)
              and then Target + Distance /= Self.Address and then Is_Code (Target + Distance)
              and then (Distance = 0 or else not Found or else not Addresses.Contains (At_Entry)) loop
               Go (Target + Distance, S);
               Found := True;
               At_Entry := At_Entry + 4;
            end loop;
            if not Found then
               Give_Up;
            end if;
         end Through_Table;

         --  A jump to To that leaves the address of the next instruction in register Link. x0 as Link: nothing comes
         --  back. t0 is used for helpers that make or remove the caller's frame, so these are followed like jumps.
         procedure Leave (Link : Natural; To : Value) is
            Target : constant Word := (if To.Kind = Fixed then To_Word (To.Amount) and not 1 else 0);
         begin
            if Link = 0 then
               case To.Kind is
                  when Back     => null;
                  when Fixed    => Jump (Target, S);
                  when Entry_Of => Through_Table (To_Word (To.Amount), To_Word (To.Pending));
                  when others   => Give_Up;
               end case;
            elsif Link /= RA and then To.Kind = Fixed and then Is_Code (Target) then
               Set (Link, Number (To_Integer (Next)));
               Jump (Target, S);
            else
               Add_Call (Target, To.Kind = Fixed and then Is_Code (Target), S.Depth);
               Called;
               After_Call (A, Next, S);
            end if;
         end Leave;

         --  jalr. "jr ra" is a return, wherever ra was loaded from.
         procedure Leave_By (Link, Base : Natural; Displacement : Integer) is
         begin
            if Link /= 0 or else Base /= RA or else S.R (RA).Kind = Fixed then
               Leave (Link, Added (Get (Base), Number (Displacement)));
            end if;
         end Leave_By;

         procedure Branch (By : Integer) is
         begin
            Jump (Offset (A, By), S);
            Go_On;
         end Branch;

         function Bit (N : Natural) return Natural is (Bits (I, N, 1));

         --  Instructions of two bytes: the last two bits and the first three say which. Short is one of the registers
         --  x8 to x15, for which there are three bits.
         procedure Compressed is
            function Short (First : Natural) return Natural is (8 + Bits (I, First, 3));
            Rd    : constant Natural := Bits (I, 7, 5);
            Rs    : constant Natural := Bits (I, 2, 5);
            Small : constant Integer := Signed (32 * Bit (12) + Rs, 6);
            Wide  : constant Boolean := Bit (12) = 1;
         begin
            case 8 * Bits (I, 0, 2) + Bits (I, 13, 3) is
               when 0 =>                                    --  addi4spn
                  if Bits (I, 5, 8) = 0 then
                     return;                                --  defined to be illegal: stops the program
                  end if;
                  Set (Short (2), Added (Get (Pointer), Number (16 * Bits (I, 11, 2) + 64 * Bits (I, 7, 4) + 4 * Bit (6)
                                                                + 8 * Bit (5))));
               when 2 => Load (Short (2), Short (7), 8 * Bits (I, 10, 3) + 4 * Bit (6) + 64 * Bit (5));
               when 6 | 16 + 6 => null;                     --  sw, swsp
               when 8 => Set (Rd, Added (Get (Rd), Number (Small)));
               when 8 + 1 | 8 + 5 =>                        --  jal, j
                  Leave ((if Bits (I, 13, 3) = 1 then RA else 0), Number (To_Integer (Offset (A,
                    Signed (2048 * Bit (12) + 16 * Bit (11) + 256 * Bits (I, 9, 2) + 1024 * Bit (8) + 64 * Bit (7)
                            + 128 * Bit (6) + 2 * Bits (I, 3, 3) + 32 * Bit (2), 12)))));
                  return;
               when 8 + 2 => Set (Rd, Number (Small));      --  li
               when 8 + 3 =>
                  if Small = 0 then
                     Stranger;
                  elsif Rd = Pointer then                   --  addi16sp
                     Set (Pointer, Added (Get (Pointer), Number
                          (Signed (512 * Bit (12) + 16 * Bit (6) + 64 * Bit (5) + 128 * Bits (I, 3, 2) + 32 * Bit (2), 10))));
                  else
                     Set (Rd, Number (4096 * Small));       --  lui
                  end if;
               when 8 + 4 =>
                  declare
                     D : constant Natural := Short (7);
                  begin
                     case Bits (I, 10, 2) is
                        when 0 | 1 =>                       --  srli, srai
                           if Wide then
                              Stranger;
                           end if;
                           Set (D, Result_Of (5, Bit (10) = 1, Get (D), Number (Rs)));
                        when 2 => Set (D, Result_Of (Conjunction, False, Get (D), Number (Small)));
                        when others =>
                           if Wide then
                              Stranger;
                              Set (D, (others => <>));
                           else
                              Set (D, (case Bits (I, 5, 2) is
                                 when 0      => Result_Of (Plus, True, Get (D), Get (Short (2))),
                                 when 1      => Result_Of (4, False, Get (D), Get (Short (2))),
                                 when 2      => Result_Of (6, False, Get (D), Get (Short (2))),
                                 when others => Result_Of (Conjunction, False, Get (D), Get (Short (2)))));
                           end if;
                     end case;
                  end;
               when 8 + 6 | 8 + 7 =>                        --  beqz, bnez
                  Branch (Signed (256 * Bit (12) + 8 * Bits (I, 10, 2) + 64 * Bits (I, 5, 2) + 2 * Bits (I, 3, 2)
                                  + 32 * Bit (2), 9));
                  return;
               when 16 =>                                   --  slli
                  if Wide then
                     Stranger;
                  end if;
                  Set (Rd, Result_Of (1, False, Get (Rd), Number (Rs)));
               when 16 + 2 => Load (Rd, Pointer, 0);        --  lwsp; nothing is known about what it loads
               when 16 + 4 =>
                  if Rs /= 0 then                           --  add, mv
                     Set (Rd, Added_Registers ((if Wide then Rd else 0), Rs));
                  elsif Rd /= 0 then                        --  jalr, jr
                     Leave_By ((if Wide then RA else 0), Rd, 0);
                     return;
                  elsif Wide then                           --  ebreak
                     After_Call (A, Next, S);
                     return;
                  else
                     Stranger;
                  end if;
               when others => Stranger;                     --  floating point, or later extensions
            end case;
            Go_On;
         end Compressed;

         Rd  : constant Natural := Bits (I, 7, 5);
         X   : constant Natural := Bits (I, 15, 5);
         Y   : constant Natural := Bits (I, 20, 5);
         F3  : constant Natural := Bits (I, 12, 3);
         F7  : constant Natural := Bits (I, 25, 7);
         Immediate : constant Integer := Signed (Bits (I, 20, 12), 12);
         Upper     : constant Word := I and 16#FFFF_F000#;
         Other     : constant Boolean := F7 = 32;
      begin
         Note_Depth (A, S.Depth);
         if Next = A + 2 then
            Compressed;
            return;
         end if;
         case Bits (I, 0, 7) is
            when 2#0110111# => Set (Rd, Number (To_Integer (Upper)));                              --  lui
            when 2#0010111# => Set (Rd, Number (To_Integer (A + Upper)));                          --  auipc
            when 2#1101111# =>                                                                     --  jal
               Leave (Rd, Number (To_Integer (Offset (A, Signed
                 (2 ** 20 * Bit (31) + 2 * Bits (I, 21, 10) + 2048 * Bit (20) + 4096 * Bits (I, 12, 8), 21)))));
               return;
            when 2#1100111# =>                                                                     --  jalr
               Leave_By (Rd, X, Immediate);
               return;
            when 2#1100011# =>
               if F3 in 2 | 3 then
                  Stranger;
               end if;
               Branch (Signed (4096 * Bit (31) + 2048 * Bit (7) + 32 * Bits (I, 25, 6) + 2 * Bits (I, 8, 4), 13));
               return;
            when 2#0000011# =>
               if F3 = 2 then
                  Load (Rd, X, Immediate);
               else
                  if F3 in 3 | 6 | 7 then                                                          --  of 64-bit processors
                     Stranger;
                  end if;
                  Set (Rd, (others => <>));
               end if;
            when 2#0001111# => null;                                                               --  fences
            when 2#0100011# =>                                                                     --  stores
               if F3 > 2 then
                  Stranger;
               end if;
            when 2#0010011# =>
               if F3 in 1 | 5 then                                                                 --  shifts
                  if F7 = 0 or else (Other and then F3 = 5) then
                     Set (Rd, Result_Of (F3, Other, Get (X), Number (Y)));
                  else
                     Stranger;
                     Set (Rd, (others => <>));
                  end if;
               else
                  Set (Rd, Result_Of (F3, False, Get (X), Number (Immediate)));
               end if;
            when 2#0110011# =>
               if F7 = 0 and then F3 = Plus then
                  Set (Rd, Added_Registers (X, Y));
               elsif F7 = 0 or else (Other and then F3 in 0 | 5) then
                  Set (Rd, Result_Of (F3, Other, Get (X), Get (Y)));
               else
                  if F7 /= 1 then                                                                  --  1: mul to remu
                     Stranger;
                  end if;
                  Set (Rd, (others => <>));
               end if;
            when 2#1110011# =>
               if F3 = 0 then
                  if Bits (I, 20, 12) in 16#002# | 16#102# | 16#302# then
                     return;                                                                       --  uret, sret, mret
                  elsif Bits (I, 20, 12) = 1 then                                                  --  ebreak
                     After_Call (A, Next, S);
                     return;
                  end if;                                                                          --  ecall, wfi
               elsif I = 16#C000_1073# then
                  return;                                   --  writes a counter that cannot be written: unimp
               elsif Rd = Pointer then                      --  exchanged with a control register
                  R.Replaced := True;
               else
                  Set (Rd, (others => <>));
               end if;
            when others =>
               Stranger;
               if Bits (I, 2, 3) = 7 then
                  return;                                   --  longer than four bytes
               end if;
               if Rd /= Pointer then                        --  Rd may be part of something else here
                  Set (Rd, (others => <>));
               end if;
         end case;
         Go_On;
      end RISC_V_Step;

      --  Looks at all that waits in the queue, and at what that leads to
      procedure Work_Off is
      begin
         loop
            while not Queue.Is_Empty loop
               declare
                  P   : constant Positive := Queue.Last_Element;
                  Now : constant Step := Steps (P);
               begin
                  Queue.Delete_Last;
                  Steps (P).Waiting := False;
                  Here := Now.Address;
                  case Processor is
                     when Thumb  => Thumb_Step (Now.Address, Now.S);
                     when AVR    => AVR_Step (Now.Address, Now.S);
                     when RISC_V => RISC_V_Step (Now.Address, Now.S);
                  end case;
               end;
            end loop;
            exit when Unsure.Is_Empty;
            Final := True;
            for P of Unsure loop
               declare
                  Now : constant Step := Steps (P);
               begin
                  Here := Now.Address;
                  RISC_V_Step (Now.Address, Now.S);
               end;
            end loop;
            Final := False;
            Unsure.Clear;
         end loop;
      end Work_Off;

      Start : State;
   begin
      case Processor is
         when Thumb  => Start.R (LR) := (Back, 0, 0);
         when AVR    => Start.R (1) := (Fixed, 0, 0);
         when RISC_V =>
            Start.R (RA) := (Back, 0, 0);
            Start.R (T0) := (Back, 0, 0);                   --  for helpers that are called with "jal t0"
      end case;
      R.Strange := Processor = RISC_V and then Self.Size > 0 and then not Is_Code (Self.Address);      --  see Go_On
      Go (Self.Address, Start);
      loop
         Work_Off;

         --  All that jumps and calls lead to is done. Now the targets of a switch: the first instruction nothing has
         --  reached yet is taken for one, and all it leads to is followed before the next is looked for.
         exit when not Switched or else Ada.Strings.Fixed.Index (Named, "__gnu_thumb1_case") = 1;
         for V of At_Switch.R loop                          --  constants may be other ones there
            if V.Kind not in Stack | Low | High then
               V := (others => <>);
            end if;
         end loop;
         declare
            A : Word := Self.Address;
         begin
            while A < Self.Address + Word (Self.Size) loop
               if Is_Code (A) then
                  if Place_Of (A) = 0 then
                     Go (A, At_Switch);
                     exit;                                  --  and see what that reaches
                  end if;
                  A := A + Length (A);
               else
                  A := A + 2;
               end if;
            end loop;
         end;
         exit when Queue.Is_Empty;
      end loop;
      return R;
   end Follow;

end Stack_Flow;
