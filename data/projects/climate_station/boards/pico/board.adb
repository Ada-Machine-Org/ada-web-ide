pragma Ada_2012;

with RP2040.GPIO;

package body Board
  with SPARK_Mode
is
   LED : constant RP2040.GPIO.Pin_Id := 25;

   procedure Setup is
   begin
      RP2040.GPIO.Configure (LED, RP2040.GPIO.Output);
      RP2040.I2C0.Enable ((Baud_Hz => 400_000, SDA_Pin => 4, SCL_Pin => 5));
      RP2040.UART0.Enable ((Baud_Hz => 115_200, TX_Pin => 0, RX_Pin => 1));
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         RP2040.GPIO.Set_High (LED);
      else
         RP2040.GPIO.Set_Low (LED);
      end if;
   end Set_LED;

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg) is
   begin
      if Machine.Log.Enabled (Machine.Log.Info) then
         Sink.Emit (Machine.Log.Info, Event, Value);
      end if;
   end Report;
end Board;
