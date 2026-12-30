pragma Ada_2012;

--  Climate readings, smoothed over the last few samples.
with Machine.Log;
with Board;

package Climate
  with SPARK_Mode
is
   subtype Celsius is Board.Env_Sensor.Celsius;
   subtype Percent is Board.Env_Sensor.Percent_RH;

   type Reading is record
      Temperature : Celsius := 0.0;
      Humidity    : Percent := 0.0;
   end record;

   --  Bring up the sensor. Healthy is False when no BME280 answers.
   procedure Start (Healthy : out Boolean);

   --  Take one sample and return the smoothed reading.
   procedure Measure (Result : out Reading; Healthy : out Boolean);

   --  Hundredths of a degree, the form the serial log carries.
   function Centi_Degrees (Value : Reading) return Machine.Log.Arg;
end Climate;
