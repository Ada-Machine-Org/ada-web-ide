pragma Ada_2012;

--  Blinks the on-board LED of every selected target.
with Board;

procedure Main
  with SPARK_Mode
is
   Period_Ms : constant := 500;
begin
   Board.Setup;

   loop
      Board.Set_LED (On => True);
      Board.Delays.Delay_Ms (Period_Ms);
      Board.Set_LED (On => False);
      Board.Delays.Delay_Ms (Period_Ms);
   end loop;
end Main;
