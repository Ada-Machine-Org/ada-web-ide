--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Bridge; use Bridge;
with Devices.Sessions;
with Picoboot_Uploads; use Picoboot_Uploads;

package body Devices.Picoboot is

   type Session (Size : Natural) is limited record
      Upload   : Picoboot_Uploads.Upload (Size);
      Length   : Natural := 0;                  --  of the image, in bytes
      Room     : Natural := 0;
      Reported : Unbounded_String;              --  what the browser said, if that is why the upload fails
   end record;
   type Session_Access is access Session;

   package All_Sessions is new Devices.Sessions (Session, Session_Access);

   function Start (Image : Bytes; Room : Natural) return Positive is
      S : constant Session_Access := new Session (Size_For (Image'Length));
   begin
      S.Length := Image'Length;
      S.Room := Room;
      Load (S.Upload, Image, Room);
      return All_Sessions.Add (S);
   end Start;

   procedure Forget (Id : Natural) renames All_Sessions.Forget;

   -----------
   -- Texts --
   -----------

   function Step_Name (Stage : Stages) return String is
     (case Stage is
         when None    => "",
         when Connect => "Connect",
         when Erase   => "Erase",
         when Write   => "Write",
         when Compare => "Compare",
         when Start   => "Start");

   --  Number: of enum picoboot_status
   function Error_Text (Number : Byte) return String is
     (case Number is
         when 1 => "unknown command",
         when 2 => "wrong command length",
         when 3 => "wrong transfer length",
         when 4 => "address outside the memory",
         when 5 => "address not aligned",
         when 6 => "another program wrote at the same time",
         when 7 => "the board is restarting",
         when 8 => "unknown error",
         when others => "the Pico refused");

   function Without_Dot (S : String) return String is
     (if S'Length > 0 and then S (S'Last) = '.' then S (S'First .. S'Last - 1) else S);

   function Title (Why : Failure) return String is
     (case Why.Kind is
         when None        => "",
         when Too_Large   => "The program is too large",
         when Not_Started => "Written, but not started",
         when Stopped     => "The upload stopped",
         when Damaged     => "The program did not arrive intact");

   function Message (S : Session; Why : Failure) return String is
     (case Why.Kind is
         when None        => "",
         when Too_Large   => "It has" & S.Length'Image & " bytes, the flash memory" & S.Room'Image & ".",
         when Not_Started =>
           "The program is on the Pico, but it did not restart. Unplug it and plug it in again without BOOTSEL.",
         when Stopped     =>
           "At """ & Step_Name (Why.Stage) & """: "
           & (case Why.Cause is
                 when Refused   => Error_Text (Why.Code),
                 when Too_Short => "the Pico sent too little",
                 when Silent    => "the Pico does not answer",
                 when Reported  => Without_Dot (To_String (S.Reported)))
           & ". Hold BOOTSEL and plug in the Pico again.",
         when Damaged     =>
           "What the Pico holds differs from what was sent, so it was not started. Try again. "
           & "If it stays like this, its flash memory may be worn out or too small.");

   ----------
   -- Next --
   ----------

   function Next (Id : Natural; Event, Message : String; Data : Bytes) return JSON.Value is
      S : Session renames All_Sessions.Get (Id).all;
      T : Step;
      use type JSON.Number;
   begin
      if not Is_Undoing (S.Upload) then
         S.Reported := To_Unbounded_String (Message);
      end if;
      Next (S.Upload,
            (if Event = "start" then Start elsif Event = "ok" then Ok elsif Event = "stall" then Stall
             elsif Event = "silent" then Late else Gone),
            Data, T);
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("do", (case T.Action is
                          when Reset   => "reset",
                          when Reclaim => "reclaim",
                          when Send    => "out",
                          when Fetch   => "in",
                          when Status  => "status",
                          when Done    => "done",
                          when Failed  => "error"));
         case T.Action is
            when Send   => Answer (T.Packet (1 .. T.Length));
            when Fetch  => R.Set ("length", T.Length);
            when Failed =>
               declare
                  E : constant JSON.Value := JSON.New_Object;
               begin
                  E.Set ("title", Title (T.Why));
                  E.Set ("message", Picoboot.Message (S, T.Why));
                  R.Set ("error", E);
               end;
            when others => null;
         end case;
         if T.Undo then
            R.Set ("undo", True);
         end if;
         if T.Stage /= None then
            R.Set ("step", Step_Name (T.Stage));
            R.Set ("at", JSON.To_Value (JSON.Number (T.Sent) / JSON.Number (T.Whole)));
         end if;
      end return;
   end Next;

end Devices.Picoboot;
