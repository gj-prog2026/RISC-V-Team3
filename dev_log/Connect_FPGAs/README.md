# Linking Board C to Board B

> **Note:** the two boards are called B and C in this log:
>
> | Name in this log | What it is | Branch |
> |---|---|---|
> | **Board B** | the Linux core: RV32IMAF with MMU, booting Linux | `cpu/rv32imaf-linux` |
> | **Board C** | the microcontroller (MCU): RV32IMAF with GPIO, SEG7, SPI, PWM, watchdog | `cpu/rv32imaf-mcu` (this branch) |

Board C reads the DE10-Lite's accelerometer and sends the readings over a UART to Board B,
which runs Linux and shows them on `/dev/ttyS1`. This log covers the Board C side. To avoid
repeating it, the debugging runs are only summarised here; Board B's side (the second UART,
the device tree, the Linux runs) and the full debugging story are in the Board B log:
[Linking two FPGAs](https://github.com/gj-prog2026/RISC-V-Team3/blob/cpu/rv32imaf-linux/dev_log/Boot_Linux/README.md#linking-two-fpgas).

## What Board C sends

- Program: `fpga/programs/accel_uart.s`, stored in the MAX 10's internal flash, so Board C
  starts on its own from any 5 V supply (a power bank was used in the demo).
- It reads the ADXL345 over SPI (±2 g, 10-bit, 256 counts = 1 g), prints `ID=E5` once, then a
  line like `X=+0012 Y=-0005 Z=+0256` about twice a second.
- UART0, 8N1, divisor 7 at 12.5 MHz (about 111,600 baud). Board B uses the same clock and
  divisor for its 115200 setting, so the two match exactly.

## Wiring

| Board C | Board B | Used in the demo |
|---|---|---|
| D1 (UART0 TX, `PIN_AB6`) | D2 (UART1 RX, `PIN_AB7`) | yes |
| D0 (UART0 RX, `PIN_AB5`) | D3 (UART1 TX, `PIN_AB8`) | no: assigned on both boards, not tested |
| GND | GND | yes |

- D0–D3 are the Arduino header pins (`Arduino_IO0`–`IO3` in the DE10-Lite manual). 

- Only Board C -> Board B communication was tested, due to time contraints, but the return path is wired in the RTL and pin assignments of both boards, so two-way communication is possible.

To wire the boards, use the pin tables below (from the DE10-Lite user manual):

![DE10-Lite accelerometer (G-sensor) pins](datasheet_table/de10_lite_gsensors_pins_manual.png)
![DE10-Lite Arduino header pin assignments](datasheet_table/io_header_pin_assignments_datasheet.png)

## First integration: problems seen

1. **Characters lost, mostly the `Y=` part of each line.** Board C sent a character every
   ~1 ms, but Board B's UART1 holds only one received byte, and Linux is sometimes busy for
   longer than that, so the next byte overwrites the previous one before it is read.
   Evidence before the fix: [`putty_log/run11_putty.log`](putty_log/run11_putty.log) (9 Dec).
   **Fix on Board C:** a ~10 ms gap after each character (`li t3, 41600` in the delay loop,
   about 125,000 cycles at 12.5 MHz). The full analysis of why Linux is busy is in the
   Board B log linked above.
2. **Unplugging and replugging the TX wire:** I expected the readings to come back as soon as
   Board C's D1 was reconnected to Board B's D2, but they took a few minutes to return and
   then arrived in a fast burst. This was not investigated further. My guess is that it has
   the same root as problem 1: Board B handles received bytes too slowly, so data piles up
   on the Linux side and is released all at once. The cause is not confirmed.

## Result

- Board C on its own, readings in PuTTY: [video](../Peripherals/demo/demo_accel_reading_live_on_putty.mp4)
- Board C → Board B, readings in Linux following the tilt of Board C:
  [video](../Peripherals/demo/two_fpga_uart_accel_run.mp4)

The proper fix to prevent any older characters being overwritten by the newer one is to add a receive FIFO on Board B in the UART.
