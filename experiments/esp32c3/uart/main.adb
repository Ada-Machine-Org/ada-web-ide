--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  Greets over UART0 and blinks. Stops if the ROM set the divider for the same speed differently.
--  Waits in one piece: Delay_Ms adds up waits of 1 ms, each a little too long, which shows in an emulator.
with Board;
with ESP32C3_PAC.UART0;
with ESP32C3.UART0;
with Interfaces; use Interfaces;

procedure Main is
   Of_ROM : constant Unsigned_32 := ESP32C3_PAC.UART0.UART_CLKDIV;

   procedure Put (S : String) is
   begin
      for C of S loop
         while not ESP32C3.UART0.Is_Tx_Ready loop
            null;
         end loop;
         ESP32C3.UART0.Put_Frame (Character'Pos (C));
      end loop;
   end Put;
begin
   Board.Setup;
   ESP32C3.UART0.Enable ((Baud_Hz => 115_200));
   if ESP32C3_PAC.UART0.UART_CLKDIV = Of_ROM then
      Put ("Hello from Ada on the ESP32-C3" & ASCII.CR & ASCII.LF);
      loop
         Board.Set_LED (True);
         Board.Delays.Delay_Us (100_000);
         Board.Set_LED (False);
         Board.Delays.Delay_Us (100_000);
      end loop;
   end if;
end Main;
