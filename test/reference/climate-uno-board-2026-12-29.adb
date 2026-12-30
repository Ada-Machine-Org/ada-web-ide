with ATmega328P.GPIO;
with System.GCC_Builtins;

package body Board
  with SPARK_Mode
is
   LED : constant ATmega328P.GPIO.Pin_Id := 5;   --  PB5, digital pin 13

   procedure Setup is
   begin
      ATmega328P.GPIO.Configure (LED, ATmega328P.GPIO.Output);
      ATmega328P.I2C.Enable ((Baud_Hz => 100_000));
      ATmega328P.USART0.Enable ((Baud_Hz => 9_600));
      ATmega328P.Clock.Enable;
      System.GCC_Builtins.Sei;   --  interrupts on: the clock needs its tick
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         ATmega328P.GPIO.Set_High (LED);
      else
         ATmega328P.GPIO.Set_Low (LED);
      end if;
   end Set_LED;

   procedure Timer0_Interrupt is
   begin
      ATmega328P.Clock.On_Tick;
   end Timer0_Interrupt;

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg) is
   begin
      if Machine.Log.Enabled (Machine.Log.Info) then
         Sink.Emit (Machine.Log.Info, Event, Value);
      end if;
   end Report;
end Board;
