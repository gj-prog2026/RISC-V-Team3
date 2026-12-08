# GPIO Development Log (Bertha)

Lets the CPU drive the 10 LEDs and read the 10 switches and 2 keys on the DE10-Lite. It sits at `0x10002000` and uses the same MMIO port as the CLINT. 

| Stage | Summary |
|-------|---------|
| [1](#stage-1-registers) | Three registers: LEDs, switches, keys |
| [2](#stage-2-design-decisions) | Inputs synced with 2 flip-flops; bad accesses raise an error |
| [3](#stage-3-testing) | Directed testbench; 20/20 pass |

## Stage 1: Registers

| Offset | Register | Access |
|--------|----------|--------|
| `0x0` | LEDs `[9:0]` | read / write |
| `0x4` | Switches `[9:0]` | read only |
| `0x8` | Keys `[1:0]`, 1 = pressed | read only |

## Stage 2: Design decisions

- **Syncing.** The switches and keys aren't on the CPU clock, so each one goes through two flip-flops first. A change shows up 2 clocks later.
- **Keys.** They're active-low on the board, so I invert them and pressed reads as 1.
- **Errors.** I used one `ok` signal: an access is allowed only if it's a full word, to a real register, and a write only goes to the LEDs. Anything else raises `mmio_error` and leaves the LEDs alone.

## Stage 3: Testing

```bash
bash tests/tb/gpio/run_gpio_tb.sh
```

![run_gpio_tb.sh: all 20 checks passed](images/gpio_tb_pass.png)

**Test summary:**

- Reset clears the LEDs.
- An LED write shows on the pins and reads back, keeping only 10 bits.
- A switch change appears after 2 clocks, not 1.
- Keys read as pressed = 1.
- Every bad access raises an error and doesn't change the LEDs.
