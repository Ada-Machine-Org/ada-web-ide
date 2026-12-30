pragma Ada_2012;

package body Climate
  with SPARK_Mode
is
   package Sensor renames Board.Env_Sensor;
   use type Sensor.Device_Status, Sensor.Celsius;

   Window_Size : constant := 4;

   type Window_Index is mod Window_Size;
   type Window is array (Window_Index) of Celsius;

   Recent : Window := (others => 0.0);
   Next   : Window_Index := 0;
   Primed : Boolean := False;   --  Recent holds real samples only once primed

   function Average (Samples : Window) return Celsius is
      Sum : Long_Integer := 0;   --  Integer is 16 bits wide on AVR
   begin
      for Sample of Samples loop
         Sum := Sum + Long_Integer (Sample / Celsius'(0.01));
      end loop;
      return Celsius'Small * Integer (Sum / Window_Size);
   end Average;

   procedure Start (Healthy : out Boolean) is
      Status : Sensor.Device_Status := Sensor.Ok;
   begin
      Primed := False;
      Sensor.Initialize (Status);
      Sensor.Configure (Status => Status);
      Healthy := Status = Sensor.Ok;
   end Start;

   procedure Measure (Result : out Reading; Healthy : out Boolean) is
      Status : Sensor.Device_Status := Sensor.Ok;
      Raw    : Sensor.Measurement;
   begin
      Result := (Temperature => 0.0, Humidity => 0.0);
      Sensor.Measure (Raw, Status);
      Healthy := Status = Sensor.Ok;
      if not Healthy then
         return;
      end if;

      if Primed then
         Recent (Next) := Raw.Temperature;
      else
         Recent := (others => Raw.Temperature);
         Primed := True;
      end if;
      Next := Next + 1;

      Result.Temperature := Average (Recent);
      Result.Humidity := Raw.Humidity;
   end Measure;

   function Centi_Degrees (Value : Reading) return Machine.Log.Arg is
     (Machine.Log.Arg'Mod (Integer (Value.Temperature / Celsius'(0.01))));
end Climate;
