--  SPDX-License-Identifier: AGPL-3.0-or-later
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
package body Stack_Flow with SPARK_Mode => Off is

   use Program_Image, Interfaces;

   --  What is known about a register. Thumb registers have 32 bits, AVR registers 8.
   --  Stack: the entry value of the stack pointer plus Amount. Low, High: a byte of such a sum. After "subtract low
   --  byte", Low and High disagree until the high byte is done too; Pending is the low byte of what was added.
   type Kinds is (Unknown, Fixed, Stack, Low, High, Back);  --  Back: the return address
   type Value is record
      Kind    : Kinds := Unknown;
      Amount  : Integer := 0;                               --  Fixed: 0 .. 255 on AVR, bits of the word on Thumb
      Pending : Integer := 0;
   end record;
   type Registers is array (0 .. 31) of Value;

   type State is record
      Depth : Integer := 0;                                 --  bytes pushed since entry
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
   package Place_Vectors is new Ada.Containers.Vectors (Positive, Positive);

   SP : constant := 13;
   LR : constant := 14;
   PC : constant := 15;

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

   --  Thumb: 32-bit instructions start with 11101, 11110 or 11111. AVR: call, jmp, lds and sts take two words.
   function Length (Address : Word) return Word is
      I : constant Word := Word (Code (Address));
   begin
      if Processor = Thumb then
         return (if I >= 16#E800# then 4 else 2);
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

   function Follow (Index : Natural) return Result is
      Self  : constant Subprogram := Subprograms (Index);
      Named : constant String := Ada.Strings.Unbounded.To_String (Self.Name);
      R     : Result;
      Steps : Step_Vectors.Vector;
      Queue : Place_Vectors.Vector;

      --  Where a step for an address is, by distance to the first code. Most subprograms stay in their own range.
      --  Seen has indices of Steps, 0 for none; steps outside the subprogram are searched for.
      Seen_First : constant Word := Self.Address;
      Seen       : array (0 .. Integer'Max (1, Self.Size / 2)) of Natural := [others => 0];

      --  A switch: the targets of a jump through a table are the places in the subprogram that nothing else reaches.
      Switched : Boolean := False;
      At_Switch : State;

      function Inside (Address : Word) return Boolean
        is (Address >= Self.Address and then Address < Self.Address + Word (Self.Size));

      function Place_Of (Address : Word) return Natural is
      begin
         if Inside (Address) then
            return Seen (Integer (Address - Seen_First) / 2);
         end if;
         for I in reverse Steps.First_Index .. Steps.Last_Index loop
            if Steps (I).Address = Address then
               return I;
            end if;
         end loop;
         return 0;
      end Place_Of;

      procedure Note_Depth (Address : Word; Depth : Integer) is
      begin
         R.Followed := Natural'Max (R.Followed, Integer'Max (0, Depth));
         if Inside (Address) then
            R.Frame := Natural'Max (R.Frame, Integer'Max (0, Depth));
         end if;
      end Note_Depth;

      --  What holds on both paths
      procedure Join (Into : in out State; From : State) is
      begin
         Into.Depth := Integer'Max (Into.Depth, From.Depth);
         if Into.Saved /= From.Saved then
            Into.Saved := 0;
         end if;
         for I in Into.R'Range loop
            if Into.R (I) /= From.R (I) then
               Into.R (I) := (others => <>);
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
      procedure Jump (Target : Word; S : State) is
      begin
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

      --  The last instruction of a subprogram was a call: it does not return. Subprograms without a size may run into
      --  the next one.
      procedure After_Call (Address, Next : Word; S : State) is
      begin
         if Inside (Next) or else not Inside (Address) or else not Self.Sized then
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
            elsif X.Kind = Fixed and then Y.Kind = Stack then (Stack, Sum (X.Amount, Y.Amount), 0) else (others => <>));
         function Minus (X, Y : Value) return Value is
           (if X.Kind in Fixed | Stack and then Y.Kind = Fixed then (X.Kind, Difference (X.Amount, Y.Amount), 0)
            else (others => <>));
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
                     --  neg
                     when 9      =>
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

         procedure Skip is                                  --  over the next instruction, or not
         begin
            Go (Next, S);
            Go (Next + Length (Next), S);
         end Skip;

         --  Add a constant to the low byte, then to the high byte with the carry of the first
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
                  --  the low byte decides; the high byte is written next to it
                  elsif Port = 16#3D# then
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

      Start : State;
   begin
      if Processor = Thumb then
         Start.R (LR) := (Back, 0, 0);
      else
         Start.R (1) := (Fixed, 0, 0);
      end if;
      Go (Self.Address, Start);
      loop
         while not Queue.Is_Empty loop
            declare
               P   : constant Positive := Queue.Last_Element;
               Now : constant Step := Steps (P);
            begin
               Queue.Delete_Last;
               Steps (P).Waiting := False;
               Here := Now.Address;
               if Processor = Thumb then
                  Thumb_Step (Now.Address, Now.S);
               else
                  AVR_Step (Now.Address, Now.S);
               end if;
            end;
         end loop;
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
