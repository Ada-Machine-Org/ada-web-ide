--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Exceptions;
with Ada.Unchecked_Deallocation;
with System.Storage_Elements;

package body Bridge is

   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

   --  What the last Room, Call and Answer have left for JavaScript. Each is freed when its successor is made, so
   --  between two calls the memory of one call stays in use.
   Input, Text, Data_Out : Bytes_Access;

   function Address (B : Bytes_Access) return Integer is
     (if B = null or else B'Length = 0 then 0 else Integer (System.Storage_Elements.To_Integer (B (B'First)'Address)));

   function To_Bytes (S : String) return Bytes is
   begin
      return B : Bytes (1 .. S'Length) do
         for I in B'Range loop
            B (I) := Character'Pos (S (S'First + I - 1));
         end loop;
      end return;
   end To_Bytes;

   function To_String (B : Bytes) return String is
   begin
      return S : String (1 .. B'Length) do
         for I in S'Range loop
            S (I) := Character'Val (B (B'First + I - 1));
         end loop;
      end return;
   end To_String;

   procedure Answer (Data : Bytes) is
   begin
      Free (Data_Out);
      Data_Out := new Bytes'(Data);
   end Answer;

   function Room (Length : Integer) return Integer is
   begin
      Free (Input);
      Input := new Bytes (1 .. Length);
      return Address (Input);
   end Room;

   function Call (Name, Args, Data : Integer) return Integer is
   begin
      Free (Text);
      Free (Data_Out);
      Text := new Bytes'(To_Bytes (JSON.Image (Handler
        (To_String (Input (1 .. Name)),
         (if Args = 0 then JSON.Null_Value else JSON.Parse (To_String (Input (Name + 1 .. Name + Args)))),
         Input (Name + Args + 1 .. Name + Args + Data)))));
      return 0;
   exception
      when E : others =>
         Free (Text);
         Text := new Bytes'(To_Bytes (Ada.Exceptions.Exception_Name (E) & ": " & Ada.Exceptions.Exception_Message (E)));
         return 1;
   end Call;

   function Text_At return Integer is (Address (Text));
   function Text_Length return Integer is (if Text = null then 0 else Text'Length);
   function Data_At return Integer is (Address (Data_Out));
   function Data_Length return Integer is (if Data_Out = null then 0 else Data_Out'Length);

end Bridge;
