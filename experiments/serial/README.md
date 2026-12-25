# Experiment 3: upload to the Uno and the serial monitor, in emulators

`check.sh` runs the page's own code (`src/device/uno.js`, `serial.js`, `monitor.js` and the Ada module `devices`) against an Arduino Uno in [simavr](https://github.com/buserror/simavr). The emulated Uno starts one of three real bootloaders: optiboot as delivered on the Uno, a current optiboot, and the older ATmegaBOOT at 57600 baud. `uno-port.mjs` stands in for the browser's Web Serial, so **neither Chrome's serial access nor a real board is covered**.

Checked for each bootloader: what is in the flash memory afterwards is the image; the program starts and its events are decoded; an upload over a program that is talking works; after one that broke off, the half program does not run and the next upload works. For the Pico, the events that Climate Station prints in rp2040js are decoded, also when reading begins in the middle of one.

The bootloaders (GPL-2.0-or-later) are downloaded, not part of this repository. The emulated sensor is ada-machine's.
