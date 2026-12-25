--  ESP32-C3: BME280 on SPI2 (chip select GPIO10), log on UART0. This chip has
--  no Machine clock; time comes from the tasking runtime it always runs on.
with Machine.Blocking.Log_Sink;
with Machine.GPIO.Generic_Digital_Out;
with Machine.Log, Machine.Regmap.Generic_SPI_Binding;
with Machine.SPI.Generic_Chip_Select;
with Machine.Tasking.Delays, Machine.Tasking.Generic_DMA_SPI;
with Machine.UART.Generic_Port;
with BME280;
with ESP32C3.SPI2, ESP32C3.UART0;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   --  Wiring
   package Delays renames Machine.Tasking.Delays;

   procedure Set_CS (To : Machine.GPIO.Level);
   package CS_Pin is new Machine.GPIO.Generic_Digital_Out (Set => Set_CS);
   package CS is new Machine.SPI.Generic_Chip_Select
     (Pin => CS_Pin, Polarity => Machine.SPI.Active_Low);

   package DMA_SPI is new Machine.Tasking.Generic_DMA_SPI
     (Start_Transfer  => ESP32C3.SPI2.Start_Transfer,
      Cancel_Transfer => ESP32C3.SPI2.Cancel_Transfer,
      Read_Response   => ESP32C3.SPI2.Read_Response);

   package UART0_Sig is new Machine.UART.Generic_Port
     (Frame       => ESP32C3.UART0.Frame,
      Is_Tx_Ready => ESP32C3.UART0.Is_Tx_Ready,
      Put_Frame   => ESP32C3.UART0.Put_Frame,
      Is_Rx_Ready => ESP32C3.UART0.Is_Rx_Ready,
      Get_Frame   => ESP32C3.UART0.Get_Frame);

   package Sink is new Machine.Blocking.Log_Sink (UART => UART0_Sig);
   package Regs is new Machine.Regmap.Generic_SPI_Binding
     (Bus => DMA_SPI.As_Blocking, CS => CS);

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg);

   package Env_Sensor is new BME280
     (Regs => Regs.As_Device, Wait => Delays.As_Signature, Log_Event => Report);

   protected DMA_Handler is
      procedure On_Interrupt;
   end DMA_Handler;
end Board;
