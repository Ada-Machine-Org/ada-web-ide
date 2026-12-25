--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Programs for the ESP32-C3: the image its boot ROM starts, and the conversation with the serial loader in that ROM.
--  Written from Espressif's documentation: "Firmware Image Format" and "Serial Protocol" of esptool, and the
--  ESP32-C3 Technical Reference Manual. The page calls:
--    image (null, ELF file)          -> { size, entry, segments }, image for flash address 0
--    start ({ usb }, image)          -> a step; usb: the chip's own USB port, not a USB-serial adapter
--    next ({ ms, gone }, received)   -> a step; ms since the last one; gone: the port has disappeared
--  A step is { state, step, at, lines, wait, started, title, text } and bytes: set the lines { dtr, rts, ms }
--  one after the other, send the bytes, and call next with what arrives, or with nothing after `wait` ms,
--  until state is no longer "go".
package Esp is
   pragma Elaborate_Body;
end Esp;
