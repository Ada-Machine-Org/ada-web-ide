--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  AVR Instruction Set Manual. Addresses of code are counted in bytes here, in the manual in words of two bytes. Data
--  addresses are those of the ELF file, where memory starts at 16#80_0000#; the input and output registers follow the
--  32 registers of the processor.
separate (Decoder)
procedure AVR (I : in out Instruction; Address, A, B : Word) is

   Memory_Start : constant := 16#80_0000#;

   function R (N : Natural) return String is ("r" & Image (N));

   --  The registers of most instructions; for those with an immediate value, and the pairs
   To    : constant Register := Field (A, 4, 5);
   From  : constant Register := Field (A, 0, 4) + (if Bit (A, 9) then 16 else 0);
   Upper : constant Register := 16 + Field (A, 4, 4);

   X : constant := 26;
   Y : constant := 28;
   Z : constant := 30;

   Immediate : constant Word := Bits (A, 0, 4) or Shift_Left (Bits (A, 8, 4), 4);

   procedure Two (Name : String; Writes : Boolean := True) is
   begin
      Say (I, Name, R (To) & ", " & R (From));
      if Writes then
         Set (I, To);
      end if;
   end Two;

   --  Same is another name for the case that both registers are the same one
   procedure Two (Name, Same : String) is
   begin
      if To = From then
         Say (I, Same, R (To));
         Set (I, To);
      else
         Two (Name);
      end if;
   end Two;

   procedure One (Name : String) is
   begin
      Say (I, Name, R (To));
      Set (I, To);
   end One;

   procedure By_Number (Name : String; Writes : Boolean := True) is
   begin
      Say (I, Name, R (Upper) & ", " & Hex (Immediate));
      if Writes then
         Set (I, Upper);
      end if;
   end By_Number;

   --  A product is in r1 and r0.
   procedure Multiply (Name : String; First, Second : Register) is
   begin
      Say (I, Name, R (First) & ", " & R (Second));
      I.Written (0) := True;
      I.Written (1) := True;
   end Multiply;

   --  Before and Behind are what stands around the pointer: "-Z", "Z+", "Z+5".
   procedure Move (Pointer : Register; Before, Behind : String; Offset : Word; Moves : Boolean) is
      Name  : constant String := (case Pointer is when X => "X", when Y => "Y", when others => "Z");
      Place : constant String := Before & Name & Behind;
      Displaced : constant Boolean := Behind'Length > 1;
   begin
      Use_Memory (I, Pointer, Offset);
      if Bit (A, 9) then
         Say (I, (if Displaced then "std" else "st"), Place & ", " & R (To));
      else
         Say (I, (if Displaced then "ldd" else "ld"), R (To) & ", " & Place);
         Set (I, To);
      end if;
      if Moves then
         I.Written (Pointer) := True;
         I.Written (Pointer + 1) := True;
      end if;
   end Move;

   --  1001 00: memory, stack, program memory
   procedure Memory is
   begin
      case Field (A, 0, 4) is
         when 0 =>
            I.Length := 4;
            I.Targeted := True;
            I.Target := Memory_Start + B;
            if Bit (A, 9) then
               Say (I, "sts", Hex (B) & ", " & R (To));
            else
               Say (I, "lds", R (To) & ", " & Hex (B));
               Set (I, To);
            end if;
         when 1  => Move (Z, "", "+", 0, True);
         when 2  => Move (Z, "-", "", -1, True);
         when 4 | 5 =>
            if not Bit (A, 9) then
               Say (I, "lpm", R (To) & ", Z" & (if Bit (A, 0) then "+" else ""));
               Set (I, To);
               if Bit (A, 0) then
                  I.Written (Z) := True;
                  I.Written (Z + 1) := True;
               end if;
            end if;
         when 8  => Move (Y, "", "", 0, False);
         when 9  => Move (Y, "", "+", 0, True);
         when 10 => Move (Y, "-", "", -1, True);
         when 12 => Move (X, "", "", 0, False);
         when 13 => Move (X, "", "+", 0, True);
         when 14 => Move (X, "-", "", -1, True);
         when 15 =>
            if Bit (A, 9) then
               Say (I, "push", R (To));
            else
               One ("pop");
            end if;
         when others => null;
      end case;
   end Memory;

   --  1001 010x xxxx 1000
   procedure Without_Operands is
      Flags : constant String := "cznvshti";
      Which : constant Natural := Field (A, 4, 4);
   begin
      if not Bit (A, 8) then
         Say (I, (if Which < 8 then "se" else "cl") & Flags (Flags'First + Which mod 8));
      else
         case Which is
            when 0  => Say (I, "ret");
            when 1  => Say (I, "reti");
            when 8  => Say (I, "sleep");
            when 9  => Say (I, "break");
            when 10 => Say (I, "wdr");
            when 12 =>
               Say (I, "lpm");
               Set (I, 0);
            when 14 => Say (I, "spm");
            when others => null;
         end case;
         if Which in 0 | 1 then
            I.Flow := Ends;
         end if;
      end if;
   end Without_Operands;

   --  1001 010: one register, status, jumps
   procedure One_Operand is
      High : constant Word := 2 * Bits (A, 4, 5) or Bits (A, 0, 1);
   begin
      case Field (A, 0, 4) is
         when 0  => One ("com");
         when 1  => One ("neg");
         when 2  => One ("swap");
         when 3  => One ("inc");
         when 5  => One ("asr");
         when 6  => One ("lsr");
         when 7  => One ("ror");
         when 8  => Without_Operands;
         when 9  =>
            if A = 16#9409# then
               Say (I, "ijmp");
               Use_Memory (I, Z);
               I.Flow := Jumps_Pointer;
            elsif A = 16#9509# then
               Say (I, "icall");
               Use_Memory (I, Z);
               I.Flow := Calls_Pointer;
            end if;
         when 10 => One ("dec");
         when 12 .. 15 =>
            I.Length := 4;
            Go (I, (if Bit (A, 1) then Calls else Jumps), 2 * (Shift_Left (High, 16) or B));
            Say (I, (if Bit (A, 1) then "call" else "jmp"), Hex (I.Target));
         when others => null;
      end case;
   end One_Operand;

   --  1001: all of the above, and pairs, single bits of registers, and products
   procedure Nine is
      Pair  : constant Register := 24 + 2 * Field (A, 4, 2);
      By    : constant Word := Bits (A, 0, 4) or Shift_Left (Bits (A, 6, 2), 4);
      Place : constant Word := Bits (A, 3, 5);
   begin
      case Field (A, 8, 4) is
         when 0 .. 3 => Memory;
         when 4 | 5  => One_Operand;
         when 6 | 7  =>
            Say (I, (if Bit (A, 8) then "sbiw" else "adiw"), R (Pair) & ", " & Hex (By));
            Set (I, Pair, Sum, Pair, (if Bit (A, 8) then -By else By));
            I.Written (Pair + 1) := True;
            I.Pair := True;
         when 8 .. 11 =>
            Say (I, (case Field (A, 8, 2) is when 0 => "cbi", when 1 => "sbic", when 2 => "sbi", when others => "sbis"),
                 Hex (Place) & ", " & Hex (Bits (A, 0, 3)));
            I.Targeted := True;
            I.Target := Memory_Start + 32 + Place;
            I.Flow := (if Bit (A, 8) then Skips else Onward);
         when others => Multiply ("mul", To, From);
      end case;
   end Nine;

   --  "in" and "out"
   procedure Input_Output is
      Place : constant Word := Bits (A, 0, 4) or Shift_Left (Bits (A, 9, 2), 4);
   begin
      if Bit (A, 11) then
         Say (I, "out", Hex (Place) & ", " & R (To));
      else
         Say (I, "in", R (To) & ", " & Hex (Place));
         Set (I, To);
      end if;
      I.Targeted := True;
      I.Target := Memory_Start + 32 + Place;
   end Input_Output;

   --  ".+6", counted from the next instruction
   function Distance (By : Word) return String is
     ("." & (if Bit (By, 31) then "-" & Image (Natural (-By)) else "+" & Image (Natural (By))));

   procedure Relative (Name : String; Flow : Flows; By : Word) is
   begin
      Say (I, Name, Distance (By));
      Go (I, Flow, Address + 2 + By);
   end Relative;

   --  1111: branches, and single bits of registers
   procedure Fifteen is
      When_Set   : constant String := "brlobreqbrmibrvsbrltbrhsbrtsbrie";
      When_Clear : constant String := "brshbrnebrplbrvcbrgebrhcbrtcbrid";
      Which      : constant Natural := 4 * Field (A, 0, 3) + 1;
   begin
      if not Bit (A, 11) then
         Relative ((if Bit (A, 10) then When_Clear (Which .. Which + 3) else When_Set (Which .. Which + 3)), Branches,
                   2 * Signed (Bits (A, 3, 7), 7));
      elsif not Bit (A, 3) then
         Say (I, (case Field (A, 9, 2) is when 0 => "bld", when 1 => "bst", when 2 => "sbrc", when others => "sbrs"),
              R (To) & ", " & Hex (Bits (A, 0, 3)));
         if Field (A, 9, 2) = 0 then
            Set (I, To);
         end if;
         I.Flow := (if Bit (A, 10) then Skips else Onward);
      end if;
   end Fifteen;

   --  AVR Instruction Set Manual, DS40002198B, tables 5-2 to 5-6, column AVRe, which holds for the ATmega328P: 16-bit
   --  program counter, internal memory. Branches and skips depend on data, spm on the flash, and sleep on what wakes it.
   function Cycles return Natural is
      Name : constant String := To_String (I.Name);
   begin
      if not I.Known or else I.Flow in Branches | Skips or else Name in "spm" | "sleep" then
         return 0;
      elsif Name in "call" | "ret" | "reti" then
         return 4;
      elsif Name in "rcall" | "icall" | "jmp" | "lpm" then
         return 3;
      elsif Name in "adiw" | "sbiw" | "mul" | "muls" | "mulsu" | "fmul" | "fmuls" | "fmulsu" | "rjmp" | "ijmp" | "lds"
        | "sts" | "ld" | "ldd" | "st" | "std" | "push" | "pop" | "sbi" | "cbi"
      then
         return 2;
      end if;
      return 1;
   end Cycles;

   --  0000: nop, pairs, products; then the arithmetic without a carry comes after that with one
   procedure Zero is
      Small, Other : Register;
   begin
      case Field (A, 8, 4) is
         when 0 =>
            if A = 0 then
               Say (I, "nop");
            end if;
         when 1 =>
            Small := 2 * Field (A, 4, 4);
            Other := 2 * Field (A, 0, 4);
            Say (I, "movw", R (Small) & ", " & R (Other));
            Set (I, Small, Sum, Other);
            I.Written (Small + 1) := True;
            I.Pair := True;
         when 2 => Multiply ("muls", Upper, 16 + Field (A, 0, 4));
         when 3 =>
            Multiply ((if Bit (A, 7) then (if Bit (A, 3) then "fmulsu" else "fmuls")
                       else (if Bit (A, 3) then "fmul" else "mulsu")), 16 + Field (A, 4, 3), 16 + Field (A, 0, 3));
         when 4 .. 7  => Two ("cpc", Writes => False);
         when 8 .. 11 => Two ("sbc");
         when others  => Two ("add", Same => "lsl");
      end case;
   end Zero;

begin
   case Field (A, 12, 4) is
      when 0 => Zero;
      when 1 =>
         case Field (A, 10, 2) is
            when 0 =>
               Two ("cpse", Writes => False);
               I.Flow := Skips;
            when 1      => Two ("cp", Writes => False);
            when 2      => Two ("sub");
            when others => Two ("adc", Same => "rol");
         end case;
      when 2 =>
         case Field (A, 10, 2) is
            when 0 => Two ("and", Same => "tst");
            when 1 =>
               Two ("eor", Same => "clr");
               if To = From then
                  Set (I, To, Constant_Value);
               end if;
            when 2 => Two ("or");
            when others =>
               Two ("mov");
               Set (I, To, Sum, From);
         end case;
      when 3 => By_Number ("cpi", Writes => False);
      when 4 => By_Number ("sbci");
      when 5 => By_Number ("subi");
      when 6 => By_Number ("ori");
      when 7 => By_Number ("andi");
      when 8 | 10 =>
         declare
            By : constant Word := Bits (A, 0, 3) or Shift_Left (Bits (A, 10, 2), 3) or Shift_Left (Bits (A, 13, 1), 5);
         begin
            Move ((if Bit (A, 3) then Y else Z), "", "+" & Image (Natural (By)), By, False);
         end;
      when 9  => Nine;
      when 11 => Input_Output;
      when 12 => Relative ("rjmp", Jumps, 2 * Signed (A, 12));
      when 13 => Relative ("rcall", Calls, 2 * Signed (A, 12));
      when 14 =>
         By_Number ("ldi");
         Set (I, Upper, Constant_Value, Amount => Immediate);
      when others => Fifteen;
   end case;
   I.Cycles := Cycles;
end AVR;
