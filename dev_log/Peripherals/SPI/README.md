# SPI Development Log (Bertha)

Memory-mapped SPI master for the DE10-Lite, used to talk to the ADXL345 accelerometer. The CPU writes a byte, the master sends it on `spi_mosi` while reading a byte back on `spi_miso`, and software polls busy until it's done. It uses the same MMIO port as the GPIO and SEG7, so it can sit next to them behind the address decoder.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-register-map) | TX, RX, busy and CS registers, same MMIO handshake as GPIO |
| [2](#stage-2-spi-mode-3) | Mode 3 for the ADXL345, 2.5 MHz, MSB first |
| [3](#stage-3-checking-each-access) | One `ok` signal decides write, read and error |
| [4](#stage-4-testbench) | Directed testbench with 13/13 pass |

## Stage 1: Register map

| Offset | Register | Access | Bits |
|--------|----------|--------|------|
| `0x0` | TX | write only | `[7:0]` byte to send, starts the transfer |
| `0x4` | RX | read only | `[7:0]` last byte received |
| `0x8` | Status | read only | `[0]` busy |
| `0xC` | CS | read / write | `[0]` 1 = chip selected (`spi_cs_n` low) |

Software controls CS, so one transaction can be several bytes. Reading an ADXL345 register is: set CS, send the address with bit 7 set, wait for busy to clear, send a dummy byte, read RX, clear CS.

## Stage 2: SPI mode 3

The ADXL345 uses mode 3: `sclk` idles high, data changes on the falling edge and is read on the rising edge. The master sends MSB first, so `spi_mosi = tx[7]`.

A byte is 16 `sclk` edges. `div` counts `DIV` clocks between edges, so with `DIV = 10` and a 50 MHz clock `sclk` runs at 2.5 MHz, below the ADXL345's 5 MHz limit. A byte takes 160 clocks.

- **Falling edge:** shift `tx` left to put the next bit on `spi_mosi` (not on the first edge, since bit 7 is already there).
- **Rising edge:** shift `spi_miso` into `rx_sh`. On the 16th edge, copy it to `rx` and clear busy.

## Stage 3: Checking each access

One signal, `ok`, decides if an access is allowed. It's true only when:

- there is a request (`mmio_valid`)
- it's a full word (`mmio_size == 2'b10`)
- for a write: it's TX while not busy, or CS
- for a read: it's RX, status or CS (not TX)

An allowed write starts a transfer or sets CS, an allowed read returns the register, and a request that isn't allowed raises `mmio_error`. Writing TX while busy is an error, so a byte can't be cut off halfway.

## Stage 4: Testbench

`tests/tb/spi/spi_tb.cpp` (run with `bash tests/tb/spi/run_spi_tb.sh`) drives the MMIO port like the CPU. A small model records the byte it gets and always replies `0xE5`, the ADXL345's DEVID. It checks:

- reset: not busy, `spi_cs_n` high, `sclk` high
- the CS register drives `spi_cs_n`
- sending `0x80` (read DEVID): busy while sending, 8 `sclk` pulses, the slave gets `0x80`, RX is `0xE5`, `sclk` back high
- TX while busy is an error
- reading TX, writing RX and a byte access are errors

All 13 checks pass.

![run_spi_tb.sh: all 13 checks passed](images/spi_tb_pass.png)

## Next

- Add `spi_master` to the address decoder next to the CLINT, GPIO and SEG7 and give it a base address.
