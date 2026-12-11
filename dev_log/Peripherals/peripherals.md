# Peripherals

The memory-mapped peripherals the CPU uses on the DE10-Lite ("board C"). Each one has its own dev log in a subfolder here. Shared pictures (datasheet tables) are in `images/`, and board demo videos are in `demo/`.

| Peripheral | Base address | What it does | Board pins | Dev log | Testbench |
|------------|--------------|--------------|------------|---------|-----------|
| UART (16550) | `0x10000000` | Serial console, 115200 8N1 | Arduino D1 = TX (`PIN_AB6`), D0 = RX (`PIN_AB5`) | [UART/uart.md](UART/uart.md) | 15/15 |
| SPI master | `0x10001000` | Talks to the ADXL345 accelerometer (mode 3) | `GSENSOR_*` (table below) | [SPI/README.md](SPI/README.md) | 13/13 |
| GPIO | `0x10002000` | 10 LEDs out, 10 switches and 2 keys in | `LEDR`, `SW`, `KEY` | [GPIO/README.md](GPIO/README.md) | 20/20 |
| SEG7 | `0x10003000` | Shows a 24-bit value as 6 hex digits | `HEX0`–`HEX5` | [SEG7/README.md](SEG7/README.md) | 21/21 |
| Watchdog | `0x10004000` | Times out unless software kicks it | none (`wdt_timeout` left unconnected on the board) | none yet | |
| PWM | `0x10005000` | Servo control (SG90), 20 ms period | Arduino IO2 (`PIN_AB7`) | [PWM/pwm.md](PWM/pwm.md) | 13/13 |

The CLINT (`0x02000000`) and PLIC (`0x0C000000`) also sit on the MMIO path but are interrupt controllers, not board I/O, so they aren't logged here.

## How they connect to the CPU

All of them are decoded in `rtl/top.sv` in the Memory stage:

- Each peripheral gets a **4 KB slot**: `DataPA_M[31:12] == 20'h1000N` selects peripheral `N`.
- Any hit sets `IsMmio_M`, so the access goes to the peripheral instead of the cache.
- The access happens once, on the cycle the instruction leaves Memory (`MmioAccess_M`), so a stalled load or store doesn't touch the device twice.
- `ReadData_M` is a mux that returns the selected peripheral's read data, or the cache data if none matched.

The SPI, GPIO, SEG7 and PWM blocks share one simple port:

| Signal | Direction | Meaning |
|--------|-----------|---------|
| `mmio_valid` | in | Access this cycle |
| `mmio_we` | in | 1 = write (`sw`), 0 = read (`lw`) |
| `mmio_size` | in | `funct3[1:0]`: `00` byte, `01` half, `10` word |
| `mmio_addr` | in | Address; `[3:2]` picks the register |
| `mmio_wdata` | in | Store data |
| `mmio_rdata` | out | Load data |
| `mmio_ready` | out | Same cycle as `mmio_valid` (no wait states) |
| `mmio_error` | out | Bad size or offset; not wired to a trap yet |

They accept **word accesses only** (`lw`/`sw`), and a bad access changes nothing.

## Board pins

Pins are set in `fpga/pins_board.qsf`, using the names in the DE10-Lite User Manual (see [References](#references)). The accelerometer pins used by the SPI master come from Table 3-13:

![DE10-Lite User Manual, Table 3-13: accelerometer pin assignments](images/de10_lite_gsensors_pins_manual.png)

| Signal | FPGA pin | SPI role |
|--------|----------|----------|
| `GSENSOR_SDI` | `PIN_V11` | MOSI (FPGA → sensor) |
| `GSENSOR_SDO` | `PIN_V12` | MISO (sensor → FPGA) |
| `GSENSOR_CS_N` | `PIN_AB16` | Chip select, active low |
| `GSENSOR_SCLK` | `PIN_AB15` | Serial clock |

The UART and PWM use the Arduino Uno header (Table 3-8):

![DE10-Lite User Manual, Table 3-8: Arduino Uno expansion header pin assignments](images/io_header_pin_assignments_datasheet.png)

| Signal | Header pin | FPGA pin | Used by |
|--------|------------|----------|---------|
| `UART_RXD` | Arduino_IO0 (RXD) | `PIN_AB5` | UART, data into the FPGA |
| `UART_TXD` | Arduino_IO1 (TXD) | `PIN_AB6` | UART, data out of the FPGA |
| `PWM_OUT` | Arduino_IO2 | `PIN_AB7` | PWM, servo signal |

All of these are 3.3-V LVTTL.

## Board test programs

Programs in `fpga/programs/` are built and loaded with `fpga/build.sh <program.s> --program`.

| Program | Exercises |
|---------|-----------|
| `board_c_io.s` | GPIO, SEG7, SPI: LEDs follow the switches, HEX5..4 = ADXL345 device ID (expect `E5`), HEX3..0 = a counter |
| `uart_hello.s` | UART + SEG7: prints `BOARD C UART OK n` every half second, line count on the display |
| `ram_test.s` | SDRAM: writes and reads back 4 KB; HEX = `600Dxx` on pass, `BADnnn` on fail |
| `pwm_sweep.s` | PWM + SEG7: servo sweep, video in [PWM/pwm.md](PWM/pwm.md#stage-7-fpga-demo-servo-sweep) |
| `accel_uart.s` | SPI + UART + SEG7: live accelerometer readings in a terminal, see [below](#board-demo-accelerometer-over-uart) |

## Connecting the UART to a PC

The UART is read on a PC with an **FTDI TTL-234X-3V3** USB-to-serial cable. The 3V3 version matches the board's 3.3-V LVTTL pins. Its wire colours come from the cable datasheet (see [References](#references)):

![FTDI TTL-234X datasheet, Table 4.1: cable signal descriptions and wire colours](images/ttl_234x_3v3_wires_encoding.png)

TX and RX cross over: each side's transmit goes to the other side's receive.

| Cable wire | Cable signal | Board pin | FPGA signal |
|------------|--------------|-----------|-------------|
| Orange | TXD (out of the cable) | Arduino IO0 (`PIN_AB5`) | `UART_RXD` |
| Yellow | RXD (into the cable) | Arduino IO1 (`PIN_AB6`) | `UART_TXD` |
| Black | GND | Arduino header GND | ground |
| Red | VCC (+5 V out) | not needed, the board has its own power | |
| Brown / Green | CTS# / RTS# | not used (no flow control) | |

On the PC, open the cable's COM port in a serial terminal (PuTTY) at **115200 baud, 8 data bits, no parity, 1 stop bit, no flow control**. The CPU sets the divisor to 7 (12.5 MHz / (16 × 7) ≈ 111 600 baud), which is within about 3% of 115200, close enough for the receiver.

## Board demo: accelerometer over UART

`fpga/programs/accel_uart.s` uses three peripherals at once: SPI to read the ADXL345, UART to print the readings, and SEG7 to show them on the board.

```bash
cd fpga
./build.sh programs/accel_uart.s --program
```

What the program does:

1. Sets up the UART: LCR = `0x83` (divisor latch on), DLL = 7, DLM = 0, then LCR = `0x03` (8N1).
2. Sets up the ADXL345 over SPI: DATA_FORMAT (`0x31`) = `0x00` (4-wire SPI, ±2 g, 10-bit), then POWER_CTL (`0x2D`) = `0x08` (start measuring).
3. Reads DEVID (`0x00`) and prints `ID=E5` once.
4. Loops about 4 times a second:
   - reads the 6 data bytes from DATAX0 (`0x32`) in one multi-byte transfer (command `0xF2` = read + multi-byte + `0x32`)
   - sign-extends X, Y and Z from 16 bits
   - prints `X=+0012 Y=-0005 Z=+0256` (raw counts, 256 counts ≈ 1 g)
   - shows the device ID on HEX5..4 and raw Z on HEX3..0

Result: PuTTY shows `ID=E5`, then a new X/Y/Z line about every quarter second. Tilting the board moves the 1 g reading (about 256 counts) between the axes, and the 7-segment display follows Z.

<video src="demo/demo_accel_reading_live_on_putty.mp4" controls width="480"></video>

If the video doesn't play inline: [demo_accel_reading_live_on_putty.mp4](demo/demo_accel_reading_live_on_putty.mp4)

The servo sweep demo video is in the PWM log: [demo/servo_sweep_test_microcontroller_cpu.mp4](demo/servo_sweep_test_microcontroller_cpu.mp4), described in [PWM/pwm.md](PWM/pwm.md#stage-7-fpga-demo-servo-sweep).

---

## References

- DE10-Lite User Manual (Table 3-8 Arduino Uno header pins, Table 3-13 accelerometer pins): <https://www.mouser.com/datasheet/2/598/DE10_Lite_User_Manual-1100361.pdf>
- SG90 servo datasheet (PWM timing, used by the PWM peripheral): <https://www.alldatasheet.com/html-pdf/1572383/ETC/SG90/59/1/SG90.html>
- FTDI TTL-234X-3V3 USB-to-serial cable datasheet (Table 4.1 wire colours, used for the UART connection): <https://www.alldatasheet.com/datasheet-pdf/view/924098/FTDI/TTL-234X-3V3.html>