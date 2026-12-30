--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Long_Texts;

package body Connections is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use Ada.Strings.Unbounded;
   use type JSON.Kinds;

   Max_Candidates : constant := 16;             --  addresses of one browser

   package Word_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   procedure Need (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Not_Usable with Message;
      end if;
   end Need;

   --  The parts of a line between blanks
   function Words (Line : String) return Word_Vectors.Vector is
      From : Positive := Line'First;
   begin
      return Result : Word_Vectors.Vector do
         for I in Line'Range loop
            if Line (I) = ' ' then
               if I > From then
                  Result.Append (Line (From .. I - 1));
               end if;
               From := I + 1;
            end if;
         end loop;
         if From <= Line'Last then
            Result.Append (Line (From .. Line'Last));
         end if;
      end return;
   end Words;

   function Starts (Line, Start : String) return Boolean is
     (Line'Length >= Start'Length and then Line (Line'First .. Line'First + Start'Length - 1) = Start);
   function Rest (Line, Start : String) return String is (Line (Line'First + Start'Length .. Line'Last));

   --  Characters allowed by RFC 8839: letters, digits, + and /; browsers also use - and _
   function Is_Secret (S : String; Least : Positive) return Boolean is
     (S'Length in Least .. 256 and then (for all C of S => C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '+' | '/' | '-'
                                         | '_' | '='));

   --  IPv4, IPv6 or a .local name. Only the characters are checked: they cannot start another field or line.
   function Is_Address (S : String) return Boolean is
     (S'Length in 3 .. 64 and then (for all C of S => C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '.' | ':' | '-'));

   function Is_Number (S : String) return Boolean is (S'Length in 1 .. 10 and then (for all C of S => C in '0' .. '9'));

   --  32 bytes, "AB:CD: .. :EF"
   function Is_Fingerprint (S : String) return Boolean is
     (S'Length = 95 and then (for all I in S'Range =>
        (if (I - S'First) mod 3 = 2 then S (I) = ':' else S (I) in '0' .. '9' | 'A' .. 'F')));

   --  Raises Not_Usable unless this is an essence as the specification describes it. RFC 8839 asks for at least 4
   --  characters of the name and 22 of the password.
   procedure Check (E : JSON.Value) is
      List : constant JSON.Value := E.Item (4);
   begin
      Need (E.Length = 4 and then Is_Secret (E.Item (1).Str, 4) and then Is_Secret (E.Item (2).Str, 22)
            and then Is_Fingerprint (E.Item (3).Str),
            "incomplete connection data");
      Need (List.Kind = JSON.Array_Kind and then List.Length in 1 .. Max_Candidates, "no address to connect to");
      for I in 1 .. List.Length loop
         Need (Is_Address (List.Item (I).Item (1).Str) and then List.Item (I).Item (2).Int in 1 .. 65_535
               and then Is_Number (List.Item (I).Item (3).Str)
               and then List.Item (I).Item (4).Str in "host" | "srflx", "an impossible address");
      end loop;
   end Check;

   --  Reads line by line. Check then sees whether all that is needed was there.
   function Essence (Description : String) return JSON.Value is
      Result, List : constant JSON.Value := JSON.New_Array;
      User, Password, Fingerprint : Unbounded_String;
      From : Positive := Description'First;

      procedure Read (Line : String) is
      begin
         if Starts (Line, "a=ice-ufrag:") then
            User := To_Unbounded_String (Rest (Line, "a=ice-ufrag:"));
         elsif Starts (Line, "a=ice-pwd:") then
            Password := To_Unbounded_String (Rest (Line, "a=ice-pwd:"));
         elsif Starts (Line, "a=fingerprint:sha-256 ") then
            Fingerprint := To_Unbounded_String (Rest (Line, "a=fingerprint:sha-256 "));
         elsif Starts (Line, "a=candidate:") then
            declare
               --  foundation, component, protocol, priority, address, port, "typ", type
               W : constant Word_Vectors.Vector := Words (Rest (Line, "a=candidate:"));
               C : constant JSON.Value := JSON.New_Array;
            begin
               if W.Last_Index >= 8 and then W (2) = "1" and then W (3) in "udp" | "UDP"
                 and then W (8) in "host" | "srflx"
                 and then Is_Number (W (6)) and then List.Length < Max_Candidates
               then
                  C.Append (JSON."+" (W (5)));
                  C.Append (JSON."+" (Integer'Value (W (6))));
                  C.Append (JSON."+" (W (4)));
                  C.Append (JSON."+" (W (8)));
                  List.Append (C);
               end if;
            end;
         end if;
      end Read;
   begin
      for I in Description'Range loop
         if Description (I) = ASCII.LF then
            Read (Description (From .. (if I > From and then Description (I - 1) = ASCII.CR then I - 2 else I - 1)));
            From := I + 1;
         end if;
      end loop;
      Result.Append (JSON."+" (To_String (User)));
      Result.Append (JSON."+" (To_String (Password)));
      Result.Append (JSON."+" (To_String (Fingerprint)));
      Result.Append (List);
      Check (Result);
      return Result;
   end Essence;

   --  Everything but the essence is the same for each data channel. "raddr 0.0.0.0 rport 0" stands for the address
   --  behind a "srflx" one: RFC 8839 asks for it, but it is not in the essence. The guest, who answers, is the
   --  active side that starts the DTLS handshake.
   function Description (Essence : JSON.Value; Offer : Boolean) return String is
      Result : Unbounded_String;
      procedure Put (Line : String) is
      begin
         Append (Result, Line & ASCII.CR & ASCII.LF);
      end Put;
      function Image (I : Integer) return String is (I'Image (2 .. I'Image'Last));
      List : constant JSON.Value := Essence.Item (4);
   begin
      Check (Essence);
      Put ("v=0");
      Put ("o=- 1 2 IN IP4 127.0.0.1");
      Put ("s=-");
      Put ("t=0 0");
      Put ("a=group:BUNDLE 0");
      Put ("m=application 9 UDP/DTLS/SCTP webrtc-datachannel");
      Put ("c=IN IP4 0.0.0.0");
      for I in 1 .. List.Length loop
         Put ("a=candidate:" & Image (I) & " 1 udp " & List.Item (I).Item (3).Str & " " & List.Item (I).Item (1).Str
              & " "
              & Image (List.Item (I).Item (2).Int) & " typ " & List.Item (I).Item (4).Str
              & (if List.Item (I).Item (4).Str = "srflx" then " raddr 0.0.0.0 rport 0" else ""));
      end loop;
      Put ("a=ice-ufrag:" & Essence.Item (1).Str);
      Put ("a=ice-pwd:" & Essence.Item (2).Str);
      Put ("a=fingerprint:sha-256 " & Essence.Item (3).Str);
      Put ("a=setup:" & (if Offer then "actpass" else "active"));
      Put ("a=mid:0");
      Put ("a=sctp-port:5000");
      Put ("a=max-message-size:262144");
      return To_String (Result);
   end Description;

   --  Goes through the UTF-8 character by character. Size is the length that the first byte announces. Whether the
   --  bytes after it are valid is not checked.
   function Shown_Name (Name : String) return String is
      Result : Unbounded_String;
      I      : Positive := Name'First;
      Count  : Natural := 0;
      Blank  : Boolean := False;                --  something hidden was passed since the last visible character
   begin
      while I <= Name'Last and then Count < 40 loop
         declare
            Size : constant Positive :=
              (case Character'Pos (Name (I)) is when 16#C0# .. 16#DF# => 2, when 16#E0# .. 16#EF# => 3,
               when 16#F0# .. 16#F7# => 4, when others => 1);
            Part : constant String := Name (I .. Integer'Min (Name'Last, I + Size - 1));
            function Bits (I : Positive) return Natural is (Character'Pos (Part (Part'First + I)) mod 64);
            Code : constant Natural :=              --  meaningful only if the character is complete
              (if Part'Length /= Size then 0
               else (case Size is
                        when 2 => Character'Pos (Part (Part'First)) mod 32 * 64 + Bits (1),
                        when 3 => (Character'Pos (Part (Part'First)) mod 16 * 64 + Bits (1)) * 64 + Bits (2),
                        when 4 => ((Character'Pos (Part (Part'First)) mod 8 * 64 + Bits (1)) * 64 + Bits (2)) * 64
                                  + Bits (3),
                        when others => Character'Pos (Part (Part'First))));

            --  Control characters, blanks of all kinds, fillers and marks without a shape, and what changes the
            --  direction; also bytes that begin no character, and with Code = 0 a character that is cut off
            Hidden : constant Boolean :=
              (Size = 1 and then Code >= 16#7F#)
              or else Code in 0 .. 16#20# | 16#7F# .. 16#A0# | 16#AD# | 16#34F# | 16#61C# | 16#115F# .. 16#1160#
                | 16#1680# | 16#17B4# .. 16#17B5# | 16#180B# .. 16#180F# | 16#2000# .. 16#200F# | 16#2028# .. 16#202F#
                | 16#205F# .. 16#206F# | 16#2800# | 16#3000# | 16#3164# | 16#FE00# .. 16#FE0F# | 16#FEFF# | 16#FFA0#
                | 16#FFF0# .. 16#FFFB# | 16#1_BCA0# .. 16#1_BCA3# | 16#1_D173# .. 16#1_D17A#
                | 16#E_0000# .. 16#E_0FFF#;
         begin
            if Hidden then
               Blank := Count > 0;
            else
               --  No room for both
               exit when Blank and then Count = 39;
               if Blank then
                  Append (Result, ' ');
                  Count := Count + 1;
                  Blank := False;
               end if;
               Append (Result, Part);
               Count := Count + 1;
            end if;
            I := I + Size;
         end;
      end loop;
      Need (Count > 0, "type a name");
      return To_String (Result);
   end Shown_Name;

end Connections;
