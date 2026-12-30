--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  Uses seven crates of the Alire index and blinks if every one gives the published result.
with Interfaces;              use Interfaces;
with System.Storage_Elements; use System.Storage_Elements;
with Board;
with BLAKE2S;
with Chests.Ring_Buffers;
with COBS;
with Hex_Format_32;
with LibCRC.CRC_32bit;
with LibCRC.Generic_Nbit_CRCs.Bitwise;
with Octet_Arrays;
with Octets;
with SHA3;
with Xoshiro128;

procedure Main is
   subtype Octet is Octets.T;
   package Rings is new Chests.Ring_Buffers (Integer, 4);
   package CRC_32 is new LibCRC.CRC_32bit.Bitwise
     (Polynomial           => 16#04C1_1DB7#,
      Reflected_Polynomial => False,
      Seed                 => 16#FFFF_FFFF#,
      Final_XOR            => 16#FFFF_FFFF#,
      Reflect_Input        => True,
      Reflect_Output       => True);
   use type Xoshiro128.Unsigned_32;

   Text   : String := "123456789" with Volatile;
   Good   : Boolean := True;

   procedure Expect (OK : Boolean) is
   begin
      Good := Good and OK;
   end Expect;

   --  CRC-32 of "123456789", written as text
   procedure Check_CRC is
      Data : LibCRC.Byte_Array (1 .. 9);
   begin
      for I in Data'Range loop
         Data (I) := Character'Pos (Text (I));
      end loop;
      Expect (Hex_Format_32.Hex (CRC_32.Calculate (Data)) = "CBF43926");
   end Check_CRC;

   --  "abc", the example of FIPS 202 and of RFC 7693
   procedure Check_Hashes is
      Data   : SHA3.Byte_Array (0 .. 2);
      Parts  : Octet_Arrays.T (1 .. 3);
      Long   : SHA3.Byte_Array_32;
      Short  : BLAKE2S.Digest_Default_T;
   begin
      for I in 0 .. 2 loop
         Data (I) := Character'Pos (Text (1)) + Unsigned_8 (I) + 16#30#;
         Parts (I + 1) := Octet (Character'Pos (Text (1)) + 16#30# + I);
      end loop;
      SHA3.SHA3_256 (Data, Long);
      Expect (Long (0) = 16#3A# and then Long (1) = 16#98# and then Long (2) = 16#5D# and then Long (31) = 16#32#);
      BLAKE2S.Hash (Parts, 32, Short);
      Expect (Integer (Short (1)) = 16#50# and then Integer (Short (2)) = 16#8C#);
      Expect (Integer (Short (32)) = 16#82#);
   end Check_Hashes;

   --  Bytes with a zero between them, there and back
   procedure Check_Frame is
      Plain  : constant Storage_Array (1 .. 4) := [16#11#, 16#22#, 0, 16#33#];
      Frame  : Storage_Array (1 .. 8);
      Back   : Storage_Array (1 .. 8);
      Length : Storage_Count;
   begin
      COBS.Encode (Plain, Frame, Length);
      Expect (Length = 6 and then Frame (1 .. 5) = [3, 16#11#, 16#22#, 2, 16#33#]);
      COBS.Decode (Frame (1 .. Length), Back, Length);
      Expect (Length = 4 and then Back (1 .. 4) = Plain);
   end Check_Frame;

   --  The 1000th number of xoshiro128++ for the seed 12345
   procedure Check_Random is
      G : Xoshiro128.Generator;
      V : Xoshiro128.Unsigned_32 := 0;
   begin
      Xoshiro128.Reset (G, 12345);
      for K in 1 .. 1000 loop
         Xoshiro128.Next (G, V);
      end loop;
      Expect (V = 16#17400278#);
   end Check_Random;

   procedure Check_Ring is
      R : Rings.Ring_Buffer;
   begin
      for K in 1 .. 4 loop
         Rings.Append (R, K);
      end loop;
      Rings.Delete_First (R);
      Rings.Append (R, 5);
      Expect (Rings.Is_Full (R) and then Rings.First_Element (R) = 2 and then Rings.Last_Element (R) = 5);
   end Check_Ring;
begin
   Board.Setup;
   Check_CRC;
   Check_Hashes;
   Check_Frame;
   Check_Random;
   Check_Ring;
   if not Good then
      return;
   end if;
   loop
      Board.Set_LED (True);
      Board.Delays.Delay_Ms (250);
      Board.Set_LED (False);
      Board.Delays.Delay_Ms (250);
   end loop;
end Main;
