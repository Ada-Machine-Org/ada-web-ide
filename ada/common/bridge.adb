--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Exceptions;
with Ada.Unchecked_Deallocation;
with CBOR;
with JSON.Wire;
with System.Storage_Elements;

package body Bridge is

   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

   --  What the last Room and Answer have left for JavaScript. Each is freed when its successor is made, so between two
   --  calls the memory of one call stays in use.
   Input, Data_Out : Bytes_Access;

   --  The answer. Its memory is used again by the next one, unless it is large.
   Result : CBOR.Buffer;
   Kept   : constant := 65_536;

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

   --  No call has a name as long as this. A longer one is refused here, because the handlers join it to their message,
   --  on the stack.
   Longest_Name : constant := 1_000;

   function Call (Name, Args, Data : Integer) return Integer is

      --  Args bytes of Input as a String that begins at 1, without copying them
      function Arguments return JSON.Value is
         Text : constant String (1 .. Args) with Import, Address => Input (Name + 1)'Address;
      begin
         return JSON.Wire.Read (Text);
      end Arguments;

   begin
      CBOR.Clear (Result, Kept);
      Free (Data_Out);
      if Name < 0 or else Args < 1 or else Data < 0 or else Long_Long_Integer (Name) + Long_Long_Integer (Args)
        + Long_Long_Integer (Data) > (if Input = null then 0 else Input'Length)
      then
         raise Constraint_Error with "a call that does not fit its room";
      elsif Name > Longest_Name then
         raise Constraint_Error with "no call has a name this long";
      end if;
      JSON.Wire.Write
        (Result,
         Handler (To_String (Input (1 .. Name)), Arguments, Input (Name + Args + 1 .. Name + Args + Data)));
      return 0;
   exception
      when E : others =>
         CBOR.Clear (Result, Kept);
         CBOR.Put (Result, Ada.Exceptions.Exception_Name (E) & ": " & Ada.Exceptions.Exception_Message (E));
         return 1;
   end Call;

   function Value_At return Integer is
     (if Result.Length = 0 then 0 else Integer (System.Storage_Elements.To_Integer (Result.Data (1)'Address)));
   function Value_Length return Integer is (Result.Length);
   function Data_At return Integer is (Address (Data_Out));
   function Data_Length return Integer is (if Data_Out = null then 0 else Data_Out'Length);

end Bridge;
