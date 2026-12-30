pragma Ada_2012;

--  What the on-board LED says to a person standing next to it.
package Signals
  with SPARK_Mode
is
   procedure Blink (Times : Positive; Period_Ms : Positive := 200);
end Signals;
