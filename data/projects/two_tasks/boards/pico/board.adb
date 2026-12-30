pragma Ada_2012;

with RP2040.GPIO;

package body Board
  with SPARK_Mode
is
   LED : constant RP2040.GPIO.Pin_Id := 25;

   procedure Setup is
   begin
      RP2040.GPIO.Configure (LED, RP2040.GPIO.Output);
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         RP2040.GPIO.Set_High (LED);
      else
         RP2040.GPIO.Set_Low (LED);
      end if;
   end Set_LED;
end Board;
