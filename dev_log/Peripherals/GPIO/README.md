# GPIO Development Log (Bertha)

Memory-mapped GPIO for the DE10-Lite: three registers drive the 10 LEDs and read the 10 switches and 2 keys. It uses the same MMIO port as `client.sv` (the CLINT), so it can sit next to it behind the address decoder.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-register-map) | Register table and MMIO handshake |
| [2](#stage-2-syncing-the-inputs) | 2-flop sync on switches and keys; keys read pressed = 1 |
| [3](#stage-3-checking-each-access) | One `ok` signal decides write, read and error |
| [4](#stage-4-testbench) | Directed testbench; 20/20 pass |

## Stage 1: Register map

| Offset | Register | Access | Bits |
|--------|----------|--------|------|
| `0x0` | LEDs | read / write | `[9:0]` = `ledr` |
| `0x4` | Switches | read only | `[9:0]` = `sw` |
| `0x8` | Keys | read only | `[1:0]`, 1 = pressed |
| `0xC` | none | | error |

`sel = mmio_addr[3:2]` picks the register. Only word accesses are allowed. It answers in the same cycle (`mmio_ready = mmio_valid`). `mmio_error` is set for a byte or half access, a write to the switches or keys, or `0xC`, and a bad write leaves the LEDs alone.

## Stage 2: Syncing the inputs

Switches and keys don't change on `clk`, so each goes through two flip-flops before the CPU reads it. A new value shows up 2 clocks later. The keys are active-low, so the read returns `~key_s`.

## Stage 3: Checking each access

One signal, `ok`, decides if an access is allowed. It's true only when:

- there is a request (`mmio_valid`)
- it's a full word (`mmio_size == 2'b10`)
- the register exists (`sel != 3`)
- it's a read, or a write to the LEDs (`!mmio_we || sel == 0`)

Everything else comes from it: an allowed write updates the LEDs, an allowed read returns the register, and a request that isn't allowed raises `mmio_error`.

## Stage 4: Testbench

`tests/tb/gpio/gpio_tb.cpp` (run with `bash tests/tb/gpio/run_gpio_tb.sh`) drives the MMIO port like the CPU and checks:

- reset clears the LEDs
- an LED write shows on `ledr`, reads back, and keeps only 10 bits
- a switch change appears after 2 clocks, not 1
- keys read as pressed = 1
- `mmio_ready` follows `mmio_valid`
- every error case, with the LEDs unchanged after a bad write

All 20 checks pass.

![run_gpio_tb.sh: all 20 checks passed](images/gpio_tb_pass.png)

## Next

- Add `gpio` to the address decoder next to the CLINT and give it a base address.
- Run a program on the board that copies the switches to the LEDs.
- `spi_master` and `seg7`, each with a testbench and register table.
