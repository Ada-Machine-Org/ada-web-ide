pragma Ada_2012;

with Events;

package body Climate.Alarm
  with SPARK_Mode
is
   use type Board.Env_Sensor.Celsius;

   Active : Boolean := False;

   function Is_Active return Boolean is (Active);

   procedure Update (Temperature : Celsius) is
   begin
      if not Active and then Temperature >= Threshold then
         Active := True;
         Board.Report (Events.Alarm_Raised);
      elsif Active and then Temperature <= Threshold - Clearance then
         Active := False;
         Board.Report (Events.Alarm_Cleared);
      end if;
   end Update;
end Climate.Alarm;
