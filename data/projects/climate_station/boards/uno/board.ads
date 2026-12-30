pragma Ada_2012;

--  Arduino Uno: BME280 on the TWI pins (A4/A5), log on the USB serial port.
with Machine.Blocking.Delays, Machine.Blocking.I2C, Machine.Blocking.Log_Sink;
with Machine.Generic_Clock, Machine.I2C.Generic_Master;
with Machine.Log, Machine.Regmap.Generic_I2C_Binding;
with Machine.UART.Generic_Port;
with BME280;
with ATmega328P.Clock, ATmega328P.I2C, ATmega328P.USART0;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   --  Timer 0 overflow drives ATmega328P.Clock.
   procedure Timer0_Interrupt
     with Export, External_Name => "__vector_16";
   pragma Machine_Attribute (Timer0_Interrupt, "signal");

   --  Wiring
   package Clock_Sig is new Machine.Generic_Clock
     (Ticks            => ATmega328P.Clock.Ticks,
      Ticks_Per_Second => ATmega328P.Clock.Ticks_Per_Second,
      Now              => ATmega328P.Clock.Now);

   package I2C_Sig is new Machine.I2C.Generic_Master
     (Set_Target        => ATmega328P.I2C.Set_Target,
      Can_Push          => ATmega328P.I2C.Can_Push,
      Push_Write        => ATmega328P.I2C.Push_Write,
      Push_Read_Request => ATmega328P.I2C.Push_Read_Request,
      Can_Pop           => ATmega328P.I2C.Can_Pop,
      Pop               => ATmega328P.I2C.Pop);

   package USART0_Sig is new Machine.UART.Generic_Port
     (Frame       => ATmega328P.USART0.Frame,
      Is_Tx_Ready => ATmega328P.USART0.Is_Tx_Ready,
      Put_Frame   => ATmega328P.USART0.Put_Frame,
      Is_Rx_Ready => ATmega328P.USART0.Is_Rx_Ready,
      Get_Frame   => ATmega328P.USART0.Get_Frame);

   package Delays is new Machine.Blocking.Delays (Clock => Clock_Sig);
   package I2C is new Machine.Blocking.I2C (Port => I2C_Sig, Clock => Clock_Sig);
   package Sink is new Machine.Blocking.Log_Sink (UART => USART0_Sig);

   package Regs is new Machine.Regmap.Generic_I2C_Binding
     (Bus => I2C.As_Signature, Device_Address => 16#76#);

   procedure Report
     (Event : Machine.Log.Event_Id;
      Value : Machine.Log.Arg := Machine.Log.No_Arg);

   package Env_Sensor is new BME280
     (Regs => Regs.As_Device, Wait => Delays.As_Signature, Log_Event => Report);
end Board;
