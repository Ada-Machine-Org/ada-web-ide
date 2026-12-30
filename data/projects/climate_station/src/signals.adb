pragma Ada_2012;

with Board;

package body Signals
  with SPARK_Mode
is
   procedure Blink (Times : Positive; Period_Ms : Positive := 200) is
      Half : constant Positive := Integer'Max (1, Period_Ms / 2);
   begin
      for Pulse in 1 .. Times loop
         Board.Set_LED (On => True);
         Board.Delays.Delay_Ms (Half);
         Board.Set_LED (On => False);
         Board.Delays.Delay_Ms (Half);
      end loop;
   end Blink;
end Signals;
