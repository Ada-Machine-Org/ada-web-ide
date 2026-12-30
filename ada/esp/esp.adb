--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Characters.Handling;
with Ada.Unchecked_Deallocation;
with Bridge; use Bridge;
with Esp_Image;
with Esp_Loader;
with Interfaces;
with JSON;

package body Esp is

   use type Byte;

   function Lower (S : String) return String renames Ada.Characters.Handling.To_Lower;

   -----------
   -- Image --
   -----------

   function Build (Elf : Bytes) return JSON.Value is
      procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

      --  not on the stack, which has 1 MB
      Image       : Bytes_Access;
      Length      : Natural;
      Entry_Point : Interfaces.Unsigned_32;
      Segments    : Natural;
      Result      : Esp_Image.Results;
   begin
      if Elf'Length > Esp_Image.Max_Elf then
         raise Constraint_Error with "the ELF file is too large";
      end if;
      Image := new Bytes (1 .. Elf'Length + Esp_Image.More);
      Esp_Image.Build (Elf, Image.all, Length, Entry_Point, Segments, Result);
      if Esp_Image."=" (Result, Esp_Image.Built) then
         Answer (Image (1 .. Length));
      end if;
      Free (Image);
      case Result is
         when Esp_Image.Built => null;
         when Esp_Image.Not_RISC_V =>
            raise Not_Loadable with "this is not a 32-bit RISC-V program";
         when Esp_Image.Outside_RAM =>
            raise Not_Loadable with "part of the program lies outside the RAM the boot ROM can load";
         when Esp_Image.Wrong_Count =>
            raise Not_Loadable with "an image has 1 to 16 segments, this program" & Segments'Image;
         when Esp_Image.Contradictory =>
            raise Constraint_Error with "the ELF file is cut off or contradicts itself";
      end case;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("size", Length);
         R.Set ("entry", JSON.To_Value (JSON.Number (Entry_Point)));
         R.Set ("segments", Segments);
      end return;
   end Build;

   -----------
   -- Texts --
   -----------

   By_Hand : constant String :=
     "Hold BOOT, press and let go of RESET, then let go of BOOT, and try again.";

   function Reason (Code : Byte) return String is
     (case Code is
         when 5      => "the board did not understand a message",
         when 6      => "the board could not do what it was told",
         when 7      => "data arrived damaged",
         when 8      => "the flash memory could not be written",
         when 9      => "the flash memory could not be read",
         when others => "the board reports error" & Code'Image);

   function Chip_Name (Number : Byte) return String is
     (case Number is
         when 2      => "an ESP32-S2",
         when 9      => "an ESP32-S3",
         when 12     => "an ESP32-C2",
         when 13     => "an ESP32-C6",
         when 16     => "an ESP32-H2",
         when others => "another chip (number" & Number'Image & ")");

   --  "Write"
   function Name (Stage : Esp_Loader.Stages) return String is
      Image : constant String := Stage'Image;
   begin
      return Image (1) & Lower (Image (2 .. Image'Last));
   end Name;

   function Title (Why : Esp_Loader.Failure) return String is
     (case Why.Kind is
         when Esp_Loader.None      => "",
         when Esp_Loader.No_Answer => "The ESP32-C3 does not answer",
         when Esp_Loader.Other_Chip | Esp_Loader.Unknown_Chip => "This is not an ESP32-C3",
         when Esp_Loader.Locked    => "This board is locked",
         when Esp_Loader.Silent | Esp_Loader.Refused => "The upload stopped",
         when Esp_Loader.Damaged   => "The program did not arrive intact");

   function Text (Why : Esp_Loader.Failure) return String is
     (case Why.Kind is
         when Esp_Loader.None         => "",
         when Esp_Loader.No_Answer    =>
           By_Hand & " If that does not help, look for another program or browser tab that uses the port, "
           & "and for a USB cable without data lines.",
         when Esp_Loader.Other_Chip   => "The board reports " & Chip_Name (Why.Code) & ". Nothing was written.",
         when Esp_Loader.Unknown_Chip => "The board does not say which chip it has. Nothing was written.",
         when Esp_Loader.Locked       =>
           "Its fuses are set so that it takes only signed or encrypted programs. Nothing was written.",
         when Esp_Loader.Silent       =>
           "At """ & Name (Why.Stage) & """: the board does not answer any more. " & By_Hand,
         when Esp_Loader.Refused      =>
           "At """ & Name (Why.Stage) & """: " & Reason (Why.Code) & ". Try again. " & By_Hand,
         when Esp_Loader.Damaged      =>
           "What the board holds differs from what was sent. Try again. If it stays like this, try another cable; "
           & "the flash memory may also be worn out.");

   ------------
   -- Upload --
   ------------

   type Upload_Access is access Esp_Loader.Upload;
   procedure Free is new Ada.Unchecked_Deallocation (Esp_Loader.Upload, Upload_Access);

   --  The one upload, null before the first Start
   Current : Upload_Access;

   --  The first 5 % are for connecting, the last 5 % for the restart.
   function Progress (S : Esp_Loader.Step) return JSON.Number is
      use type JSON.Number, Esp_Loader.Stages;
   begin
      return (if S.Stage = Esp_Loader.Start then 1.0
              else 0.05 + 0.9 * JSON.Number (S.Sent) / JSON.Number (S.Blocks));
   end Progress;

   --  As the answer of a call, with the bytes to send
   function To_JSON (S : Esp_Loader.Step) return JSON.Value is
      R : constant JSON.Value := JSON.New_Object;
   begin
      R.Set ("state", Lower (S.State'Image));
      R.Set ("step", Name (S.Stage));
      R.Set ("at", JSON.To_Value (Progress (S)));
      R.Set ("wait", S.Wait);
      case S.State is
         when Esp_Loader.Go => null;
         when Esp_Loader.Done =>
            R.Set ("started", S.Started);
            if not S.Started then
               R.Set ("text", (if S.Stuck then "The board is still in its loader. " else "")
                      & "Press RESET on the board if the program does not run.");
            end if;
         when Esp_Loader.Failed =>
            R.Set ("title", Title (S.Why));
            R.Set ("text", Text (S.Why)
                   & (if S.Count > 0 then " Press RESET if the program on the board does not run." else ""));
            if S.Why.Kind in Esp_Loader.Other_Chip | Esp_Loader.Unknown_Chip | Esp_Loader.Locked then
               R.Set ("unfit", True);
            end if;
      end case;
      if S.Count > 0 then
         R.Set ("lines", JSON.New_Array);
         for L of S.Lines (1 .. S.Count) loop
            declare
               Line : constant JSON.Value := JSON.New_Object;
            begin
               Line.Set ("dtr", L.DTR);
               Line.Set ("rts", L.RTS);
               Line.Set ("ms", L.Ms);
               R.Get ("lines").Append (Line);
            end;
         end loop;
      end if;
      if S.Length > 0 then
         Answer (S.Packet (1 .. S.Length));
      end if;
      return R;
   end To_JSON;

   function Start (Image : Bytes; Usb : Boolean) return JSON.Value is
      S : Esp_Loader.Step;
   begin
      if Image'Length < Esp_Loader.Image_Size'First or else Image (Image'First) /= Esp_Image.Magic then
         raise Constraint_Error with "this is not an image for the ESP32-C3";
      elsif Image'Length > Esp_Loader.Image_Size'Last then
         raise Constraint_Error with "the image is too large";
      end if;
      Free (Current);
      Current := new Esp_Loader.Upload (Image'Length);
      Esp_Loader.Start (Current.all, Image, Usb, S);
      return To_JSON (S);
   end Start;

   function Next (Received : Bytes; Elapsed : Natural; Gone : Boolean) return JSON.Value is
      S : Esp_Loader.Step;
   begin
      if Current = null or else not Esp_Loader.Is_Running (Current.all) then
         raise Program_Error with "no upload is running";
      end if;
      Esp_Loader.Next (Current.all, Received, Elapsed, Gone, S);
      return To_JSON (S);
   end Next;

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
   begin
      if Name = "image" then
         return Build (Data);
      elsif Name = "start" then
         return Start (Data, Usb => Args.Bool ("usb"));
      elsif Name = "next" then
         return Next (Data, Elapsed => Args.Int ("ms"), Gone => Args.Bool ("gone"));
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Handler := Handle'Access;
end Esp;
