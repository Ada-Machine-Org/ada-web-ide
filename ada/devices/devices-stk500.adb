--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Bridge; use Bridge;
with Devices.Sessions;
with STK500_Uploads; use STK500_Uploads;

package body Devices.STK500 is

   use type Byte;

   type Upload_Access is access Upload;
   package All_Uploads is new Devices.Sessions (Upload, Upload_Access);

   function Start (Image : Bytes) return Positive is
      U : constant Upload_Access := new Upload (Size_For (Image'Length));
   begin
      Load (U.all, Image);
      return All_Uploads.Add (U);
   end Start;

   procedure Forget (Id : Natural) renames All_Uploads.Forget;

   -----------
   -- Texts --
   -----------

   function Hex (B : Byte) return String is
      Digit : constant String := "0123456789ABCDEF";
   begin
      return [Digit (Natural (B / 16) + 1), Digit (Natural (B mod 16) + 1)];
   end Hex;

   function Title (Why : Failure) return String is
     (case Why.Kind is
         when None                          => "",
         when Too_Large | Too_Large_For_Old => "The program is too large",
         when Other_Chip                    => "This is not an Uno",
         when Never_Answered                => "The Uno does not answer",
         when Silent | Wrong_Answer         => "The upload stopped",
         when Damaged                       => "The program did not arrive intact");

   --  What is said when a program that was there has been overwritten
   function Gone (Left : Remains) return String is
     (case Left is
         when Untouched      => "",
         when Maybe_Replaced => " The new program may be on it already, but it has not passed the comparison.",
         when Overwritten    => " The program that was on it is gone, so it does nothing until an upload succeeds.");

   --  Size: of the program, in whole pages
   function Message (Why : Failure; Size : Positive) return String is
     (case Why.Kind is
         when None              => "",
         when Too_Large         =>
           "It needs" & Size'Image & " bytes, and the flash memory of the Uno has room for" & Integer'Image (Room)
           & ".",
         when Too_Large_For_Old =>
           "This board has the older bootloader, which leaves" & Integer'Image (Old_Room) & " bytes. The program needs"
           & Size'Image & ". Nothing was written.",
         when Other_Chip        =>
           "The board says its chip is " & Hex (Why.Chip (1)) & " " & Hex (Why.Chip (2)) & " " & Hex (Why.Chip (3))
           & ". The Uno has an ATmega328P, which is 1E 95 0F. Nothing was written.",
         when Never_Answered    =>
           "Its bootloader did not react on this port. Check that this is the port "
           & "of the Uno, and that nothing is connected to pins 0 and 1. Then try again.",
         when Silent            => "The Uno no longer answers. Check the cable, then try again." & Gone (Why.Left),
         when Wrong_Answer      => "The Uno gave a wrong answer. Check the cable, then try again." & Gone (Why.Left),
         when Damaged           =>
           "What the Uno holds differs from what was sent, so it was not started. Try again. "
           & "If it stays like this, its flash memory may be worn out." & Gone (Why.Left));

   function Step_Name (Stage : Stages) return String is
     (case Stage is
         when None    => "",
         when Connect => "Connect",
         when Write   => "Write",
         when Compare => "Compare",
         when Start   => "Start");

   ----------
   -- Next --
   ----------

   function Next (Id : Natural; Event : String; Data : Bytes) return JSON.Value is
      U : Upload renames All_Uploads.Get (Id).all;
      S : Step;
   begin
      Next (U,
            (if Event = "start" then Start elsif Event = "data" then STK500_Uploads.Data
             elsif Event = "quiet" then Quiet else Unknown),
            Data, S);
      return R : constant JSON.Value := JSON.New_Object do
         if S.Why.Kind /= None then
            declare
               E : constant JSON.Value := JSON.New_Object;
            begin
               E.Set ("title", Title (S.Why));
               E.Set ("message", Message (S.Why, U.Size));
               R.Set ("error", E);
            end;
         end if;
         if S.Baud > 0 then
            R.Set ("baud", S.Baud);
         end if;
         if S.Signals /= Unchanged then
            R.Set ("signals", S.Signals = High);
         end if;
         if S.Length > 0 then
            Answer (S.Packet (1 .. S.Length));
         end if;
         if S.Pause > 0 then
            R.Set ("pause", S.Pause);
         end if;
         if S.Wait > 0 then
            R.Set ("wait", S.Wait);
         end if;
         if S.Stage /= None then
            R.Set ("step", Step_Name (S.Stage));
            R.Set ("at", S.Progress);
         end if;
         if S.Done then
            R.Set ("done", True);
         end if;
      end return;
   end Next;

end Devices.STK500;
