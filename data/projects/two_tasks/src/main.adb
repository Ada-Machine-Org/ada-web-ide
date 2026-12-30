pragma Ada_2012;

--  Two independent rhythms: Main blinks the LED, Heartbeat keeps the time.
--  Needs a tasking runtime, so 8-bit targets cannot join this project.
with Ada.Real_Time;
with Board;
with Heartbeat;

procedure Main is
   use type Ada.Real_Time.Time;

   Period : constant Ada.Real_Time.Time_Span := Ada.Real_Time.Milliseconds (250);
   Next   : Ada.Real_Time.Time := Ada.Real_Time.Clock;
begin
   Board.Setup;

   loop
      Board.Set_LED (On => Heartbeat.Is_Even);
      Next := Next + Period;
      delay until Next;
   end loop;
end Main;
