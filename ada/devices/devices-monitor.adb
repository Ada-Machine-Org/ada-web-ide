--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Characters.Handling;
with Bridge; use Bridge;
with Devices.Sessions;
with Event_Streams; use Event_Streams;

package body Devices.Monitor is

   type Stream_Access is access Stream;
   package All_Streams is new Devices.Sessions (Stream, Stream_Access);

   function Start (Args : JSON.Value) return Positive is
      Mode   : constant Modes := Modes'Value (Args.Str ("mode", "events"));
      Known  : constant JSON.Value := Args.Get ("known");
      Crates : constant JSON.Value := Args.Get ("crates");
      S      : constant Stream_Access := new Stream;
   begin
      Start (S.all, Mode,
             BME280 =>
               not Crates.Is_Null and then (for some I in 1 .. Crates.Length => Crates.Item (I).Str = "bme280"));
      if not Known.Is_Null then
         for I in 1 .. Known.Length loop
            Declare_Event (S.all, Event_Id'Mod (Known.Item (I).Int));
         end loop;
      end if;
      return All_Streams.Add (S);
   end Start;

   procedure Forget (Id : Natural) renames All_Streams.Forget;

   --  "Info"
   function Level_Name (Level : Levels) return String is
      Image : constant String := Level'Image;
   begin
      return Image (1) & Ada.Characters.Handling.To_Lower (Image (2 .. Image'Last));
   end Level_Name;

   function To_JSON (Row : Event_Streams.Row) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         case Row.Kind is
            when Event =>
               R.Set ("kind", "event");
               R.Set ("level", Level_Name (Row.Level));
               R.Set ("event", Integer (Row.Id));
               R.Set ("value", Integer (Row.Value));
               if Row.BME280 then
                  R.Set ("name", (case BME280_Events (Row.Id) is
                                     when 1 => "BME280.Ev_Wrong_Id",
                                     when 2 => "BME280.Ev_Bus_Fault",
                                     when 3 => "BME280.Ev_Timed_Out"));
               end if;
            when Text | Event_Streams.Bytes =>
               R.Set ("kind", (if Row.Kind = Text then "text" else "bytes"));
               R.Set ("text", Row.Text (1 .. Row.Length));
         end case;
      end return;
   end To_JSON;

   function Feed (Id : Natural; Quiet : Integer; Data : Bridge.Bytes) return JSON.Value is
      S     : Stream renames All_Streams.Get (Id).all;
      Rows  : constant JSON.Value := JSON.New_Array;
      Next  : Positive := Data'First;
      Row   : Event_Streams.Row;
      Found : Boolean;
   begin
      Pause (S, Quiet);
      loop
         Next_Row (S, Data, Next, Row, Found);
         exit when not Found;
         Rows.Append (To_JSON (Row));
      end loop;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("rows", Rows);
         R.Set ("pending", Pending (S));
      end return;
   end Feed;

end Devices.Monitor;
