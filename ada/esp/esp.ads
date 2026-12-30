--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Programs for the ESP32-C3: the image its boot ROM starts, and the conversation with the serial loader in that
--  ROM. Written from Espressif's documentation: "Firmware Image Format" and "Serial Protocol" of esptool, and the
--  ESP32-C3 Technical Reference Manual. Called by src/compiler/driver.js (image) and src/device/esp.js (the others).
--
--  Call    Arguments      Bytes      Answer                                           Errors
--  image   null           ELF file   { size, entry, segments }, image for flash       Not_Loadable;
--                                    address 0                                        Constraint_Error: cut off, its
--                                                                                     parts overlap, or > 128 MB
--  start   { usb }        image      a step; usb: the chip's own USB port, not a      Constraint_Error: no image, or
--                                    USB-serial adapter                               too large
--  next    { ms, gone }   received   a step; ms since the last one; gone: the port    Program_Error: no upload runs
--                                    has disappeared
--  Any other name raises Constraint_Error, "no call ...".
--
--  A step is an object and bytes: set the lines one after the other, send the bytes, and call next with what
--  arrives, or with nothing after `wait` ms, until state is no longer "go". Its members:
--     state     "go", "done" or "failed"
--     step      "Connect", "Erase", "Write", "Compare" or "Start"
--     at        the progress, 0.0 .. 1.0
--     lines     [{ dtr, rts, ms }]: set the lines like this, then wait ms; missing if they stay as they are.
--               Also with "failed", to start the program that is still on the board
--     wait      milliseconds
--     started   with "done": whether the board said that it starts the program
--     title     with "failed": what happened, in a few words
--     text      with "failed": what to do. With "done": a hint, if started is false
--     unfit     true with "failed" if this board will never take the program; else missing
--
--  What is decided about the bytes of a file or a board is proved to have no run-time error: Esp_Image, Esp_Loader and
--  Esp_Digests. This package is not in SPARK. It makes JSON and texts of their results, and holds the one upload.
--
--  In { size, entry, segments }, size is the length of the image in bytes, entry the address where the program begins,
--  and segments how many parts are loaded.
package Esp is
   pragma Elaborate_Body;

   --  The ELF file is no 32-bit RISC-V program, a part of it lies outside the RAM that the boot ROM can load or not at
   --  a multiple of 4, or it has no parts or more than 16
   Not_Loadable : exception;

end Esp;
