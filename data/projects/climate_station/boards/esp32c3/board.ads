pragma Ada_2012;

--  ESP32-C3: BME280 on SPI2 (chip select GPIO10), log on UART0.
with Machine.Async.SPI;
with Machine.Blocking.Delays, Machine.Blocking.Log_Sink;
with Machine.Generic_Clock, Machine.Generic_Critical_Section;
with Machine.GPIO.Generic_Digital_Out;
with Machine.Log, Machine.Regmap.Generic_SPI_Binding;
with Machine.SPI.Generic_Chip_Select, Machine.SPI.Generic_Master;
with Machine.UART.Generic_Port;
with BME280;
with ESP32C3.Clock, ESP32C3.SPI2, ESP32C3.UART0;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   --  Wiring
   package Clock_Sig is new Machine.Generic_Clock
     (Ticks            => ESP32C3.Clock.Ticks,
      Ticks_Per_Second => ESP32C3.Clock.Ticks_Per_Second,
      Now              => ESP32C3.Clock.Now);
   package Delays is new Machine.Blocking.Delays (Clock => Clock_Sig);

   procedure Set_CS (To : Machine.GPIO.Level);
   package CS_Pin is new Machine.GPIO.Generic_Digital_Out (Set => Set_CS);
   package CS is new Machine.SPI.Generic_Chip_Select
     (Pin => CS_Pin, Polarity => Machine.SPI.Active_Low);

   package SPI2_Sig is new Machine.SPI.Generic_Master
     (Can_Push => ESP32C3.SPI2.Can_Push,
      Push     => ESP32C3.SPI2.Push,
      Can_Pop  => ESP32C3.SPI2.Can_Pop,
      Pop      => ESP32C3.SPI2.Pop);

   --  Waiting for a transfer moves its bytes, so no interrupt handler shares
   --  anything with it, and there is nothing to lock.
   type No_Mask is null record;
   function Enter return No_Mask is (null record);
   procedure Leave (Prev : No_Mask) is null;
   package Unlocked is new Machine.Generic_Critical_Section
     (Mask_State => No_Mask, Enter => Enter, Leave => Leave);
   package SPI is new Machine.Async.SPI
     (Port => SPI2_Sig, Critical => Unlocked);
   package Polled_SPI is new SPI.Generic_Await
     (Sleep_Until_Interrupt => SPI.On_Interrupt);

   package UART0_Sig is new Machine.UART.Generic_Port
     (Frame       => ESP32C3.UART0.Frame,
      Is_Tx_Ready => ESP32C3.UART0.Is_Tx_Ready,
      Put_Frame   => ESP32C3.UART0.Put_Frame,
      Is_Rx_Ready => ESP32C3.UART0.Is_Rx_Ready,
      Get_Frame   => ESP32C3.UART0.Get_Frame);

   package Sink is new Machine.Blocking.Log_Sink (UART => UART0_Sig);
   package Regs is new Machine.Regmap.Generic_SPI_Binding
     (Bus => Polled_SPI.As_Blocking, CS => CS);

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg);

   package Env_Sensor is new BME280
     (Regs => Regs.As_Device, Wait => Delays.As_Signature, Log_Event => Report);
end Board;
