// SPDX-License-Identifier: AGPL-3.0-or-later
// What Ada Machine supports today: the data. The rules about them are in Ada (ada/language/targets.ads).
// Sources: ada-machine README §10 and TODO.md, Alire index of 2026-12-25.
import { language } from '../ada/syntax.js'

/** Runtime profiles, each a superset of the one before. */
export const PROFILES = [
  { id: 'light', name: 'light', note: 'No tasks, no exception propagation. Every target can run it.', adapters: ['machine_blocking', 'machine_async', 'machine_regmap'] },
  { id: 'light-tasking', name: 'light-tasking', note: 'Adds tasks, protected objects and Ada.Real_Time.', adapters: ['machine_tasking'] },
  { id: 'embedded', name: 'embedded', note: 'Adds exception propagation and finalization.', adapters: [] },
]
export const rank = id => PROFILES.findIndex(p => p.id === id)

/** Everything the IDE knows about a board. `sim` feeds the simulation: sizes in the order of magnitude of the cross-built spikes (ada-machine TODO.md #15). */
export const TARGETS = [
  {
    id: 'pico', name: 'Raspberry Pi Pico', short: 'Pico', mcu: 'RP2040', core: 'Cortex-M0+', hal: 'rp2040_hal', root: 'RP2040',
    flash: 2048 * 1024, ram: 256 * 1024, max: 'embedded', compiler: 'gnat_arm_elf 16.1.0',
    runtimes: { light: 'light_rp2040 16.1.0', 'light-tasking': 'light_tasking_rp2040 16.1.0', embedded: 'embedded_rp2040 16.1.0' },
    image: { type: 'UF2', how: 'Saved $. Hold BOOTSEL while plugging in the Pico, then copy the file to the drive RPI-RP2.' },
    serial: 'GP0/GP1 through a USB-serial adapter', baud: 115200,
    wiring: 'The Pico reports over its pins GP0 and GP1, not over its own USB port. Use a USB-serial adapter with 3.3 V: RX of the adapter to GP0, GND to GND.',
    link: { real: true, api: 'WebUSB', how: 'PICOBOOT', usb: '2e8a:0003', device: 'RP2 Boot', again: 'The Pico enters its bootloader only with BOOTSEL held, so that is needed for every upload.', hint: 'Hold BOOTSEL while plugging in the Pico.', hold: 'Hold BOOTSEL and plug in. The program on it is replaced' },
    sim: { flash: 9200, ram: 3400, perToken: 9, start: 25.3, phase: 0, steps: ['Enter PICOBOOT', 'Erase', 'Write', 'Reboot'] },
  },
  {
    id: 'uno', name: 'Arduino Uno R3', short: 'Uno', mcu: 'ATmega328P', core: 'AVR', hal: 'atmega328p_hal', root: 'ATmega328P',
    flash: 32256, ram: 2048, max: 'light', compiler: 'gnat_avr_elf 15.3.1', why: 'AVR has no tasking runtime',
    runtimes: { light: 'avrada_rts (fork)' }, image: { type: 'HEX', how: 'Saved $. Write it with: avrdude -p m328p -c arduino -P <port> -U flash:w:$' }, serial: 'USB', baud: 9600,
    link: { real: true, api: 'Web Serial', how: 'STK500v1', usb: '2341:0043', device: 'Arduino Uno', hint: 'Plug in the Uno. Its bootloader starts on its own.' },
    sim: { flash: 3100, ram: 310, perToken: 4.6, start: 24.6, phase: 2, steps: ['Reset over DTR', 'Sync with bootloader', 'Write', 'Verify'] },
  },
  {
    id: 'esp32c3', name: 'ESP32-C3 DevKit', short: 'ESP32-C3', mcu: 'ESP32-C3', core: 'RV32IMC', hal: 'esp32c3_hal', root: 'ESP32C3',
    flash: 4096 * 1024, ram: 256 * 1024, max: 'light-tasking', compiler: 'gnat_riscv64_elf 16.1.0', why: 'its only runtime with tasks is Jorvik on ESP-IDF', experimental: true,
    fixed: 'light-tasking',                      // the same tasking runtime under every profile
    runtimes: { light: 'espidf_gnat_runtime 0.3.0', 'light-tasking': 'espidf_gnat_runtime 0.3.0' }, serial: 'UART0 (GPIO20 and GPIO21)',
    // Without tasks a program needs no ESP-IDF: the boot ROM loads it into RAM, code and all, where it has 256 of the 400 KB (experiments/esp32c3).
    bare: 'light-rv32im 16.1.0',
    image: { type: 'BIN', how: 'Saved $. Write it with: esptool --chip esp32c3 write-flash 0x0 $' },
    link: { real: true, api: 'Web Serial', how: 'ROM loader', usb: '303a:1001', device: 'USB JTAG/serial debug unit', hint: 'Plug in the board through its USB port.' },
    sim: { flash: 168000, ram: 21000, perToken: 8, start: 25.3, phase: 0, steps: ['Connect to ROM loader', 'Erase', 'Write', 'Reset'] },
  },
]
export const target = id => TARGETS.find(t => t.id === id)

/** A few entries of the Alire community index that make sense on a microcontroller. */
export const INDEX = [
  { name: 'atomic', version: '1.1.0', description: 'Standalone Ada/SPARK bindings to GCC atomic built-ins', license: 'MIT' },
  { name: 'bbqueue', version: '1.0.0', description: 'DMA friendly lock-free BipBuffer', license: 'MIT' },
  { name: 'cobs', version: '1.1.0', description: 'Consistent Overhead Byte Stuffing (COBS) encoder/decoder', license: 'MIT' },
  { name: 'cortex_m', version: '1.1.0', description: 'Drivers for Cortex-M micro-controllers (NVIC, SysTick, etc.)', license: 'BSD-3-Clause', only: ['pico'], why: 'Cortex-M only' },
  { name: 'geste', version: '1.1.0', description: 'GEneric Sprite and Tile Engine', license: 'BSD-3-Clause' },
  { name: 'littlefs', version: '1.0.0', description: 'Ada/SPARK binding for the LittleFS flash embedded filesystem', license: 'BSD-3-Clause' },
  { name: 'tiny_text', version: '1.5.1', description: 'Low resolution bitmap font with a small memory footprint', license: 'MIT' },
  { name: 'usb_embedded', version: '1.0.1', description: 'An Ada USB stack for embedded devices', license: 'BSD-3-Clause' },
]

language.call('platform', { profiles: PROFILES.map(p => p.id), targets: TARGETS.map(({ id, name, short, hal, max, fixed }) => ({ id, name, short, hal, max, fixed })), index: INDEX.filter(c => c.only).map(({ name, only, why }) => ({ name, only, why })) })

/** Highest profile every selected target supports, and who limits it. */
export function profileLimit(ids) { const [max, by] = language.call('limit', ids); return { max, by: by && target(by) } }
export const clampProfile = (wanted, ids) => PROFILES[Math.min(rank(wanted), profileLimit(ids).max)].id
/** Profile the target itself offers when the project is built for `profile`. */
export const effective = (t, profile) => language.call('effective', [t.id, profile])
/** Crates a project gets without asking, given targets and profile. */
export const presetCrates = (ids, profile) => language.call('preset', [ids, profile])
