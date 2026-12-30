--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  ARMv6-M Architecture Reference Manual, chapter A5: the instructions by their highest bits, in ascending order
separate (Decoder)
procedure Thumb (I : in out Instruction; Address, A, B : Word) is

   SP : constant := 13;
   LR : constant := 14;
   PC : constant := 15;

   function R (N : Natural) return String
     is (case N is when SP => "sp", when LR => "lr", when PC => "pc", when others => "r" & Image (N));

   --  Registers of the encodings with three bits for each
   Low, Mid, High : Register;
   Wide : Register;                                         --  Low with a fourth bit

   function Number (W : Word) return String is ("#" & Hex (W));
   function Memory (Base : Register; Offset : Word) return String
     is ("[" & R (Base) & (if Offset = 0 then "" else ", " & Number (Offset)) & "]");

   --  "{r0, r4, lr}"; Last is the register of the ninth bit
   function List (Last : Natural) return String is
      S : Unbounded_String;
   begin
      for N in 0 .. 8 loop
         if (if N = 8 then Last > 0 and then Bit (A, 8) else Bit (A, N)) then
            Append (S, (if Length (S) = 0 then "" else ", ") & R (if N = 8 then Last else N));
         end if;
      end loop;
      return "{" & To_String (S) & "}";
   end List;

   --  An instruction that computes Low
   procedure Compute (Name, Operands : String) is
   begin
      Say (I, Name, Operands);
      Set (I, Low);
   end Compute;

   procedure Data_Processing is
      type Name is new String (1 .. 4);
      Names : constant array (0 .. 15) of Name :=
        ["ands", "eors", "lsls", "lsrs", "asrs", "adcs", "sbcs", "rors", "tst ", "rsbs", "cmp ", "cmn ", "orrs", "muls",
         "bics", "mvns"];
      Which : constant Natural := Field (A, 6, 4);
      Both  : constant String := R (Low) & ", " & R (Mid);
   begin
      case Which is
         when 8      => Say (I, "tst", Both);
         when 10     => Say (I, "cmp", Both);
         when 11     => Say (I, "cmn", Both);
         when 9      => Compute ("rsbs", Both & ", #0");
         when 13     => Compute ("muls", Both & ", " & R (Low));
         when others => Compute (String (Names (Which)), Both);
      end case;
   end Data_Processing;

   --  Registers up to 15, and jumps through a register
   procedure High_Registers is
      From : constant Register := Field (A, 3, 4);
   begin
      case Field (A, 8, 2) is
         when 0 =>
            Say (I, "add", R (Wide) & ", " & (if From = SP then "sp, " & R (Wide) else R (From)));
            Set (I, Wide, Sum_Of_Two, From => Wide, Other => From);
         when 1 => Say (I, "cmp", R (Wide) & ", " & R (From));
         when 2 =>
            Say (I, "mov", R (Wide) & ", " & R (From));
            Set (I, Wide, Sum, From);
         when others =>
            if not Bit (A, 7) then
               Say (I, "bx", R (From));
               Use_Memory (I, From);
               I.Flow := (if From = LR then Ends else Jumps_Pointer);
            elsif Field (A, 0, 3) = 0 then
               Say (I, "blx", R (From));
               Use_Memory (I, From);
               I.Flow := Calls_Pointer;
            end if;
            return;
      end case;

      --  PC reads as the address of the instruction plus 4, which is not followed here.
      if From = PC or else Wide = PC then
         I.Effect := Nothing;
      end if;
      if I.Written (PC) then
         I.Flow := Jumps_Pointer;
      end if;
   end High_Registers;

   --  To or from [Mid, #Offset]; Bytes is the size of what is moved
   procedure Move (Name : String; Loads : Boolean; To, Base : Register; Offset : Word) is
   begin
      Say (I, Name, R (To) & ", " & Memory (Base, Offset));
      Use_Memory (I, Base, Offset);
      if Loads then
         Set (I, To);
      end if;
   end Move;

   procedure Move_By_Register is
      type Name is new String (1 .. 5);
      Names : constant array (0 .. 7) of Name :=
        ["str  ", "strh ", "strb ", "ldrsb", "ldr  ", "ldrh ", "ldrb ", "ldrsh"];
      Which : constant Natural := Field (A, 9, 3);
      Text  : constant String := String (Names (Which));
   begin
      Say (I, (if Text (4) = ' ' then Text (1 .. 3) elsif Text (5) = ' ' then Text (1 .. 4) else Text),
           R (Low) & ", [" & R (Mid) & ", " & R (High) & "]");
      if Which >= 3 then
         Set (I, Low);
      end if;
   end Move_By_Register;

   --  1011: stack pointer, extension, stack, hints
   procedure Miscellaneous is
      type Name is new String (1 .. 4);
      Extensions : constant array (0 .. 3) of Name := ["sxth", "sxtb", "uxth", "uxtb"];
      By : constant Word := 4 * Bits (A, 0, 7);
   begin
      case Field (A, 8, 4) is
         when 0 =>
            Say (I, (if Bit (A, 7) then "sub" else "add"), "sp, " & Number (By));
            Set (I, SP, Sum, SP, (if Bit (A, 7) then -By else By));
         when 2 => Compute (String (Extensions (Field (A, 6, 2))), R (Low) & ", " & R (Mid));
         when 4 | 5 =>
            if (A and 16#1FF#) /= 0 then
               Say (I, "push", List (LR));
               Set (I, SP);
            end if;
         when 6 =>
            if (A and 16#E8#) = 16#60# then
               Say (I, (if Bit (A, 4) then "cpsid" else "cpsie"),
                    (if Field (A, 0, 3) = 0 then "none" else (if Bit (A, 2) then "a" else "")
                     & (if Bit (A, 1) then "i" else "") & (if Bit (A, 0) then "f" else "")));
            end if;
         when 10 =>
            case Field (A, 6, 2) is
               when 0      => Compute ("rev", R (Low) & ", " & R (Mid));
               when 1      => Compute ("rev16", R (Low) & ", " & R (Mid));
               when 2      => null;
               when others => Compute ("revsh", R (Low) & ", " & R (Mid));
            end case;
         when 12 | 13 =>
            if (A and 16#1FF#) /= 0 then
               Say (I, "pop", List (PC));
               Set (I, SP);
               for N in 0 .. 7 loop
                  I.Written (N) := Bit (A, N);
               end loop;
               if Bit (A, 8) then
                  I.Flow := Ends;
               end if;
            end if;
         when 14 => Say (I, "bkpt", Number (Bits (A, 0, 8)));
         when 15 =>
            if Field (A, 0, 4) = 0 then
               case Field (A, 4, 4) is
                  when 0      => Say (I, "nop");
                  when 1      => Say (I, "yield");
                  when 2      => Say (I, "wfe");
                  when 3      => Say (I, "wfi");
                  when 4      => Say (I, "sev");
                  when others => Say (I, "hint", Number (Bits (A, 4, 4)));
               end case;
            end if;
         when others => null;
      end case;
   end Miscellaneous;

   --  Several registers from or to the address in High, which moves on unless it is itself loaded
   procedure Move_Many is
      Base  : constant Register := Field (A, 8, 3);
      Loads : constant Boolean := Bit (A, 11);
      Set_Of : constant Boolean := (A and 16#FF#) /= 0;
   begin
      if Set_Of then
         Say (I, (if Loads then "ldm" else "stm"),
              R (Base) & (if Loads and then Bit (A, Base) then "" else "!") & ", " & List (0));
         Use_Memory (I, Base);
         Set (I, Base);
         if Loads then
            for N in 0 .. 7 loop
               I.Written (N) := I.Written (N) or else Bit (A, N);
            end loop;
         end if;
      end if;
   end Move_Many;

   procedure Conditional is
      Names  : constant String := "beqbnebhsblobmibplbvsbvcbhiblsbgebltbgtble";
      Which  : constant Natural := Field (A, 8, 4);
      Target : constant Word := Address + 4 + 2 * Signed (A, 8);
   begin
      case Which is
         when 14 =>
            if A = 16#DEFE# then
               Say (I, "trap");
            elsif A = 16#DEF9# then
               Say (I, "__brkdiv0");
            else
               Say (I, "udf", Number (Bits (A, 0, 8)));
            end if;
            I.Flow := Ends;
         when 15 => Say (I, "svc", Number (Bits (A, 0, 8)));
         when others =>
            Say (I, Names (Names'First + 3 * Which .. Names'First + 3 * Which + 2), Hex (Target));
            Go (I, Branches, Target);
      end case;
   end Conditional;

   function Special (N : Natural) return String is
     (case N is
         when 0  => "apsr", when 1 => "iapsr", when 2 => "eapsr", when 3 => "xpsr", when 5 => "ipsr", when 6 => "epsr",
         when 7  => "iepsr", when 8 => "msp", when 9 => "psp", when 16 => "primask", when 20 => "control",
         when others => Image (N));

   --  Those that llvm-objdump prints; it also takes numbers that this processor does not have.
   function Is_Special (N : Natural) return Boolean is
     (N not in 16#0A# | 16#0B# | 16#11# .. 16#13# | 16#20# .. 16#27# | 16#88# .. 16#8B# | 16#90# | 16#91# | 16#93#
      | 16#94# | 16#98# | 16#A0# .. 16#A7#);

   procedure Barrier is
      Kind  : constant Natural := Field (B, 4, 4);
      What  : constant Natural := Field (B, 0, 4);
      Scope : constant String :=
        (if What = 15 then "sy" elsif Kind = 6 then Number (Word (What))
         else (case What is
                  when 2  => "oshst", when 3 => "osh", when 6 => "nshst", when 7 => "nsh", when 10 => "ishst",
                  when 11 => "ish", when 14 => "st", when others => Number (Word (What))));
   begin
      if Kind = 4 and then What = 0 then
         Say (I, "ssbb");
      elsif Kind = 4 and then What = 4 then
         Say (I, "pssbb");
      elsif Kind in 4 .. 6 then
         Say (I, (case Kind is when 4 => "dsb", when 5 => "dmb", when others => "isb"), Scope);
      end if;
   end Barrier;

   procedure Long is
      S : constant Word := Bits (A, 10, 1);

      --  Two bits of the distance are stored as "equal to the sign".
      High_Bits : constant Word := Shift_Left (S, 24) or Shift_Left (1 - (Bits (B, 13, 1) xor S), 23)
        or Shift_Left (1 - (Bits (B, 11, 1) xor S), 22);
      Distance  : constant Word := Signed (High_Bits or Shift_Left (Bits (A, 0, 10), 12) or 2 * Bits (B, 0, 11), 25);
      Which     : constant Natural := Field (B, 0, 8);
   begin
      I.Length := 4;
      if (A and 16#F800#) = 16#F000# and then (B and 16#D000#) = 16#D000# then
         Say (I, "bl", Hex (Address + 4 + Distance));
         Go (I, Calls, Address + 4 + Distance);
      elsif A = 16#F3BF# and then (B and 16#FF00#) = 16#8F00# then
         Barrier;
      elsif (A and 16#FFE0#) = 16#F380# and then (B and 16#D000#) = 16#8000# and then Is_Special (Which) then
         Say (I, "msr", Special (Which) & ", " & R (Field (A, 0, 4)));
         I.Written (SP) := Which in 8 | 9 | 20;
      elsif (A and 16#FFE0#) = 16#F3E0# and then (B and 16#D000#) = 16#8000# and then Is_Special (Which) then
         Say (I, "mrs", R (Field (B, 8, 4)) & ", " & Special (Which));
         Set (I, Field (B, 8, 4));
      end if;
   end Long;

   Immediate : constant Word := Bits (A, 0, 8);
   Shift_By  : constant Word := Bits (A, 6, 5);
   Eight     : Register;                                    --  the register beside eight bits
begin
   Low := Field (A, 0, 3);
   Mid := Field (A, 3, 3);
   High := Field (A, 6, 3);
   Eight := Field (A, 8, 3);
   Wide := Low + (if Bit (A, 7) then 8 else 0);
   case Field (A, 11, 5) is
      when 0 =>
         if Shift_By = 0 then
            Compute ("movs", R (Low) & ", " & R (Mid));
         else
            Compute ("lsls", R (Low) & ", " & R (Mid) & ", " & Number (Shift_By));
         end if;
         Set (I, Low, Shift, Mid, Shift_By);
      when 1 | 2 =>
         Compute ((if Bit (A, 11) then "lsrs" else "asrs"),
                  R (Low) & ", " & R (Mid) & ", " & Number (if Shift_By = 0 then 32 else Shift_By));
      when 3 =>
         Compute ((if Bit (A, 9) then "subs" else "adds"),
                  R (Low) & ", " & R (Mid) & ", " & (if Bit (A, 10) then Number (Word (High)) else R (High)));
         if Bit (A, 10) then
            Set (I, Low, Sum, Mid, (if Bit (A, 9) then -Word (High) else Word (High)));
         elsif not Bit (A, 9) then
            Set (I, Low, Sum_Of_Two, Mid, Other => High);
         end if;
      when 4 =>
         Say (I, "movs", R (Eight) & ", " & Number (Immediate));
         Set (I, Eight, Constant_Value, Amount => Immediate);
      when 5 => Say (I, "cmp", R (Eight) & ", " & Number (Immediate));
      when 6 | 7 =>
         Say (I, (if Bit (A, 11) then "subs" else "adds"), R (Eight) & ", " & Number (Immediate));
         Set (I, Eight, Sum, Eight, (if Bit (A, 11) then -Immediate else Immediate));
      when 8 =>
         if Bit (A, 10) then
            High_Registers;
         else
            Data_Processing;
         end if;
      when 9 =>
         Say (I, "ldr", R (Eight) & ", [pc, " & Number (4 * Immediate) & "]");
         I.Targeted := True;
         I.Target := ((Address + 4) and not 3) + 4 * Immediate;
         Set (I, Eight, Literal);
      when 10 | 11 => Move_By_Register;
      when 12 => Move ("str", False, Low, Mid, 4 * Shift_By);
      when 13 => Move ("ldr", True, Low, Mid, 4 * Shift_By);
      when 14 => Move ("strb", False, Low, Mid, Shift_By);
      when 15 => Move ("ldrb", True, Low, Mid, Shift_By);
      when 16 => Move ("strh", False, Low, Mid, 2 * Shift_By);
      when 17 => Move ("ldrh", True, Low, Mid, 2 * Shift_By);
      when 18 => Move ("str", False, Eight, SP, 4 * Immediate);
      when 19 => Move ("ldr", True, Eight, SP, 4 * Immediate);
      when 20 =>
         Say (I, "adr", R (Eight) & ", #" & Image (Natural (4 * Immediate)));
         I.Targeted := True;
         I.Target := ((Address + 4) and not 3) + 4 * Immediate;
         Set (I, Eight, Constant_Value, Amount => I.Target);
      when 21 =>
         Say (I, "add", R (Eight) & ", sp, " & Number (4 * Immediate));
         Set (I, Eight, Sum, SP, 4 * Immediate);
      when 22 | 23 => Miscellaneous;
      when 24 | 25 => Move_Many;
      when 26 | 27 => Conditional;
      when 28 =>
         Go (I, Jumps, Address + 4 + 2 * Signed (A, 11));
         Say (I, "b", Hex (I.Target));
      when others => Long;
   end case;
end Thumb;
