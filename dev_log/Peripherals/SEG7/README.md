# SEG7 Development Log (Bertha)

Memory-mapped seven-segment display for the DE10-Lite: the CPU writes one 24-bit value and the six displays `hex0`-`hex5` show it as six hex digits. It uses the same MMIO port as the GPIO, so it can sit next to it behind the address decoder.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-register-map) | One register for the value, same MMIO handshake as GPIO |
| [2](#stage-2-hex-decode-in-hardware) | Each 4-bit digit decoded to segments, inverted for the active-low pins |
| [3](#stage-3-checking-each-access) | One `ok` signal decides write, read and error |
| [4](#stage-4-testbench) | Directed testbench; 21/21 pass |

## Stage 1: Register map

| Offset | Register | Access | Bits |
|--------|----------|--------|------|
| `0x0` | Value | read / write | `[23:0]`, `hex0` = `[3:0]` ... `hex5` = `[23:20]` |
| `0x4`+ | none | | error |

Only word accesses are allowed. It answers in the same cycle (`mmio_ready = mmio_valid`), and reading `0x0` returns the value.

## Stage 2: Hex decode in hardware

Software only writes a number, and the hardware turns each 4-bit digit into segments. That way a program can show a value with one store, without its own lookup table.

The `digit()` table is written with bits `gfedcba` and 1 = lit, so it's easy to check against a segment diagram. The DE10-Lite lights a segment on 0, so each output is inverted once at the end: `hexN = ~{1'b0, digit(...)}`. Bit 7 is the dot, which stays off.

## Stage 3: Checking each access

One signal, `ok`, decides if an access is allowed. It's true only when:

- there is a request (`mmio_valid`)
- it's a full word (`mmio_size == 2'b10`)
- the address is the value register (`mmio_addr[3:2] == 0`)

An allowed write updates the value, an allowed read returns it, and a request that isn't allowed raises `mmio_error`.

## Stage 4: Testbench

`tests/tb/seg7/seg7_tb.cpp` (run with `bash tests/tb/seg7/run_seg7_tb.sh`) drives the MMIO port like the CPU and checks:

- reset clears the value and shows `000000`
- a write reads back, keeps only 24 bits, and each display shows the right digit
- all 16 digits `0`-`f` against the standard DE10-Lite table
- the dots stay off
- `mmio_ready` follows `mmio_valid`
- every error case, with the value unchanged after a bad write

The expected pins come from a separate table in the testbench, not from `digit()`, so a wrong segment in the RTL table would be caught.

All 21 checks pass.

![run_seg7_tb.sh: all 21 checks passed](images/seg7_tb_pass.png)

## Next

- Add `seg7` to the address decoder next to the CLINT and GPIO and give it a base address.
- Run a program on the board that shows a counter on the displays.
- `spi_master`, with a testbench and register table.
