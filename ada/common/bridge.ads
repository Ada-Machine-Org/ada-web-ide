--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

package Bridge is
   --  How the page calls an Ada module; its other half is src/core/ada.js. Every module (a folder of ada/ other than
   --  common, compiled to one file in wasm/) contains this package.
   --
   --  A call has a name, a JSON value and bytes; its answer has a JSON value and bytes. A module sets Handler while it
   --  is elaborated, which the page starts with adainit. One call then runs like this:
   --     1. JavaScript asks for Room and writes the name, the arguments as JSON in UTF-8, and the bytes there.
   --     2. Call parses the arguments and calls Handler, which returns a value and may pass bytes to Answer.
   --     3. JavaScript copies the text (Text_At, Text_Length) and the bytes (Data_At, Data_Length).
   --
   --  An exception of the handler arrives in JavaScript as an Error with its name (in upper case) and its message;
   --  the module goes on working.
   --  What the handler changed before the exception stays changed.

   type Byte is mod 2 ** 8;
   type Bytes is array (Positive range <>) of aliased Byte with Component_Size => 8;
   type Bytes_Access is access Bytes;
   No_Bytes : constant Bytes (1 .. 0) := [others => 0];

   type Handler_Access is access function (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value;
   --  Name is the name of the call. Args is null if the page gave none. Data has the bytes of the call; its bounds do
   --  not begin at 1, because it is a slice. It is valid only during the call: what is needed later has to be copied.

   Handler : Handler_Access;
   --  Set once, by the main package of the module

   procedure Answer (Data : Bytes);             --  bytes that go back along with the JSON value
   --  Data is copied. The last Answer of a call counts; without one, no bytes go back.

   function To_Bytes (S : String) return Bytes;
   function To_String (B : Bytes) return String;
   --  The same bytes as the other type, with bounds that begin at 1. Nothing is decoded.

private

   --  The functions that JavaScript calls. Addresses are offsets in the memory of the module, 0 for no bytes. They are
   --  valid until the next Room or Call.

   --  Room for a call: its name, its arguments and its bytes, one after the other
   function Room (Length : Integer) return Integer with Export, Convention => C, External_Name => "room";

   function Call (Name, Args, Data : Integer) return Integer with Export, Convention => C, External_Name => "call";     --  1 if it failed
   --  Name, Args and Data are the lengths of the three parts in bytes, whose sum is at most the Length given to Room.
   --  The text of the answer is JSON or, if the call failed, "EXCEPTION_NAME: message".

   function Text_At return Integer with Export, Convention => C, External_Name => "text_at";
   function Text_Length return Integer with Export, Convention => C, External_Name => "text_length";
   function Data_At return Integer with Export, Convention => C, External_Name => "data_at";
   function Data_Length return Integer with Export, Convention => C, External_Name => "data_length";

end Bridge;
