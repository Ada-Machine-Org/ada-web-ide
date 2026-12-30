pragma Ada_2012;

--  Over-temperature alarm with hysteresis, so it does not flicker around the
--  threshold.
package Climate.Alarm
  with SPARK_Mode
is
   Threshold : constant Celsius := 28.0;
   Clearance : constant Celsius := 1.5;   --  must cool down this far to clear

   procedure Update (Temperature : Celsius);
   function Is_Active return Boolean;
end Climate.Alarm;
