--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

--  How the page calls an Ada module; its other half is src/core/ada.js. Every module (a folder of ada/ other than
--  common, compiled to one file in wasm/) contains this package.
--
--  A call has a name, a JSON value and bytes; its answer has a JSON value and bytes. A module sets Handler while it
--  is elaborated, which the page starts with adainit. One call then runs like this:
--     1. JavaScript asks for Room and writes the name, the arguments as CBOR (see JSON.Wire), and the bytes there.
--     2. Call reads the arguments and calls Handler, which returns a value and may pass bytes to Answer.
--     3. JavaScript reads the value (Value_At, Value_Length) and copies the bytes (Data_At, Data_Length).
--
--  An exception of the handler arrives in JavaScript as an Error with its name (in upper case) and its message;
--  the module goes on working.
--  What the handler changed before the exception stays changed.
package Bridge is

   type Byte is mod 2 ** 8;
   type Bytes is array (Positive range <>) of aliased Byte with Component_Size => 8;
   type Bytes_Access is access Bytes;
   No_Bytes : constant Bytes (1 .. 0) := [others => 0];

   --  Name is the name of the call. Args is null if the page gave none. Data has the bytes of the call; its bounds do
   --  not begin at 1, because it is a slice. It is valid only during the call: what is needed later has to be copied.
   type Handler_Access is access function (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value;

   --  Set once, by the main package of the module
   Handler : Handler_Access;

   --  Bytes that go back along with the JSON value. Data is copied. The last Answer of a call counts; without one, no
   --  bytes go back.
   procedure Answer (Data : Bytes);

   --  The same bytes as the other type, with bounds that begin at 1. Nothing is decoded.
   function To_Bytes (S : String) return Bytes;
   function To_String (B : Bytes) return String;

private

   --  The functions that JavaScript calls. Addresses are offsets in the memory of the module, 0 for no bytes. They are
   --  valid until the next Room or Call.

   --  Room for a call: its name, its arguments and its bytes, one after the other
   function Room (Length : Integer) return Integer with Export, Convention => C, External_Name => "room";

   --  Returns 1 if it failed.
   --  Name, Args and Data are the lengths of the three parts in bytes, whose sum is at most the Length given to Room.
   --  Args is at least 1, because null takes a byte too.
   --  The answer is a value or, if the call failed, a text "EXCEPTION_NAME: message", both as CBOR.
   function Call (Name, Args, Data : Integer) return Integer with Export, Convention => C, External_Name => "call";

   function Value_At return Integer with Export, Convention => C, External_Name => "value_at";
   function Value_Length return Integer with Export, Convention => C, External_Name => "value_length";
   function Data_At return Integer with Export, Convention => C, External_Name => "data_at";
   function Data_Length return Integer with Export, Convention => C, External_Name => "data_length";

end Bridge;
