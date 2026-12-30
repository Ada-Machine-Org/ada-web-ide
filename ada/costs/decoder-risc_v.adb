--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Fixed;

--  The RISC-V Instruction Set Manual, Volume I: RV32I, M, C and Zicsr; Volume II: control and status registers, and the
--  instructions for the machine. Compressed instructions are shown as what they stand for, as llvm-objdump does it.
separate (Decoder)
procedure RISC_V (I : in out Instruction; Address, W : Word) is

   RA : constant := 1;
   SP : constant := 2;

   Names : constant String := "zerora  sp  gp  tp  t0  t1  t2  s0  s1  a0  a1  a2  a3  a4  a5  a6  a7  "
     & "s2  s3  s4  s5  s6  s7  s8  s9  s10 s11 t3  t4  t5  t6  ";

   function Trimmed (S : String) return String is (Ada.Strings.Fixed.Trim (S, Ada.Strings.Right));

   function R (N : Register) return String is (Trimmed (Names (4 * N + 1 .. 4 * N + 4)));

   function Memory (Base : Register; Offset : Word) return String is (Signed_Hex (Offset) & "(" & R (Base) & ")");

   --  The fields of the instructions with 32 bits
   RD   : constant Register := Field (W, 7, 5);
   RS1  : constant Register := Field (W, 15, 5);
   RS2  : constant Register := Field (W, 20, 5);
   F3   : constant Natural := Field (W, 12, 3);
   F7   : constant Natural := Field (W, 25, 7);
   Low_12 : constant Word := Signed (Bits (W, 20, 12), 12);

   procedure Load (Name : String; To, Base : Register; Offset : Word) is
   begin
      Say (I, Name, R (To) & ", " & Memory (Base, Offset));
      Use_Memory (I, Base, Offset);
      Set (I, To);
   end Load;

   procedure Store (Name : String; From, Base : Register; Offset : Word) is
   begin
      Say (I, Name, R (From) & ", " & Memory (Base, Offset));
      Use_Memory (I, Base, Offset);
   end Store;

   procedure Branch (Name, Operands : String; Target : Word) is
   begin
      Say (I, Name, Operands & ", " & Hex (Target));
      Go (I, Branches, Target);
   end Branch;

   procedure Jump (Link : Register; Target : Word) is
   begin
      if Link = 0 then
         Say (I, "j", Hex (Target));
         Go (I, Jumps, Target);
      else
         Say (I, "jal", (if Link = RA then "" else R (Link) & ", ") & Hex (Target));
         Go (I, Calls, Target);
         Set (I, Link);
      end if;
   end Jump;

   procedure Jump_Register (Link, Base : Register; Offset : Word) is
      Place : constant String := (if Offset = 0 then R (Base) else Memory (Base, Offset));
   begin
      if Link = 0 and then Base = RA and then Offset = 0 then
         Say (I, "ret");
      elsif Link = 0 then
         Say (I, "jr", Place);
      else
         Say (I, "jalr", (if Link = RA then "" else R (Link) & ", ") & Place);
         Set (I, Link);
      end if;
      Use_Memory (I, Base, Offset);
      I.Flow := (if Link > 0 then Calls_Pointer elsif Base = RA then Ends else Jumps_Pointer);
   end Jump_Register;

   --  To := From + Amount, whatever it is called
   procedure Add_Number (Name : String; To, From : Register; Amount : Word; Operands : String) is
   begin
      Say (I, Name, Operands);
      if From = 0 then
         Set (I, To, Constant_Value, Amount => Amount);
      else
         Set (I, To, Sum, From, Amount);
      end if;
   end Add_Number;

   --  To := To Name Other
   procedure Combine (Name : String; To, Other : Register) is
   begin
      Say (I, Name, R (To) & ", " & R (To) & ", " & R (Other));
      Set (I, To);
   end Combine;

   --  A shift of the compressed instructions by By; the manual reserves a sixth bit and a distance of 0.
   procedure Shift_Itself (Name : String; To : Register; By : Natural) is
   begin
      if By = 0 then
         Say (I, "c." & Name & "64", R (To));
      elsif To = 0 or else By > 31 then
         Say (I, "c." & Name, R (To) & ", " & Hex (Word (By)));
      else
         Say (I, Name, R (To) & ", " & R (To) & ", " & Hex (Word (By)));
      end if;
      Set (I, To);
      if Name = "slli" and then By < 32 then
         Set (I, To, Shift, To, Word (By));
      end if;
   end Shift_Itself;

   --  Bits of a compressed instruction, put to another place: Count from First on, to To
   function Moved (First, Count, To : Natural) return Word is (Shift_Left (Bits (W, First, Count), To));

   procedure Compressed is
      --  The three-bit fields name s0 to a5.
      Small_1 : constant Register := 8 + Field (W, 7, 3);
      Small_2 : constant Register := 8 + Field (W, 2, 3);
      Second  : constant Register := Field (W, 2, 5);
      Number  : constant Word := Signed (Moved (2, 5, 0) or Moved (12, 1, 5), 6);
      Word_At : constant Word := Moved (6, 1, 2) or Moved (10, 3, 3) or Moved (5, 1, 6);
      Goes_To : constant Word := Address
        + Signed (Moved (3, 3, 1) or Moved (11, 1, 4) or Moved (2, 1, 5) or Moved (7, 1, 6) or Moved (6, 1, 7)
                  or Moved (9, 2, 8) or Moved (8, 1, 10) or Moved (12, 1, 11), 12);
      Branch_To : constant Word := Address
        + Signed (Moved (3, 2, 1) or Moved (10, 2, 3) or Moved (2, 1, 5) or Moved (5, 2, 6) or Moved (12, 1, 8), 9);

      procedure Quadrant_0 is
         By : constant Word := Moved (6, 1, 2) or Moved (5, 1, 3) or Moved (11, 2, 4) or Moved (7, 4, 6);
      begin
         case Field (W, 13, 3) is
            when 0 =>
               if (W and 16#FFFF#) = 0 then
                  Say (I, "unimp");
                  I.Flow := Ends;
               elsif By /= 0 then
                  Add_Number ("addi", Small_2, SP, By, R (Small_2) & ", sp, " & Hex (By));
               end if;
            when 2      => Load ("lw", Small_2, Small_1, Word_At);
            when 6      => Store ("sw", Small_2, Small_1, Word_At);
            when others => null;
         end case;
      end Quadrant_0;

      procedure Arithmetic is
      begin
         case Field (W, 10, 2) is
            when 0 => Shift_Itself ("srli", Small_1, Natural (Number and 63));
            when 1 => Shift_Itself ("srai", Small_1, Natural (Number and 63));
            when 2 =>
               Say (I, "andi", R (Small_1) & ", " & R (Small_1) & ", " & Signed_Hex (Number));
               Set (I, Small_1);
            when others =>
               if not Bit (W, 12) then
                  Combine ((case Field (W, 5, 2) is
                               when 0 => "sub", when 1 => "xor", when 2 => "or", when others => "and"),
                           Small_1, Small_2);
               end if;
         end case;
      end Arithmetic;

      procedure Quadrant_1 is
         Frame : constant Word :=
           Signed (Moved (6, 1, 4) or Moved (2, 1, 5) or Moved (5, 1, 6) or Moved (3, 2, 7) or Moved (12, 1, 9), 10);
         Upper : constant Word := Number and 16#F_FFFF#;
      begin
         case Field (W, 13, 3) is
            when 0 =>
               if RD = 0 then
                  Say (I, (if Number = 0 then "nop" else "c.nop"), (if Number = 0 then "" else Signed_Hex (Number)));
               elsif Number = 0 then
                  Add_Number ("c.addi", RD, RD, 0, R (RD) & ", 0x0");
               else
                  Add_Number ("addi", RD, RD, Number, R (RD) & ", " & R (RD) & ", " & Signed_Hex (Number));
               end if;
            when 1 => Jump (RA, Goes_To);
            when 2 =>
               Add_Number ((if RD = 0 then "c.li" else "li"), RD, 0, Number, R (RD) & ", " & Signed_Hex (Number));
            when 3 =>
               if RD = SP then
                  if Frame /= 0 then
                     Add_Number ("addi", SP, SP, Frame, "sp, sp, " & Signed_Hex (Frame));
                  end if;
               else
                  Say (I, (if RD = 0 then "c.lui" else "lui"),
                       R (RD) & ", " & (if RD = 0 then Signed_Hex (Number) else Hex (Upper)));
                  Set (I, RD, Constant_Value, Amount => Shift_Left (Number, 12));
               end if;
            when 4      => Arithmetic;
            when 5      => Jump (0, Goes_To);
            when 6      => Branch ("beqz", R (Small_1), Branch_To);
            when others => Branch ("bnez", R (Small_1), Branch_To);
         end case;
      end Quadrant_1;

      procedure Quadrant_2 is
         From_Stack : constant Word := Moved (4, 3, 2) or Moved (12, 1, 5) or Moved (2, 2, 6);
         To_Stack   : constant Word := Moved (9, 4, 2) or Moved (7, 2, 6);
      begin
         case Field (W, 13, 3) is
            when 0 => Shift_Itself ("slli", RD, Natural (Number and 63));
            when 2 =>
               if RD /= 0 then
                  Load ("lw", RD, SP, From_Stack);
               end if;
            when 4 =>
               if Second /= 0 and then Bit (W, 12) then
                  if RD = 0 then
                     Say (I, "c.add", "zero, " & R (Second));
                  else
                     Combine ("add", RD, Second);
                     Set (I, RD, Sum_Of_Two, RD, Other => Second);
                  end if;
               elsif Second /= 0 then
                  Add_Number ((if RD = 0 then "c.mv" else "mv"), RD, Second, 0, R (RD) & ", " & R (Second));
               elsif RD /= 0 then
                  Jump_Register ((if Bit (W, 12) then RA else 0), RD, 0);
               elsif Bit (W, 12) then
                  Say (I, "ebreak");
                  I.Flow := Ends;
               end if;
            when 6      => Store ("sw", Second, SP, To_Stack);
            when others => null;
         end case;
      end Quadrant_2;
   begin
      case Field (W, 0, 2) is
         when 0      => Quadrant_0;
         when 1      => Quadrant_1;
         when others => Quadrant_2;
      end case;
   end Compressed;

   procedure Immediate_Operation is
      First : constant String := R (RD) & ", " & R (RS1);
      By    : constant Natural := Field (W, 20, 6);

      procedure Do_It (Name : String) is
      begin
         Say (I, Name, First & ", " & Signed_Hex (Low_12));
         Set (I, RD);
      end Do_It;
   begin
      case F3 is
         when 0 =>
            if RD = 0 and then RS1 = 0 and then Low_12 = 0 then
               Say (I, "nop");
            elsif RS1 = 0 then
               Add_Number ("li", RD, 0, Low_12, R (RD) & ", " & Signed_Hex (Low_12));
            elsif Low_12 = 0 then
               Add_Number ("mv", RD, RS1, 0, First);
            else
               Add_Number ("addi", RD, RS1, Low_12, First & ", " & Signed_Hex (Low_12));
            end if;
         when 1 | 5 =>
            if F7 in 0 | 1 or else (F3 = 5 and then F7 in 16#20# | 16#21#) then
               Say (I, (if F3 = 1 then "slli" elsif F7 >= 16#20# then "srai" else "srli"),
                    First & ", " & Hex (Word (By)));
               if F3 = 1 and then By < 32 then
                  Set (I, RD, Shift, RS1, Word (By));
               else
                  Set (I, RD);
               end if;
            end if;
         when 2 => Do_It ("slti");
         when 3 =>
            if Low_12 = 1 then
               Say (I, "seqz", First);
               Set (I, RD);
            else
               Do_It ("sltiu");
            end if;
         when 4 =>
            if Low_12 = Word'Last then
               Say (I, "not", First);
               Set (I, RD);
            else
               Do_It ("xori");
            end if;
         when 6      => Do_It ("ori");
         when others => Do_It ("andi");
      end case;
   end Immediate_Operation;

   procedure Register_Operation is
      Plain      : constant String := "add sll slt sltuxor srl or  and ";
      Multiplied : constant String := "mul   mulh  mulhsumulhu div   divu  rem   remu  ";

      procedure Do_It (Name, Operands : String) is
      begin
         Say (I, Name, Operands);
         Set (I, RD);
      end Do_It;

      All_Three : constant String := R (RD) & ", " & R (RS1) & ", " & R (RS2);
   begin
      if F7 = 0 then
         if F3 = 3 and then RS1 = 0 then
            Do_It ("snez", R (RD) & ", " & R (RS2));
         elsif F3 = 2 and then RS2 = 0 then
            Do_It ("sltz", R (RD) & ", " & R (RS1));
         elsif F3 = 2 and then RS1 = 0 then
            Do_It ("sgtz", R (RD) & ", " & R (RS2));
         else
            Do_It (Trimmed (Plain (4 * F3 + 1 .. 4 * F3 + 4)), All_Three);
            if F3 = 0 then
               Set (I, RD, Sum_Of_Two, RS1, Other => RS2);
            end if;
         end if;
      elsif F7 = 1 then
         Do_It (Trimmed (Multiplied (6 * F3 + 1 .. 6 * F3 + 6)), All_Three);
      elsif F7 = 16#20# and then F3 = 0 then
         if RS1 = 0 then
            Do_It ("neg", R (RD) & ", " & R (RS2));
         else
            Do_It ("sub", All_Three);
         end if;
      elsif F7 = 16#20# and then F3 = 5 then
         Do_It ("sra", All_Three);
      end if;
   end Register_Operation;

   procedure Conditional is
      Target : constant Word := Address
        + Signed (Moved (8, 4, 1) or Moved (25, 6, 5) or Moved (7, 1, 11) or Moved (31, 1, 12), 13);
   begin
      if F3 in 2 | 3 then
         return;
      elsif RS2 = 0 and then F3 in 0 | 1 | 4 | 5 then
         if F3 = 5 and then RS1 = 0 then
            Branch ("blez", "zero", Target);
         else
            Branch ((case F3 is when 0 => "beqz", when 1 => "bnez", when 4 => "bltz", when others => "bgez"),
                    R (RS1), Target);
         end if;
      elsif RS1 = 0 and then F3 in 4 | 5 then
         Branch ((if F3 = 4 then "bgtz" else "blez"), R (RS2), Target);
      else
         Branch ((case F3 is
                     when 0 => "beq", when 1 => "bne", when 4 => "blt", when 5 => "bge", when 6 => "bltu",
                     when others => "bgeu"), R (RS1) & ", " & R (RS2), Target);
      end if;
   end Conditional;

   procedure Fences is
      function Set_Of (S : Word) return String is
        (if S = 0 then "0"
         else (if Bit (S, 3) then "i" else "") & (if Bit (S, 2) then "o" else "") & (if Bit (S, 1) then "r" else "")
         & (if Bit (S, 0) then "w" else ""));
   begin
      if W = 16#0000_100F# then
         Say (I, "fence.i");
      elsif W = 16#8330_000F# then
         Say (I, "fence.tso");
      elsif W = 16#0FF0_000F# then
         Say (I, "fence");
      elsif (W and 16#F00F_FFFF#) = 16#0000_000F# then
         Say (I, "fence", Set_Of (Bits (W, 24, 4)) & ", " & Set_Of (Bits (W, 20, 4)));
      end if;
   end Fences;

   --  The name of a control and status register, or its number
   function Special (N : Natural) return String is
      Known : constant String :=
        " 001fflags 002frm 003fcsr 008vstart 009vxsat 00avxrm 00fvcsr 015seed 017jvt 100sstatus 104sie 105stvec "
        & "106scounteren "
        & "10asenvcfg 114sieh 140sscratch 141sepc 142scause 143stval 144sip 14dstimecmp 150siselect 151sireg 154siph "
        & "15cstopei 15dstimecmph 180satp 200vsstatus 204vsie 205vstvec 214vsieh 240vsscratch 241vsepc 242vscause "
        & "243vstval 244vsip 24dvstimecmp 250vsiselect 251vsireg 254vsiph 25cvstopei 25dvstimecmph 280vsatp 300mstatus "
        & "301misa 302medeleg 303mideleg 304mie 305mtvec 306mcounteren 308mvien 309mvip 30amenvcfg 310mstatush "
        & "313midelegh 314mieh 318mvienh 319mviph 31amenvcfgh 320mcountinhibit 340mscratch 341mepc 342mcause 343mtval "
        & "344mip 34amtinst 34bmtval2 350miselect 351mireg 354miph 35cmtopei 5a8scontext 600hstatus 602hedeleg "
        & "603hideleg 604hie 605htimedelta 606hcounteren 607hgeie 608hvien 609hvictl 60ahenvcfg 613hidelegh "
        & "615htimedeltah 618hvienh 61ahenvcfgh 643htval 644hip 645hvip 646hviprio1 647hviprio2 64ahtinst 655hviph "
        & "656hviprio1h 657hviprio2h 680hgatp 6a8hcontext 747mseccfg 757mseccfgh 7a0tselect 7a1tdata1 7a2tdata2 "
        & "7a3tdata3 7a8mcontext 7b0dcsr 7b1dpc 7b2dscratch0 7b3dscratch1 b00mcycle b02minstret b80mcycleh "
        & "b82minstreth c00cycle c01time c02instret c20vl c21vtype c22vlenb c80cycleh c81timeh c82instreth "
        & "da0scountovf db0stopi e12hgeip eb0vstopi f11mvendorid f12marchid f13mimpid f14mhartid f15mconfigptr "
        & "fb0mtopi ";
      Number : constant String := Hex (Word (N) + 16#1000#);
      Found  : constant Natural := Ada.Strings.Fixed.Index (Known, " " & Number (4 .. 6));
   begin
      if Found > 0 then
         return Known (Found + 4 .. Ada.Strings.Fixed.Index (Known, " ", Found + 1) - 1);
      end if;
      return (case N is
                 when 16#10C# .. 16#10F# => "sstateen" & Image (N - 16#10C#),
                 when 16#30C# .. 16#30F# => "mstateen" & Image (N - 16#30C#),
                 when 16#31C# .. 16#31F# => "mstateen" & Image (N - 16#31C#) & "h",
                 when 16#323# .. 16#33F# => "mhpmevent" & Image (N - 16#320#),
                 when 16#3A0# .. 16#3AF# => "pmpcfg" & Image (N - 16#3A0#),
                 when 16#3B0# .. 16#3EF# => "pmpaddr" & Image (N - 16#3B0#),
                 when 16#60C# .. 16#60F# => "hstateen" & Image (N - 16#60C#),
                 when 16#61C# .. 16#61F# => "hstateen" & Image (N - 16#61C#) & "h",
                 when 16#723# .. 16#73F# => "mhpmevent" & Image (N - 16#720#) & "h",
                 when 16#B03# .. 16#B1F# => "mhpmcounter" & Image (N - 16#B00#),
                 when 16#B83# .. 16#B9F# => "mhpmcounter" & Image (N - 16#B80#) & "h",
                 when 16#C03# .. 16#C1F# => "hpmcounter" & Image (N - 16#C00#),
                 when 16#C83# .. 16#C9F# => "hpmcounter" & Image (N - 16#C80#) & "h",
                 when others             => Hex (Word (N)));
   end Special;

   procedure System_Instructions is
      Number : constant Natural := Field (W, 20, 12);
      Name   : constant String := Special (Number);
      Operation : constant String := (case F3 mod 4 is when 1 => "w", when 2 => "s", when others => "c");
      Value  : constant String := (if F3 > 4 then Hex (Word (RS1)) else R (RS1));
      Suffix : constant String := (if F3 > 4 then "i" else "");
   begin
      if F3 = 0 then
         if F7 = 9 and then RD = 0 then
            Say (I, "sfence.vma", (if RS2 /= 0 then R (RS1) & ", " & R (RS2) elsif RS1 /= 0 then R (RS1) else ""));
         elsif RD = 0 and then RS1 = 0 then
            case Number is
               when 0       => Say (I, "ecall");
               when 1       => Say (I, "ebreak");
               when 16#102# => Say (I, "sret");
               when 16#105# => Say (I, "wfi");
               when 16#302# => Say (I, "mret");
               when 16#7B2# => Say (I, "dret");
               when others  => null;
            end case;
            if Number in 1 | 16#102# | 16#302# | 16#7B2# then
               I.Flow := Ends;
            end if;
         end if;
      elsif F3 = 4 then
         null;
      elsif W = 16#C000_1073# then
         Say (I, "unimp");
         I.Flow := Ends;
      elsif F3 = 2 and then RS1 = 0 then
         if Number in 16#C00# .. 16#C02# | 16#C80# .. 16#C82# then
            Say (I, "rd" & Name, R (RD));
         else
            Say (I, "csrr", R (RD) & ", " & Name);
         end if;
         Set (I, RD);
      elsif RD = 0 then
         Say (I, "csr" & Operation & Suffix, Name & ", " & Value);
      else
         Say (I, "csrr" & Operation & Suffix, R (RD) & ", " & Name & ", " & Value);
         Set (I, RD);
      end if;
   end System_Instructions;

begin
   if (W and 3) /= 3 then
      Compressed;
   else
      I.Length := 4;
      case Field (W, 2, 5) is
         when 16#00# =>
            if F3 not in 3 | 6 | 7 then
               Load ((case F3 is when 0 => "lb", when 1 => "lh", when 2 => "lw", when 4 => "lbu", when others => "lhu"),
                     RD, RS1, Low_12);
            end if;
         when 16#03# => Fences;
         when 16#04# => Immediate_Operation;
         when 16#05# | 16#0D# =>
            Say (I, (if Bit (W, 5) then "lui" else "auipc"), R (RD) & ", " & Hex (Bits (W, 12, 20)));
            Set (I, RD, Constant_Value, Amount => (W and 16#FFFF_F000#) + (if Bit (W, 5) then 0 else Address));
         when 16#08# =>
            if F3 < 3 then
               Store ((case F3 is when 0 => "sb", when 1 => "sh", when others => "sw"), RS2, RS1,
                      Signed (Bits (W, 7, 5) or Moved (25, 7, 5), 12));
            end if;
         when 16#0C# => Register_Operation;
         when 16#18# => Conditional;
         when 16#19# =>
            if F3 = 0 then
               Jump_Register (RD, RS1, Low_12);
            end if;
         when 16#1B# =>
            Jump (RD, Address
                  + Signed (Moved (21, 10, 1) or Moved (20, 1, 11) or (W and 16#F_F000#) or Moved (31, 1, 20), 21));
         when 16#1C# => System_Instructions;
         when others => null;
      end case;
   end if;

   --  zero stays zero.
   I.Written (0) := False;
   if I.To = 0 then
      I.Effect := Nothing;
   end if;
end RISC_V;
