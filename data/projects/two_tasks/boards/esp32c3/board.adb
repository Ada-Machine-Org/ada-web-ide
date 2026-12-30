pragma Ada_2012;

with ESP32C3.GPIO;

package body Board
  with SPARK_Mode
is
   LED : constant ESP32C3.Pin_Id := 8;

   procedure Setup is
   begin
      ESP32C3.GPIO.Configure (LED, ESP32C3.GPIO.Output);
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         ESP32C3.GPIO.Set_High (LED);
      else
         ESP32C3.GPIO.Set_Low (LED);
      end if;
   end Set_LED;
end Board;
