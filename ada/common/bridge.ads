--  SPDX-License-Identifier: AGPL-3.0-or-later
--  How the page calls an Ada module; its other half is src/core/ada.js.
--  A module sets Handler while it is elaborated. A call has a name, a JSON value and bytes, and so has its answer.
--  An exception of the handler arrives in JavaScript as an Error with its message; the module goes on working.

with JSON;

package Bridge is

   type Byte is mod 2 ** 8;
   type Bytes is array (Positive range <>) of aliased Byte with Component_Size => 8;
   type Bytes_Access is access Bytes;
   No_Bytes : constant Bytes (1 .. 0) := [others => 0];

   type Handler_Access is access function (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value;
   Handler : Handler_Access;

   procedure Answer (Data : Bytes);             --  bytes that go back along with the JSON value

   function To_Bytes (S : String) return Bytes;
   function To_String (B : Bytes) return String;

private

   --  Room for a call: its name, its arguments and its bytes, one after the other
   function Room (Length : Integer) return Integer with Export, Convention => C, External_Name => "room";
   function Call (Name, Args, Data : Integer) return Integer with Export, Convention => C, External_Name => "call";     --  1 if it failed
   function Text_At return Integer with Export, Convention => C, External_Name => "text_at";
   function Text_Length return Integer with Export, Convention => C, External_Name => "text_length";
   function Data_At return Integer with Export, Convention => C, External_Name => "data_at";
   function Data_Length return Integer with Export, Convention => C, External_Name => "data_length";

end Bridge;
