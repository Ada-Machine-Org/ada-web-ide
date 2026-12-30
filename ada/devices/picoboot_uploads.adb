--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces; use Interfaces;

package body Picoboot_Uploads with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   Magic   : constant Unsigned_32 := 16#431F_D10B#;                  --  begins each command
   Flash   : constant Unsigned_32 := 16#1000_0000#;                  --  where the flash memory begins
   RAM_End : constant Unsigned_32 := 16#2004_2000#;                  --  the stack pointer that a restart asks for

   --  The top bit of a command means that data comes in
   Code : constant array (Commands) of Byte := [1, 2, 3, 5, 6, 16#84#];

   procedure Load (U : in out Upload; Image : Bytes; Room : Natural) is
   begin
      U.Image := [others => 16#FF#];
      U.Image (1 .. Image'Length) := Image;
      U.Length := Image'Length;
      U.Room := Room;
      U.Phase := Connect;
      U.Sector := 0;
      U.Command := Exclusive;
      U.Transfer := Preparing;
      U.Undo := False;
   end Load;

   -----------
   -- Steps --
   -----------

   function Stage (Phase : Phases) return Stages is
     (case Phase is
         when Connect | Leave_XIP          => Connect,
         when Erase_All                    => Erase,
         when Write_Rest | Write_First     => Write,
         when Compare_Rest | Compare_First => Compare,
         when Restart                      => Start);

   --  The part of the image that belongs to the sector
   function Part_Length (U : Upload) return Positive is
     (Natural'Min (Sector_Size, U.Size - U.Sector * Sector_Size))
   with
     Pre  => Is_Valid (U) and then U.Phase in Counted,
     Post => Part_Length'Result <= Sector_Size and then U.Sector * Sector_Size + Part_Length'Result <= U.Size;
   function Part (U : Upload) return Bytes is
     (U.Image (U.Sector * Sector_Size + 1 .. U.Sector * Sector_Size + Part_Length (U)))
   with
     Pre  => Is_Valid (U) and then U.Phase in Counted,
     Post => Part'Result'Length = Part_Length (U);

   --  V with its low byte first. At_Byte counts from 0, like the offsets in picoboot.h.
   procedure Put (B : in out Bytes; At_Byte : Natural; V : Unsigned_32)
   with Pre => B'First = 1 and then B'Last >= 32 and then At_Byte <= 28
   is
   begin
      for I in 0 .. 3 loop
         B (At_Byte + I + 1) := Byte (Shift_Right (V, 8 * I) and 16#FF#);
      end loop;
   end Put;

   --  The 32 bytes with which a command begins (struct picoboot_cmd), by their offsets:
   --     0 magic, 4 token, 8 command, 9 length of its arguments, 12 length of the data that follows, 16 the arguments.
   --  B counts from 1, so B (9) is the command. The arguments: 1 to shut out the USB drive (Exclusive); address and
   --  size (Erase, Write, Read); program counter, stack pointer and delay in ms (Reboot). There a program counter of 0
   --  means the usual start from the flash memory.
   procedure Send (U : in out Upload; Command : Commands; R : out Step)
   with
     Pre  => Is_Valid (U) and then (if Command in Read | Write then U.Phase in Counted),
     Post => Is_Valid (U) and then U.Phase = U.Phase'Old
   is
      At_Flash : constant Unsigned_32 := Flash + Unsigned_32 (U.Sector * Sector_Size);
      Length   : Natural := 0;                  --  of the data that goes along
   begin
      R := (Action => Send, Length => 32, others => <>);
      case Command is
         when Exclusive => R.Packet (17) := 1; R.Packet (10) := 1;
         when Exit_XIP  => null;
         when Erase     => Put (R.Packet, 16, At_Flash); Put (R.Packet, 20, Sector_Size); R.Packet (10) := 8;
         when Reboot    => Put (R.Packet, 20, RAM_End); Put (R.Packet, 24, 500); R.Packet (10) := 12;
         when Read | Write =>
            Length := Part_Length (U);
            Put (R.Packet, 16, At_Flash); Put (R.Packet, 20, Unsigned_32 (Length)); R.Packet (10) := 8;
      end case;
      Put (R.Packet, 0, Magic);
      Put (R.Packet, 4, U.Token);
      Put (R.Packet, 12, Unsigned_32 (Length));
      R.Packet (9) := Code (Command);
      U.Token := U.Token + 1;
      U.Command := Command;
      U.Transfer := Sending;
   end Send;

   --  How many sectors of all phases are done when the present one begins
   function Sent (U : Upload) return Natural is
     (case Counted'(U.Phase) is
         when Erase_All     => U.Sector,
         when Write_Rest    => Sectors (U) + (U.Sector - 1),
         when Compare_Rest  => 2 * Sectors (U) - 1 + (U.Sector - 1),
         when Write_First   => 3 * Sectors (U) - 2,
         when Compare_First => 3 * Sectors (U) - 1)
   with Pre => Is_Valid (U) and then U.Phase in Counted;

   --  Sends the command of the present phase for the present sector, and says how far the upload is
   procedure Begin_Phase (U : in out Upload; R : out Step)
   with Pre => Is_Valid (U), Post => Is_Valid (U)
   is
   begin
      Send (U, (case U.Phase is
                   when Connect                      => Exclusive,
                   when Leave_XIP                    => Exit_XIP,
                   when Erase_All                    => Erase,
                   when Write_Rest | Write_First     => Write,
                   when Compare_Rest | Compare_First => Read,
                   when Restart                      => Reboot), R);
      if U.Phase in Counted then
         R.Stage := Stage (U.Phase);
         R.Sent := Sent (U);
         R.Whole := 3 * Sectors (U);
      elsif U.Phase = Restart then
         R.Stage := Start;
         R.Sent := 1;
      end if;
   end Begin_Phase;

   --  A command has ended well: on to the next sector or, after the last one, to the next phase. The phases for the
   --  rest begin at sector 1. With one sector there is no rest: Erase_All, Write_First, Compare_First. An empty image
   --  only restarts the Pico.
   procedure Go_On (U : in out Upload; R : out Step)
   with Pre => Is_Valid (U) and then U.Transfer = Acknowledging and then not U.Undo, Post => Is_Valid (U)
   is
   begin
      if U.Phase = Restart then
         R := (Action => Done, others => <>);
         return;
      end if;
      U.Command := Exclusive;                   --  the last one has ended; Send sets the next one
      if U.Phase in Erase_All .. Compare_Rest and then U.Sector + 1 < Sectors (U) then
         U.Sector := U.Sector + 1;
      else
         U.Sector := 0;
         case U.Phase is
            when Connect =>
               U.Phase := Leave_XIP;
            when Leave_XIP =>
               U.Phase := (if Sectors (U) = 0 then Restart else Erase_All);
            when Erase_All =>
               U.Phase := (if Sectors (U) = 1 then Write_First else Write_Rest);
            when Write_Rest =>
               U.Phase := Compare_Rest;
            when Compare_Rest =>
               U.Phase := Write_First;
            when Write_First =>
               U.Phase := Compare_First;
            when Compare_First | Restart =>
               U.Phase := Restart;
         end case;
         if U.Phase in Write_Rest | Compare_Rest then
            U.Sector := 1;
         end if;
      end if;
      Begin_Phase (U, R);
   end Go_On;

   -------------
   -- Failure --
   -------------

   procedure Fail (Why : Failure; R : out Step) is
   begin
      R := (Action => Failed, Why => Why, others => <>);
   end Fail;

   --  The upload ends here. A first sector that was not found to be right is erased before that; the error is told
   --  whether or not that succeeds.
   --  Stuck: a command did not end, so the Pico takes no other one until its interface is reset.
   procedure Give_Up (U : in out Upload; Why : Failure; Stuck : Boolean; R : out Step)
   with Pre => Is_Valid (U), Post => Is_Valid (U)
   is
   begin
      if U.Phase not in Write_First | Compare_First then
         Fail (Why, R);
         return;
      end if;
      U.Undo := True;
      U.Why := Why;
      if Stuck then
         U.Transfer := Preparing;
         R := (Action => Reclaim, Undo => True, others => <>);
      else
         Send (U, Erase, R);
      end if;
   end Give_Up;

   --  What follows from a transfer that did not succeed
   procedure Take_Trouble (U : in out Upload; Cause : Causes; R : out Step; Code : Byte := 0)
   with Pre => Is_Valid (U), Post => Is_Valid (U)
   is
   begin
      if U.Undo then
         Fail (U.Why, R);
      elsif U.Phase = Connect and then not U.Second and then Cause /= Reported then
         --  An earlier upload may have left transfers that still wait. Closing the device drops them.
         U.Second := True;
         U.Transfer := Preparing;
         R := (Action => Reclaim, others => <>);
      elsif U.Phase = Restart then
         --  The board leaves the bus when it restarts, perhaps before its answer is through.
         if Cause = Reported then
            R := (Action => Done, others => <>);
         else
            Fail ((Kind => Not_Started, others => <>), R);
         end if;
      else
         Give_Up (U, (Kind => Stopped, Stage => Stage (U.Phase), Cause => Cause, Code => Code),
                  Stuck => Cause /= Reported, R => R);
      end if;
   end Take_Trouble;

   --  Data is struct picoboot_cmd_status: the token, then the number of the error (enum picoboot_status) as 32 bits
   function Error_Number (Data : Bytes) return Byte is
     (if Data'Length >= 8 and then Data (Data'First + 5) = 0 and then Data (Data'First + 6) = 0
        and then Data (Data'First + 7) = 0
      then Data (Data'First + 4) else 0);

   ---------------
   -- Transfers --
   ---------------

   --  Each command ends with an acknowledgement against the direction of its data
   procedure Acknowledge (U : in out Upload; R : out Step)
   with Pre => Is_Valid (U), Post => Is_Valid (U)
   is
   begin
      U.Transfer := Acknowledging;
      if U.Command = Read then
         R := (Action => Send, Length => 1, others => <>);           --  like picotool, not an empty packet
      else
         R := (Action => Fetch, Length => 64, others => <>);
      end if;
   end Acknowledge;

   --  The transfer that was asked for has ended well. Data is what came in.
   procedure Take_Success (U : in out Upload; Data : Bytes; R : out Step)
   with Pre => Is_Valid (U) and then U.Transfer /= Asking_Why, Post => Is_Valid (U)
   is
      subtype Wanted is Transfers range Preparing .. Acknowledging;
   begin
      case Wanted'(U.Transfer) is
         when Preparing =>
            Send (U, Exclusive, R);
         when Sending =>
            if U.Command = Read then
               U.Transfer := Reading;
               R := (Action => Fetch, Length => Part_Length (U), others => <>);
            elsif U.Command = Write then
               U.Transfer := Writing;
               R := (Action => Send, Length => Part_Length (U), others => <>);
               R.Packet (1 .. R.Length) := Part (U);
            else
               Acknowledge (U, R);
            end if;
         when Writing =>
            Acknowledge (U, R);
         when Reading =>
            if Data'Length /= Part_Length (U) then
               Take_Trouble (U, Too_Short, R);
            else
               U.Differs := Data /= Part (U);   --  looked at after the acknowledgement
               Acknowledge (U, R);
            end if;
         when Acknowledging =>
            if U.Command = Read and then U.Differs then
               U.Differs := False;
               Give_Up (U, (Kind => Damaged, others => <>), Stuck => False, R => R);
            elsif U.Undo then
               --  after a reset, what comes before an erase in every upload
               case U.Command is
                  when Exclusive => Send (U, Exit_XIP, R);
                  when Exit_XIP  => Send (U, Erase, R);
                  when others    => Fail (U.Why, R);
               end case;
            else
               Go_On (U, R);
            end if;
      end case;
   end Take_Success;

   procedure Next (U : in out Upload; Event : Events; Received : Bytes; R : out Step) is
   begin
      if Event = Start then
         if U.Length > U.Room then
            Fail ((Kind => Too_Large, others => <>), R);
         else
            R := (Action => Reset, Stage => Connect, others => <>);
         end if;
      elsif U.Transfer = Asking_Why then
         Take_Trouble (U, Refused, R, Code => (if Event = Ok then Error_Number (Received) else 0));
      else
         case Event is
            when Start | Ok => Take_Success (U, Received, R);
            when Stall =>
               U.Transfer := Asking_Why;
               R := (Action => Status, others => <>);
            when Late  => Take_Trouble (U, Silent, R);
            when Gone  => Take_Trouble (U, Reported, R);
         end case;
      end if;
   end Next;

end Picoboot_Uploads;
