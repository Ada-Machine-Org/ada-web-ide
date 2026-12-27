--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with JSON.Files;
with Kits;
with Long_Texts;
with Texts;                 use Texts;
with Tokens;                use Tokens;
with Unicode_Text;

package body Programs is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use JSON;

   Current : Tokens.Source;  --  kept only so that its lists need not be allocated anew

   function Lower (S : String) return String renames Unicode_Text.Lower;

   --  Token K in lower case, "" outside the text
   function Word (K : Integer) return String is
     (if K in 0 .. Count (Current) - 1 then Lower (Image (Current, K)) else "");

   -----------
   -- Files --
   -----------

   --  The parts of climate@pico#body. Board is empty if there is none.
   procedure Read_Document (Id : String; Name, Board : out Unbounded_String; Is_Spec : out Boolean) is
      Hash : constant Natural := Find (Id, "#", Id'First);
      Sign : constant Natural := Find (Id, "@", Id'First);
      Last : constant Integer := (if Sign > 0 then Sign else Hash) - 1;
   begin
      if Hash = 0
        or else Last < Id'First
        or else Id (Hash .. Id'Last) not in "#spec" | "#body"
        or else (Sign > 0
                 and then (Sign > Hash - 2 or else (for some C of Id (Sign + 1 .. Hash - 1) => not Is_Word (C))))
      then
         raise Constraint_Error with "no document " & Id;
      end if;
      Name := To_Unbounded_String (Id (Id'First .. Last));
      Board := To_Unbounded_String (if Sign > 0 then Id (Sign + 1 .. Hash - 1) else "");
      Is_Spec := Id (Hash .. Id'Last) = "#spec";
   end Read_Document;

   function Name_Of_Document (Id : String) return String is
      Name, Board : Unbounded_String;
      Is_Spec     : Boolean;
   begin
      Read_Document (Id, Name, Board, Is_Spec);
      return To_String (Name);
   end Name_Of_Document;

   --  The unit that starts is called Main, or else like the project.
   function Files (Args : JSON.Value) return JSON.Value is
      Docs    : constant JSON.Value := Args.Get ("docs");
      Wanted  : constant JSON.Value := Args.Get ("wanted");
      Project : constant String := Lower (Args.Str ("name"));
      List    : constant JSON.Value := New_Array;
      Absent  : constant JSON.Value := New_Array;
      Main    : JSON.Value;
   begin
      for I in 1 .. Docs.Length loop
         declare
            Id          : constant String := Docs.Item (I).Str;
            Name, Board : Unbounded_String;
            Is_Spec     : Boolean;
            One         : constant JSON.Value := New_Array;
         begin
            Read_Document (Id, Name, Board, Is_Spec);
            if Board = "" or else Board = Args.Str ("target") then
               One.Append (+Id);
               One.Append (+File_Name (To_String (Name), Is_Spec));
               List.Append (One);
               if not Is_Spec and then (Name = "main" or else (Main.Is_Null and then Name = Project)) then
                  Main := +Base (File_Name (To_String (Name), Is_Spec));
               end if;
            end if;
         end;
      end loop;
      for I in 1 .. Wanted.Length loop
         if not Holds (Args.Get ("here"), Wanted.Item (I).Str) and then not Holds (Args.Get ("known"), Wanted.Item (I).Str)
         then
            Absent.Append (Wanted.Item (I));
         end if;
      end loop;
      return R : constant JSON.Value := New_Object do
         R.Set ("files", List);
         R.Set ("main", Main);
         R.Set ("absent", Absent);
      end return;
   end Files;

   ------------
   -- Places --
   ------------

   --  The token of Current that covers a place, or the last one ahead of it. With -gnatW8 GNAT counts characters;
   --  tokens are found by bytes here.
   function Token_At (Text : String; Line, Column : JSON.Number) return Natural is
      I : Integer := Text'First;
      N : JSON.Number := 1.0;
   begin
      while N < Line and then I <= Text'Last loop
         if Text (I) = LF then
            N := N + 1.0;
         end if;
         I := I + 1;
      end loop;
      N := 1.0;
      while I <= Text'Last and then N < Column and then Text (I) /= LF loop
         I := I + 1;
         while I <= Text'Last and then Character'Pos (Text (I)) in 16#80# .. 16#BF# loop
            I := I + 1;
         end loop;
         N := N + 1.0;
      end loop;
      for K in reverse 0 .. Count (Current) - 1 loop
         if Current.List.Data (K).From <= I - Text'First then
            return K;
         end if;
      end loop;
      return 0;
   end Token_At;

   --  Where the project names a unit of this crate, or of one that needs it
   procedure Find_Use
     (Args : JSON.Value; Sources : Text_Maps.Map; Crate : String; File : out Unbounded_String; Tok : out Natural)
   is
      Crates : constant JSON.Value := Args.Get ("crates");
      List   : constant JSON.Value := Args.Get ("texts");

      function Is_Unit_Of_It (Spec : String) return Boolean is
        (for some I in 1 .. Crates.Length =>
           (Crates.Item (I).Str ("name") = Crate or else Holds (Crates.Item (I).Get ("requires"), Crate))
           and then Holds (Crates.Item (I).Get ("specs"), Spec));

   begin
      for I in 1 .. List.Length loop
         declare
            Name : constant String := List.Item (I).Item (1).Str;
         begin
            Read (Current, Sources (Name));
            for K in 0 .. Count (Current) - 1 loop
               if Word_At (Current, K) = K_With then
                  declare
                     Unit : Unbounded_String;
                     E    : Natural := K + 1;
                  begin
                     while E < Count (Current) and then Word_At (Current, E) not in Semicolon | Comma loop
                        Append (Unit, Word (E));
                        E := E + 1;
                     end loop;
                     if Is_Unit_Of_It (File_Name (To_String (Unit), Is_Spec => True)) then
                        File := To_Unbounded_String (Name);
                        Tok := K + 1;
                        return;
                     end if;
                  end;
               end if;
            end loop;
         end;
      end loop;
      File := To_Unbounded_String (Args.Str ("main") & ".adb");
      Tok := 0;
   end Find_Use;

   --  file "x.ads" not found
   function Is_Missing_File (Msg : String) return Boolean is
     (Is_At (Msg, "file """, Msg'First)
      and then Msg'Length > 17
      and then Is_At (Msg, """ not found", Msg'Last - 10)
      and then After_Visible (Msg, Msg'First + 6) > Msg'Last - 10);

   function Joined (List : JSON.Value) return String is
      R : Unbounded_String;
   begin
      for I in 1 .. List.Length loop
         Append (R, (if I = 1 then "" else ", ") & List.Item (I).Str);
      end loop;
      return To_String (R);
   end Joined;

   function Places (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
      Messages : constant JSON.Value := Args.Get ("messages");
      Sources  : constant Text_Maps.Map := To_Map (Args.Get ("texts"), Data);
      Main     : constant String := Args.Str ("main") & ".adb";
      Read_Of  : Unbounded_String;  --  the file whose tokens are in Current

      function Problem (M : JSON.Value) return JSON.Value is
         File     : constant String := M.Str ("file");
         Msg      : constant String := M.Str ("msg");
         Is_Error : constant Boolean := M.Str ("severity") = "error";
         P        : constant JSON.Value := New_Object;
         Targets  : constant JSON.Value := New_Array;
         Used_In  : Unbounded_String;
         Tok      : Natural;
      begin
         Targets.Append (Args.Get ("target"));
         P.Set ("severity", M.Get ("severity"));
         P.Set ("msg", Msg);
         P.Set ("code", "compiler");
         P.Set ("targets", Targets);
         if not M.Get ("rule").Is_Null then
            P.Set ("rule", M.Get ("rule"));
         end if;
         if M.Str ("crate") /= "" then
            if not Is_Error then
               return Null_Value;
            end if;
            Find_Use (Args, Sources, M.Str ("crate"), Used_In, Tok);
            Read_Of := Null_Unbounded_String;
            P.Set ("msg", "crate " & M.Str ("crate") & ": " & Msg);
            P.Set ("code", "crate-source");
            P.Set ("crate", M.Str ("crate"));
            P.Set ("file", To_String (Used_In));
            P.Set ("tok", Tok);
         elsif not Sources.Contains (File) then
            if not Is_Error then
               return Null_Value;
            end if;
            P.Set ("msg", File & ":" & JSON.Files.Image (M.Get ("line")) & ": " & Msg);
            P.Set ("file", Main);
            P.Set ("tok", 0);
         else
            if Args.Get ("absent").Length > 0 and then Is_Missing_File (Msg) then
               P.Set ("msg", Msg & ". The sources of " & Joined (Args.Get ("absent")) & " are not here");
            end if;
            if Read_Of /= File then
               Read (Current, Sources (File));
               Read_Of := To_Unbounded_String (File);
            end if;
            P.Set ("file", File);
            P.Set ("tok", Token_At (Sources (File), M.Get ("line").Num, M.Get ("col").Num));
         end if;
         return P;
      end Problem;

   begin
      return List : constant JSON.Value := New_Array do
         for I in 1 .. Messages.Length loop
            List.Append (Problem (Messages.Item (I)));
         end loop;
      end return;
   end Places;

   function Is_Tasking (Args : JSON.Value; Data : Bridge.Bytes) return Boolean is
   begin
      for Text of To_Map (Args.Get ("texts"), Data) loop
         Read (Current, Text);
         for K in 0 .. Count (Current) - 1 loop
            if Word_At (Current, K) in K_Task | K_Protected | K_Delay | K_Entry | K_Select
              or else (Word_At (Current, K + 1) = Dot
                       and then ((Word (K) = "ada"
                                  and then Word (K + 2)
                                           in "real_time" | "interrupts" | "synchronous_task_control"
                                            | "execution_time" | "task_identification")
                                 or else (Word (K) = "machine" and then Word (K + 2) = "tasking")))
            then
               return True;
            end if;
         end loop;
      end loop;
      return False;
   end Is_Tasking;

   --------------
   -- Problems --
   --------------

   function Merge (Args : JSON.Value) return JSON.Value is
      All_Of_Them : constant JSON.Value := New_Array;
      More        : constant JSON.Value := Args.Get ("more");

      Index       : Index_Maps.Map;  --  the first of each finding in All_Of_Them

      --  The same for the same finding. No document has an end of line in its name.
      function Key (P : JSON.Value) return String is
        (P.Str ("doc") & LF & JSON.Files.Image (P.Get ("tok")) & LF & P.Str ("severity") & LF & P.Str ("msg"));

      procedure Add (P : JSON.Value) is
      begin
         All_Of_Them.Append (P);
         if not Index.Contains (Key (P)) then
            Index.Insert (Key (P), All_Of_Them.Length);
         end if;
      end Add;

   begin
      for I in 1 .. Args.Get ("list").Length loop
         Add (Args.Get ("list").Item (I));
      end loop;
      return List : constant JSON.Value := New_Array do
         for I in 1 .. More.Length loop
            declare
               P     : constant JSON.Value := More.Item (I);
               Place : constant Natural := (if Index.Contains (Key (P)) then Index (Key (P)) else 0);
               New_T : constant JSON.Value := New_Array;
               One   : constant JSON.Value := New_Array;
            begin
               if Place = 0 then
                  Add (P);
               else
                  for T in 1 .. P.Get ("targets").Length loop
                     if not Holds (All_Of_Them.Item (Place).Get ("targets"), P.Get ("targets").Item (T).Str) then
                        New_T.Append (P.Get ("targets").Item (T));
                        All_Of_Them.Item (Place).Get ("targets").Append (P.Get ("targets").Item (T));
                     end if;
                  end loop;
               end if;
               One.Append (+(Place - 1));
               One.Append (New_T);
               List.Append (One);
            end;
         end loop;
      end return;
   end Merge;

   function Doubtful return JSON.Value is
     (Kits.List ("undefined no-member no-param missing-with range pure duplicate"));

   ------------
   -- Misfit --
   ------------

   --  How a subprogram is called in the source: Jobs.Bare for the symbol jobs__bareTKB, the body of a task. Overloaded
   --  ones and copies have a number at the end.
   function Ada_Name (Symbol : String) return String is
      S     : String renames Symbol
        (Symbol'First .. Symbol'Last - (if Symbol'Length >= 3 and then Is_At (Symbol, "TKB", Symbol'Last - 2) then 3 else 0));
      Start : Integer := S'Last + 1;
   begin
      while Start > S'First and then S (Start - 1) in '0' .. '9' loop
         Start := Start - 1;
      end loop;
      if Start <= S'Last and then Is_At (S, ".", Start - 1) then
         Start := Start - 1;
      elsif Start <= S'Last and then Is_At (S, "__", Start - 2) then
         Start := Start - 2;
      else
         Start := S'Last + 1;
      end if;
      return Name : String := Replaced (S (S'First .. Start - 1), "__", ".") do
         for I in Name'Range loop
            if Name (I) in 'a' .. 'z' and then (I = Name'First or else Name (I - 1) in '.' | '_') then
               Name (I) := Character'Val (Character'Pos (Name (I)) - 32);
            end if;
         end loop;
      end return;
   end Ada_Name;

   --  Under light-tasking only the start procedure is known to run on the stack of the main program; tasks bring their
   --  own, which count as RAM.
   function Misfit (Args : JSON.Value) return JSON.Value is
      Made     : constant JSON.Value := Args.Get ("made");
      Target   : constant JSON.Value := Args.Get ("target");
      Frames   : constant JSON.Value := Made.Get ("frames");
      Has_Tasks : constant Boolean := Made.Bool ("tasks");
      Flash    : constant JSON.Number := Made.Get ("flash").Num;
      RAM      : constant JSON.Number := Made.Get ("ram").Num;
      All_RAM  : constant JSON.Number := Target.Get ("ram").Num;
      Stack    : constant JSON.Number := (if Made.Get ("stack").Is_Null then 0.0 else Made.Get ("stack").Num);

      function Is_Start (Frame : JSON.Value) return Boolean is
        (Frame.Str ("name") = "main" or else Is_At (Frame.Str ("name"), "_ada_", 1));

      function Too_Much (What : String; Size, Room : JSON.Number) return JSON.Value is
        (+("The program needs " & In_Bytes (Size) & " of " & What & ". The " & Target.Str ("short") & " has "
           & In_Bytes (Room) & "."));

      Main, Frame : JSON.Value;
      Free, Size  : JSON.Number;
   begin
      if Flash > Target.Get ("flash").Num then
         return Too_Much ("flash", Flash, Target.Get ("flash").Num);
      elsif RAM > All_RAM then
         return Too_Much ("RAM", RAM, All_RAM);
      elsif Frames.Length = 0 then
         return Null_Value;
      end if;
      for I in 1 .. Frames.Length loop
         if Is_Start (Frames.Item (I)) then
            Main := Frames.Item (I);
            exit;
         end if;
      end loop;
      Frame := Frames.Item (1);
      Free := (if Made.Get ("stack").Is_Null then All_RAM - RAM else Stack);
      if Has_Tasks then
         if not Main.Is_Null and then Main.Get ("size").Num > Stack then
            Frame := Main;
         elsif not Is_Start (Frame) then
            Free := All_RAM;
         end if;
      end if;
      Size := Frame.Get ("size").Num;
      if Size <= Free then
         return Null_Value;
      end if;
      declare
         Name : constant String := (if Is_Start (Frame) then "The start procedure" else Ada_Name (Frame.Str ("name")));
      begin
         return
           +((if Name = "" then "One subprogram" else Name) & " needs " & In_Bytes (Size)
             & " of stack for its variables. The " & Target.Str ("short") & " has " & In_Bytes (Free)
             & " for the stack."
             & (if RAM + Size < All_RAM then " Declare large variables in a package instead." else ""));
      end;
   end Misfit;

end Programs;
