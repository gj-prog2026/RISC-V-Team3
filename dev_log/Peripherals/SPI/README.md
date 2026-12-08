# SPI Development Log (Bertha)

An SPI master so the CPU can talk to the ADXL345 accelerometer on the DE10-Lite. The CPU writes a byte, the master sends it while reading one back, and software waits until it's done. It sits at `0x10001000` and uses the same MMIO port as the GPIO and SEG7. 

| Stage | Summary |
|-------|---------|
| [1](#stage-1-registers) | TX, RX, busy and chip-select registers |
| [2](#stage-2-design-decisions) | SPI mode 3 at 2.5 MHz, MSB first |
| [3](#stage-3-testing) | Directed testbench with a sensor model; 13/13 pass |

## Stage 1: Registers

| Offset | Register | Access |
|--------|----------|--------|
| `0x0` | TX: byte to send, starts the transfer | write only |
| `0x4` | RX: last byte received | read only |
| `0x8` | Status: `[0]` busy | read only |
| `0xC` | CS: 1 = sensor selected | read / write |

Software controls CS, so one transaction can be several bytes. To read a sensor register: set CS, send the address, wait for busy to clear, send a dummy byte, read RX, clear CS.

## Stage 2: Design decisions

- **Mode 3.** The ADXL345 needs the clock to idle high, with data changing on the falling edge and read on the rising edge. I send MSB first.
- **Speed.** The clock is 50 MHz divided down to 2.5 MHz, below the sensor's 5 MHz limit. A byte takes 160 clocks.
- **Errors.** Same `ok` signal as the GPIO. Writing TX while busy is an error, so a byte can't be cut off halfway. Reading TX, writing RX and byte accesses are errors too.

## Stage 3: Testing

The testbench has a small sensor model that records the byte it gets and always replies `0xE5`, the ADXL345's ID.

```bash
bash tests/tb/spi/run_spi_tb.sh
```

![run_spi_tb.sh: all 13 checks passed](images/spi_tb_pass.png)

**Test summary:**

- After reset: not busy, CS off, clock high.
- The CS register drives the chip-select pin.
- Sending `0x80` (read the ID): busy while sending, 8 clock pulses, the sensor gets `0x80`, and RX reads `0xE5`.
- Writing TX while busy is an error.
- Reading TX, writing RX and byte accesses are errors.
