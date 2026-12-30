pragma Ada_2012;

with ATmega328P.GPIO;

package body Board
  with SPARK_Mode
is
   LED : constant ATmega328P.GPIO.Pin_Id := 5;   --  PB5, digital pin 13

   procedure Setup is
   begin
      ATmega328P.GPIO.Configure (LED, ATmega328P.GPIO.Output);
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         ATmega328P.GPIO.Set_High (LED);
      else
         ATmega328P.GPIO.Set_Low (LED);
      end if;
   end Set_LED;
end Board;
