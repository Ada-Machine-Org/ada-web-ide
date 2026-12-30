pragma Ada_2012;

--  Reads a BME280 twice a second, reports over the serial port and raises an
--  alarm when it gets too warm. Everything here is portable: the wiring of
--  each target lives in its own variant of package Board.
with Board;
with Climate.Alarm;
with Events;
with Signals;

procedure Main
  with SPARK_Mode
is
   Now     : Climate.Reading;
   Healthy : Boolean;
begin
   Board.Setup;
   Climate.Start (Healthy);

   loop
      if Healthy then
         Climate.Measure (Now, Healthy);
      end if;

      if Healthy then
         Board.Report (Events.Measured, Climate.Centi_Degrees (Now));
         Climate.Alarm.Update (Now.Temperature);
         Signals.Blink (Times => (if Climate.Alarm.Is_Active then 3 else 1));
      else
         Board.Report (Events.Sensor_Lost);
         Signals.Blink (Times => 5);
         Climate.Start (Healthy);
      end if;

      Board.Delays.Delay_Ms (500);
   end loop;
end Main;
