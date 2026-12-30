--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Ordered_Maps;
with Ada.Strings.Unbounded;
with Ada_Names;
with Chip_Registers;
with Debug_Lines;
with Decoder;
with Interfaces;
with Long_Texts;

package body Listings with SPARK_Mode => Off is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Ada.Strings.Unbounded, Decoder, Interfaces, Program_Image;
   subtype Word is Program_Image.Word;
   subtype Half is Program_Image.Half;

   --  U+203A, between the names of a way
   Arrow : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#BA#);

   --  Names -----------------------------------------------------------------------------------------------------------

   --  What stands at an address: a name for people, and where it leads
   type Meaning is record
      Name : Unbounded_String;                              --  empty if nothing is known
      Sub  : Integer := None;                               --  index in Program_Image.Subprograms
      File, Line : Natural := 0;                            --  the declaration of a variable
   end record;

   function Plus (Distance : Word) return String is (if Distance = 0 then "" else "+" & Hex (Distance));

   --  Compilers name some constants themselves; those say nothing.
   function Object_Title (Name : String) return String is
      Ending : Natural := Name'Last;
   begin
      if Name'Length > 2 and then Name (Name'Last - 1 .. Name'Last) = "_E" then
         return Ada_Names.Title (Name (Name'First .. Name'Last - 2)) & "'Elaborated";
      end if;
      while Ending > Name'First and then Name (Ending) in '0' .. '9' loop
         Ending := Ending - 1;
      end loop;
      if Ending < Name'First or else Name (Ending) /= '.' then
         Ending := Name'Last + 1;
      end if;
      if Name'Length = 0 or else (for some C of Name (Name'First .. Ending - 1) => C = '.') then
         return "";
      end if;
      return Ada_Names.Title (Name);
   end Object_Title;

   function Code_At (Address : Word) return Meaning is
      H : constant Integer := Holder (Address);
   begin
      return M : Meaning do
         if H /= None and then Address - Subprograms (H).Address < Word (Integer'Max (1, Subprograms (H).Size)) then
            M.Sub := H;
            M.Name := To_Unbounded_String (Ada_Names.Title (To_String (Subprograms (H).Name))
                                           & Plus (Address - Subprograms (H).Address));
         end if;
      end return;
   end Code_At;

   --  A variable or a register of the chip. On AVR variables have other addresses in the file than in the processor.
   function Data_At (Address : Word) return Meaning is
      Memory   : constant Word := (if Processor = AVR then 16#80_0000# else 0);
      O        : constant Integer := Object_At (Address);
      Register : constant String := Chip_Registers.Name_At (Address - Memory);
   begin
      return M : Meaning do
         if O /= None then
            declare
               Title : constant String := Object_Title (To_String (Objects (O).Name));
            begin
               if Title'Length > 0 then
                  M.Name := To_Unbounded_String (Title & Plus (Address - Objects (O).Address));
               end if;
            end;
            for V of Debug_Lines.Variables loop
               if V.Address = Objects (O).Address then
                  M.File := V.File;
                  M.Line := V.Line;
               end if;
            end loop;
         elsif Register'Length > 0 then
            M.Name := To_Unbounded_String (Register);
         elsif Processor /= AVR then
            M.Name := To_Unbounded_String (Chip_Registers.Block_At (Address));
         end if;
      end return;
   end Data_At;

   --  A number that may be an address: only the start of a subprogram counts, with the bit for "Thumb" there.
   function Value_At (Value : Word) return Meaning is
      Address : constant Word := (if Processor = Thumb and then (Value and 1) = 1 then Value and not 1 else Value);
   begin
      if (Processor /= Thumb or else Address /= Value) and then Starting (Address) /= None
        and then Is_Code (Address) then
         return Code_At (Address);
      end if;
      return Data_At (Value);
   end Value_At;

   --  Known values ----------------------------------------------------------------------------------------------------

   --  What is known about the registers in front of an instruction, whichever way the program came there. On AVR each
   --  has one byte.
   type Fact is record
      Known : Boolean := False;
      Value : Word := 0;
   end record;
   type Facts is array (Register) of Fact;
   type State is record
      Reached : Boolean := False;
      Of_Register : Facts;
   end record;

   Nothing_Known : constant Facts := [others => <>];

   function Pair (F : Facts; Low : Register) return Fact
     is (if Low < 31 and then F (Low).Known and then F (Low + 1).Known
         then (True, F (Low).Value + 256 * F (Low + 1).Value) else (False, 0));

   --  The address an instruction uses that has one in a register
   function Address_Used (I : Instruction; F : Facts) return Fact is
      Base : constant Fact := (if Processor = AVR then Pair (F, I.Base) else F (I.Base));
   begin
      if not I.Based or else not Base.Known then
         return (False, 0);
      elsif Processor /= AVR then
         return (True, Base.Value + I.Offset);
      elsif I.Flow in Calls_Pointer | Jumps_Pointer then
         return (True, 2 * Base.Value);
      end if;
      return (True, 16#80_0000# + ((Base.Value + I.Offset) and 16#FFFF#));
   end Address_Used;

   --  The value an instruction leaves in register To, or the pair To
   function Result (I : Instruction; F : Facts) return Fact is
      From  : constant Fact := (if I.Pair then Pair (F, I.From) else F (I.From));
      Value : Word;
   begin
      case I.Effect is
         when Nothing        => return (False, 0);
         when Constant_Value => return (True, I.Amount);
         when Literal        => return (if Constant_At (I.Target, Value) then (True, Value) else (False, 0));
         when Sum            => return (if From.Known then (True, From.Value + I.Amount) else (False, 0));
         when Shift =>
            return (if From.Known then (True, Shift_Left (From.Value, Natural (I.Amount))) else (False, 0));
         when Sum_Of_Two =>
            return (if From.Known and then F (I.Other).Known then (True, From.Value + F (I.Other).Value)
                    else (False, 0));
      end case;
   end Result;

   --  Registers that a call may change, by the conventions of the processors
   function Lost (R : Register) return Boolean is
     (case Processor is
         when Thumb  => R in 0 .. 3 | 12 | 14,
         when AVR    => R in 0 | 18 .. 27 | 30 .. 31,
         when RISC_V => R in 1 | 5 .. 7 | 10 .. 17 | 28 .. 31);

   procedure Follow (I : Instruction; F : in out Facts) is
      New_Value : constant Fact := Result (I, F);
   begin
      for R in Register loop
         if I.Written (R) or else (I.Flow in Calls | Calls_Pointer and then Lost (R)) then
            F (R) := (False, 0);
         end if;
      end loop;
      if I.Effect /= Nothing and then New_Value.Known then
         if Processor /= AVR then
            F (I.To) := New_Value;
         else
            F (I.To) := (True, New_Value.Value and 255);
            if I.Pair then
               F (I.To + 1) := (True, Shift_Right (New_Value.Value, 8) and 255);
            end if;
         end if;
      end if;
   end Follow;

   --  Rows ------------------------------------------------------------------------------------------------------------

   function Describe (First, Last : Word; Title : String) return JSON.Value is

      type Row is record
         Address : Word;
         Data    : Boolean;                                 --  no instruction
         I       : Instruction;
      end record;
      package Row_Vectors is new Ada.Containers.Vectors (Positive, Row);
      Rows : Row_Vectors.Vector;

      package State_Vectors is new Ada.Containers.Vectors (Positive, State);
      States : State_Vectors.Vector;                        --  at the targets of jumps; Label has the index, or 0
      Slots  : constant Natural := Natural ((Last - First) / 2);
      Label  : Number_Vectors.Vector := Number_Vectors.To_Vector (0, Ada.Containers.Count_Type (Slots + 1));
      Certain : Boolean := True;                            --  every way into the code is known

      function Inside (Address : Word) return Boolean is (Address in First .. Last and then (Address and 1) = 0);
      function Slot (Address : Word) return Natural is (Natural ((Address - First) / 2));

      function Half_At (Address : Word) return Half
        is (if Address <= Last and then Is_Code (Address) then Code (Address) else 0);

      procedure Read_Rows is
         A : Word := First;
         R : Row;
      begin
         while A < Last loop
            R := (Address => A, Data => not Is_Code (A), I => <>);
            if not R.Data then
               R.I := Decode (Processor, A, Half_At (A), Half_At (A + 2));
               if R.I.Length = 4 and then not Is_Code (A + 2) then
                  R.I := (others => <>);                    --  cut off
               end if;
            elsif A mod 4 = 0 and then Last - A >= 3 and then not Is_Code (A + 2) then
               R.I.Length := 4;
            end if;
            Rows.Append (R);
            A := A + Word (R.I.Length);
         end loop;
      end Read_Rows;

      procedure Mark (Target : Word) is
      begin
         if Inside (Target) and then Label (Slot (Target)) = 0 then
            States.Append (State'(others => <>));
            Label (Slot (Target)) := States.Last_Index;
         end if;
      end Mark;

      --  Where an instruction of AVR goes that leaves out the next one
      function Behind (Next : Positive) return Word
        is (if Next < Rows.Last_Index then Rows (Next + 1).Address else Last + 1);

      procedure Find_Labels is
      begin
         for N in 1 .. Rows.Last_Index loop
            case Rows (N).I.Flow is
               when Branches | Jumps => Mark (Rows (N).I.Target);
               when Skips            => Mark (Behind (N + 1));
               when Jumps_Pointer    => Certain := False;
               when others           => null;
            end case;
         end loop;
      end Find_Labels;

      --  What is known at row N when nothing is said about the ways into the code: a call of RISC-V is a pair of
      --  "auipc" and "jalr", between which no jump leads.
      function Known_From_Pair (N : Positive) return Facts is
      begin
         return F : Facts := Nothing_Known do
            if Processor = RISC_V and then N > 1 and then not Rows (N - 1).Data and then Label (Slot (Rows (N).Address)) = 0
              and then To_String (Rows (N - 1).I.Name) = "auipc"
            then
               Follow (Rows (N - 1).I, F);
            end if;
         end return;
      end Known_From_Pair;

      --  Calls Visit for each row with what is known there. A target of jumps gets what all ways to it have in common.
      --  Returns whether one of them changed.
      function Pass (Visit : access procedure (N : Positive; F : Facts)) return Boolean is
         Now     : State := (True, Nothing_Known);
         Changed : Boolean := False;

         procedure Join (Target : Word) is
         begin
            if not Inside (Target) then
               return;
            end if;
            declare
               S : State renames States (Label (Slot (Target)));
            begin
               if not S.Reached then
                  S := Now;
                  Changed := True;
               else
                  for R in Register loop
                     if S.Of_Register (R).Known and then S.Of_Register (R) /= Now.Of_Register (R) then
                        S.Of_Register (R) := (False, 0);
                        Changed := True;
                     end if;
                  end loop;
               end if;
            end;
         end Join;
      begin
         if Processor = RISC_V then
            Now.Of_Register (0) := (True, 0);
         end if;
         for N in 1 .. Rows.Last_Index loop
            declare
               R : Row renames Rows (N);
               At_Label : constant Natural := Label (Slot (R.Address));
            begin
               if At_Label > 0 then
                  if Now.Reached then
                     Join (R.Address);
                  end if;
                  Now := States (At_Label);
               end if;
               if Visit /= null then
                  Visit (N, (if Certain and then Now.Reached then Now.Of_Register else Known_From_Pair (N)));
               end if;
               if Now.Reached and then not R.Data then
                  Follow (R.I, Now.Of_Register);
                  case R.I.Flow is
                     when Branches => Join (R.I.Target);
                     when Skips    => Join (Behind (N + 1));
                     when Jumps =>
                        Join (R.I.Target);
                        Now.Reached := False;
                     when Jumps_Pointer | Ends => Now.Reached := False;
                     when others => null;
                  end case;
               end if;
            end;
         end loop;
         return Changed;
      end Pass;

      --  Places -------------------------------------------------------------------------------------------------------

      --  A line of the source, within the copy of an inlined subprogram Who, or 0; From is the place of its call.
      type Place is record
         File, Line, Who, From : Natural := 0;
      end record;
      package Place_Vectors is new Ada.Containers.Vectors (Positive, Place);
      Places : Place_Vectors.Vector;
      Nearby : Debug_Lines.Piece_Vectors.Vector;            --  those of Pieces that matter here, by address
      Open   : Debug_Lines.Piece_Vectors.Vector;            --  those that hold the present address, the innermost last
      Behind_Open : Positive := 1;                          --  the first in Nearby that has not been in Open

      function "<" (L, R : Debug_Lines.Piece) return Boolean
        is (if L.First /= R.First then L.First < R.First else L.Level < R.Level);
      package Piece_Sorting is new Debug_Lines.Piece_Vectors.Generic_Sorting;

      --  In a large subprogram there are thousands, so they are looked up in a map.
      function "<" (L, R : Place) return Boolean is
        (if L.Line /= R.Line then L.Line < R.Line elsif L.File /= R.File then L.File < R.File
         elsif L.Who /= R.Who then L.Who < R.Who else L.From < R.From);
      package Place_Maps is new Ada.Containers.Ordered_Maps (Place, Positive);
      Numbers : Place_Maps.Map;

      function Number_Of (P : Place) return Positive is
         C : constant Place_Maps.Cursor := Numbers.Find (P);
      begin
         if Place_Maps.Has_Element (C) then
            return Place_Maps.Element (C);
         end if;
         Places.Append (P);
         Numbers.Insert (P, Places.Last_Index);
         return Places.Last_Index;
      end Number_Of;

      --  Brings Open to an address, which must not be lower than the one before. There may be thousands of pieces, so
      --  they are not all looked at for each instruction.
      procedure Move_To (Address : Word) is
         I : Natural;
      begin
         for N in reverse 1 .. Open.Last_Index loop
            if Open (N).Next <= Address then
               Open.Delete (N);
            end if;
         end loop;
         while Behind_Open <= Nearby.Last_Index and then Nearby (Behind_Open).First <= Address loop
            if Nearby (Behind_Open).Next > Address then
               I := Open.Last_Index;
               while I > 0 and then Open (I).Level > Nearby (Behind_Open).Level loop
                  I := I - 1;
               end loop;
               Open.Insert (I + 1, Nearby (Behind_Open));
            end if;
            Behind_Open := Behind_Open + 1;
         end loop;
      end Move_To;

      --  0: nothing is known. To be asked with ascending addresses.
      function Place_Of (Address : Word) return Natural is
         use Debug_Lines;
         Low    : Positive := 1;
         High   : Natural := Spans.Last_Index;
         Mid    : Positive;
         From, Who : Natural := 0;
         Known  : Boolean;                                  --  the line is
         Around : Piece_Vectors.Vector;                     --  copies with this address, the innermost last
      begin
         while Low <= High loop
            Mid := (Low + High) / 2;
            if Spans (Mid).First <= Address then
               Low := Mid + 1;
            else
               High := Mid - 1;
            end if;
         end loop;
         Known := High > 0 and then Address < Spans (High).Next and then Spans (High).Line > 0;
         Move_To (Address);
         Around := Open;

         --  The compiler counts instructions without a scope, such as those that save registers at the start of a
         --  subprogram, to the copy that follows. Their line tells: it is in the file of an outer one.
         if Known and then (for some P of Around => P.File = Spans (High).File) then
            while not Around.Is_Empty and then Around.Last_Element.What > 0
              and then Entities (Around.Last_Element.What).File /= Files (Spans (High).File)
            loop
               Around.Delete_Last;
            end loop;
         end if;
         for P of Around loop
            From := Number_Of ((P.File, P.Line, Who, From));
            Who := P.What;
         end loop;
         if Known then
            return Number_Of ((Spans (High).File, Spans (High).Line, Who, From));
         elsif Who > 0 then
            return Number_Of ((0, 0, Who, From));
         end if;
         return From;
      end Place_Of;

      --  Text ---------------------------------------------------------------------------------------------------------

      Answer : constant JSON.Value := JSON.New_Object;
      Listed : constant JSON.Value := JSON.New_Array;

      Groups : constant JSON.Value := JSON.New_Array;
      Group  : JSON.Value;                                  --  the last one, and what its rows have in common
      Common : Natural := 0;                                --  the place, as from Place_Of
      Is_Data : Boolean := False;

      --  Begins a new group with the next row. The way to an inlined subprogram begins with the outermost one.
      procedure Begin_Group (Place : Natural; Data : Boolean) is
         Chain : constant JSON.Value := JSON.New_Array;
         Way   : Unbounded_String;
         I     : Natural := Place;
      begin
         Common := Place;
         Is_Data := Data;
         Group := JSON.New_Object;
         Group.Set ("first", Listed.Length);
         if Data then
            Group.Set ("data", True);
         end if;
         while I > 0 loop
            Chain.Append (JSON."+" (I - 1));
            if Places (I).Who > 0 then
               Insert (Way, 1, " " & Arrow & " " & Ada_Names.Title (To_String (Debug_Lines.Entities (Places (I).Who).Name)));
            end if;
            I := Places (I).From;
         end loop;
         Group.Set ("chain", Chain);
         if Length (Way) > 0 then
            Group.Set ("through", Title & To_String (Way));
         end if;
         Groups.Append (Group);
      end Begin_Group;

      function Bytes_Of (R : Row) return String is
         S : Unbounded_String;
      begin
         for N in 0 .. R.I.Length / 2 - 1 loop
            declare
               H : constant Word := Word (Code (R.Address + 2 * Word (N)));
               function Two (B : Word) return String is (Hex (256 + B) (4 .. 5));
            begin
               Append (S, (if N = 0 then "" else " ") & Two (H and 255) & " " & Two (Shift_Right (H, 8)));
            end;
         end loop;
         return To_String (S);
      end Bytes_Of;

      procedure Tell (N : Positive; F : Facts) is
         R     : Row renames Rows (N);
         O     : constant JSON.Value := JSON.New_Object;
         Value : Word := 0;
         Used  : constant Fact := Address_Used (R.I, F);
         Left  : constant Fact := Result (R.I, F);
         M     : Meaning;
         Spot  : Natural := 0;

         procedure Set (Name : String; W : Word) is
         begin
            O.Set (Name, JSON.To_Value (JSON.Number (W)));
         end Set;
      begin
         Set ("at", R.Address);
         O.Set ("bytes", Bytes_Of (R));
         if not R.I.Known then
            if R.I.Length = 4 and then Constant_At (R.Address, Value) then
               O.Set ("name", ".word");
               M := Value_At (Value);
            else
               O.Set ("name", ".short");
               Value := Word (Code (R.Address));
            end if;
            O.Set ("operands", Hex (Value));
            O.Set ("data", True);
         else
            O.Set ("name", To_String (R.I.Name));
            O.Set ("operands", To_String (R.I.Operands));
            if R.I.Flow in Branches | Jumps | Calls or else (R.I.Targeted and then Processor = Thumb) then
               Set ("to", R.I.Target);
            end if;
            if R.I.Flow in Branches | Jumps | Calls then
               if R.I.Flow = Calls or else not Inside (R.I.Target) then
                  M := Code_At (R.I.Target);
               end if;
            elsif Used.Known and then R.I.Flow in Calls_Pointer | Jumps_Pointer then
               Value := (if Processor = Thumb then Used.Value and not 1 else Used.Value);
               Set ("to", Value);
               if R.I.Flow = Calls_Pointer or else not Inside (Value) then
                  M := Code_At (Value);
               end if;
            elsif Used.Known then
               M := Data_At (Used.Value);
            elsif R.I.Effect = Literal and then Left.Known then
               M := Value_At (Left.Value);
               if Length (M.Name) = 0 then
                  M.Name := To_Unbounded_String (Hex (Left.Value));
               end if;
            elsif R.I.Targeted and then Processor = AVR then
               M := Data_At (R.I.Target);
            elsif Left.Known and then Processor /= AVR and then not R.I.Targeted
              and then not (R.I.Effect = Sum and then R.I.Amount = 0) then
               M := Value_At (Left.Value);
            end if;
         end if;
         if R.I.Cycles > 0 then
            O.Set ("cycles", R.I.Cycles);
         end if;
         if Length (M.Name) > 0 then
            O.Set ("note", To_String (M.Name));
         end if;
         if M.Sub /= None then
            O.Set ("sub", M.Sub);
         elsif M.Line > 0 then
            O.Set ("file", M.File - 1);
            O.Set ("line", M.Line);
         end if;
         if not R.Data then
            Spot := Place_Of (R.Address);
         end if;
         if Groups.Length = 0 or else Spot /= Common or else R.Data /= Is_Data then
            Begin_Group (Spot, R.Data);
         end if;
         Group.Set ("last", Listed.Length);
         Listed.Append (O);
      end Tell;

      Files, Spots : JSON.Value;

      --  The index of a file in the answer, which gets it if it is new
      function Number_Of_File (Name : Unbounded_String) return Natural is
      begin
         for I in 1 .. Debug_Lines.Files.Last_Index loop
            if Debug_Lines.Files (I) = Name then
               return I - 1;
            end if;
         end loop;
         Debug_Lines.Files.Append (Name);
         Files.Append (JSON."+" (To_String (Name)));
         return Debug_Lines.Files.Last_Index - 1;
      end Number_Of_File;
   begin
      Read_Rows;
      Find_Labels;
      while Pass (null) loop
         null;
      end loop;
      for P of Debug_Lines.Pieces loop
         if P.First <= Last and then P.Next > First then
            Nearby.Append (P);
         end if;
      end loop;
      Piece_Sorting.Sort (Nearby);
      if Pass (Tell'Access) then
         raise Program_Error;                               --  the last pass before changed nothing
      end if;
      Files := JSON.New_Array;
      for F of Debug_Lines.Files loop
         Files.Append (JSON."+" (To_String (F)));
      end loop;
      Spots := JSON.New_Array;
      for P of Places loop
         declare
            O : constant JSON.Value := JSON.New_Object;
         begin
            if P.Line > 0 and then P.File > 0 then
               O.Set ("file", P.File - 1);
               O.Set ("line", P.Line);
            end if;
            if P.Who > 0 then
               O.Set ("who", Ada_Names.Title (To_String (Debug_Lines.Entities (P.Who).Name)));
               if Debug_Lines.Entities (P.Who).Line > 0 then
                  O.Set ("home", Number_Of_File (Debug_Lines.Entities (P.Who).File));
                  O.Set ("first", Debug_Lines.Entities (P.Who).Line);
               end if;
            end if;
            Spots.Append (O);
         end;
      end loop;
      Answer.Set ("rows", Listed);
      Answer.Set ("groups", Groups);
      Answer.Set ("places", Spots);
      Answer.Set ("files", Files);
      return Answer;
   end Describe;

end Listings;
