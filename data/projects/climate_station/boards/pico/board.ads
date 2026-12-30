pragma Ada_2012;

--  Raspberry Pi Pico: BME280 on I2C0 (GP4/GP5), log on UART0 (GP0/GP1).
with Machine.Blocking.Delays, Machine.Blocking.I2C, Machine.Blocking.Log_Sink;
with Machine.Generic_Clock, Machine.I2C.Generic_Master;
with Machine.Log, Machine.Regmap.Generic_I2C_Binding;
with Machine.UART.Generic_Port;
with BME280;
with RP2040.Clock, RP2040.I2C0, RP2040.UART0;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   --  Wiring
   package Clock_Sig is new Machine.Generic_Clock
     (Ticks            => RP2040.Clock.Ticks,
      Ticks_Per_Second => RP2040.Clock.Ticks_Per_Second,
      Now              => RP2040.Clock.Now);

   package I2C0_Sig is new Machine.I2C.Generic_Master
     (Set_Target        => RP2040.I2C0.Set_Target,
      Can_Push          => RP2040.I2C0.Can_Push,
      Push_Write        => RP2040.I2C0.Push_Write,
      Push_Read_Request => RP2040.I2C0.Push_Read_Request,
      Can_Pop           => RP2040.I2C0.Can_Pop,
      Pop               => RP2040.I2C0.Pop);

   package UART0_Sig is new Machine.UART.Generic_Port
     (Frame       => RP2040.UART0.Frame,
      Is_Tx_Ready => RP2040.UART0.Is_Tx_Ready,
      Put_Frame   => RP2040.UART0.Put_Frame,
      Is_Rx_Ready => RP2040.UART0.Is_Rx_Ready,
      Get_Frame   => RP2040.UART0.Get_Frame);

   package Delays is new Machine.Blocking.Delays (Clock => Clock_Sig);
   package I2C is new Machine.Blocking.I2C (Port => I2C0_Sig, Clock => Clock_Sig);
   package Sink is new Machine.Blocking.Log_Sink (UART => UART0_Sig);

   package Regs is new Machine.Regmap.Generic_I2C_Binding
     (Bus => I2C.As_Signature, Device_Address => 16#76#);

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg);

   package Env_Sensor is new BME280
     (Regs => Regs.As_Device, Wait => Delays.As_Signature, Log_Event => Report);
end Board;
