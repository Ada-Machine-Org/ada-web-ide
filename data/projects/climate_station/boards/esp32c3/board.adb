with ESP32C3.GPIO;

package body Board
  with SPARK_Mode
is
   LED : constant ESP32C3.Pin_Id := 8;
   CS_Pin_Id : constant ESP32C3.Pin_Id := 10;
   use type Machine.GPIO.Level;

   procedure Setup is
   begin
      ESP32C3.GPIO.Configure (LED, ESP32C3.GPIO.Output);
      ESP32C3.GPIO.Configure (CS_Pin_Id, ESP32C3.GPIO.Output);
      ESP32C3.GPIO.Set_High (CS_Pin_Id);   --  idle before the bus is touched
      ESP32C3.SPI2.Enable ((Divisor => 4, Mode => 0));
      ESP32C3.UART0.Enable ((Baud_Hz => 115_200));
   end Setup;

   procedure Set_LED (On : Boolean) is
   begin
      if On then
         ESP32C3.GPIO.Set_High (LED);
      else
         ESP32C3.GPIO.Set_Low (LED);
      end if;
   end Set_LED;

   procedure Set_CS (To : Machine.GPIO.Level) is
   begin
      if To = Machine.GPIO.High then
         ESP32C3.GPIO.Set_High (CS_Pin_Id);
      else
         ESP32C3.GPIO.Set_Low (CS_Pin_Id);
      end if;
   end Set_CS;

   protected body DMA_Handler is
      procedure On_Interrupt is
         Status : Machine.SPI.Transaction_Status;
      begin
         ESP32C3.SPI2.Handle_DMA_Interrupt (Status);
         DMA_SPI.Signal_Complete (Status);
      end On_Interrupt;
   end DMA_Handler;

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg) is
   begin
      if Machine.Log.Enabled (Machine.Log.Info) then
         Sink.Emit (Machine.Log.Info, Event, Value);
      end if;
   end Report;
end Board;
