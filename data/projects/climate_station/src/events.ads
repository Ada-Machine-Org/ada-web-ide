pragma Ada_2012;

--  Log events. Only the number travels over the wire; the serial monitor
--  shows the name declared here.
with Machine.Log;

package Events
  with Pure, SPARK_Mode
is
   Measured      : constant Machine.Log.Event_Id := 16#1000#;
   Sensor_Lost   : constant Machine.Log.Event_Id := 16#1001#;
   Alarm_Raised  : constant Machine.Log.Event_Id := 16#1002#;
   Alarm_Cleared : constant Machine.Log.Event_Id := 16#1003#;
end Events;
