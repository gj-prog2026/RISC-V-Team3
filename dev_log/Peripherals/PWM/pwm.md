# PWM Development Log

Memory-mapped PWM generator for the DE10-Lite, used to drive an **SG90 micro servo**. Software sets the period and the pulse width (duty) as clock-cycle counts, and `pwm_out` goes high for the first `DUTY` cycles of every `PERIOD`. It uses the same MMIO port as the GPIO, SEG7 and SPI, so it sits next to them behind the address decoder at `0x10005000`.

> **Status:** done and verified. `pwm_tb` passes 13/13, and the servo sweeps correctly on the board with `fpga/programs/pwm_sweep.s`.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-what-the-servo-needs) | SG90 timing from the datasheet: 20 ms period, 1–2 ms pulse |
| [2](#stage-2-register-map) | PERIOD, DUTY and ENABLE registers, same MMIO handshake as GPIO |
| [3](#stage-3-counter-and-output) | Free-running counter, output high while `count < duty` |
| [4](#stage-4-checking-each-access) | One `ok` signal decides write, read and error |
| [5](#stage-5-testbench) | GoogleTest testbench; 13/13 pass |
| [6](#stage-6-wiring-into-the-cpu-and-the-board) | Decoder slot `0x10005000`, `pwm_out` on Arduino IO2 (`PIN_AB7`) |
| [7](#stage-7-fpga-demo-servo-sweep) | `pwm_sweep.s` on the board, with video |

Files:

| File | What it is |
|------|------------|
| `rtl/pwm/pwm.sv` | The peripheral |
| `tests/tb/pwm/pwm_tb.cpp` | GoogleTest testbench |
| `tests/tb/pwm/run_pwm_tb.sh` | Builds the testbench with Verilator and runs it |
| `fpga/programs/pwm_sweep.s` | Board demo: centre the servo, then sweep it back and forth |

---

## Stage 1: What the servo needs

The SG90 is controlled by the **width of a pulse** repeated every 20 ms (50 Hz). The width sets the angle:

| Pulse | Position |
|-------|----------|
| ~1.0 ms | −90° (all the way left) |
| 1.5 ms | 0° (middle) |
| ~2.0 ms | +90° (all the way right) |

![SG90 datasheet: wire colours and the 20 ms / 1–2 ms PWM timing](images/pic_from_sg90_datasheet.png)

The three wires are orange = PWM signal, red = Vcc (4.8 V, ~5 V), brown = ground.

The CPU clock on the board is **12.5 MHz** (the PLL in `fpga/de10_top.sv` divides the 50 MHz board clock by 4), so the times become cycle counts:

```
cycles = clock frequency × time

period  = 12.5 MHz × 20  ms = 250 000
1.0 ms  = 12.5 MHz × 1.0 ms =  12 500
1.5 ms  = 12.5 MHz × 1.5 ms =  18 750
2.0 ms  = 12.5 MHz × 2.0 ms =  25 000
```

The datasheet values are typical, and real servos can differ a little, so the range is set from software instead of being fixed in hardware.

## Stage 2: Register map

| Offset | Register | Access | Bits | Reset value |
|--------|----------|--------|------|-------------|
| `0x0` | PERIOD | read / write | `[31:0]` cycles in one PWM period | `250000` (20 ms) |
| `0x4` | DUTY | read / write | `[31:0]` cycles the output is high | `18750` (1.5 ms) |
| `0x8` | ENABLE | read / write | `[0]` 1 = running | `0` |
| `0xC` | none | | | error |

`sel = mmio_addr[3:2]` picks the register (an `enum {PERIOD, DUTY, ENABLE}` in the RTL). PERIOD and DUTY are full 32-bit registers so nothing is truncated from the bus. Only bit 0 of a write to ENABLE is kept.

The reset values already describe a centred servo, so software only has to write `1` to ENABLE to get a 1.5 ms pulse. The output stays low until then.

Like the GPIO it answers in the same cycle (`mmio_ready = mmio_valid`), so the CPU never waits.

## Stage 3: Counter and output

```systemverilog
always_ff @(posedge clk) begin
    if (rst || !enable)            count <= '0;
    else if (count >= period - 1)  count <= '0;
    else                           count <= count + 1;
end

assign pwm_out = enable && (count < duty);
```

- The counter runs from `0` to `period - 1` and wraps, so one PWM period is exactly `PERIOD` cycles.
- `pwm_out` is high while `count < duty`, so the pulse is exactly `DUTY` cycles long and starts at the beginning of each period.
- Disabling holds the counter at 0 and the output low, so enabling again always starts with a full period.
- The wrap test is `>=`, not `==`. If software shrinks PERIOD while the counter is already past the new end, the counter wraps on the next cycle instead of counting all the way round the 32-bit range.
- A new DUTY takes effect from the next comparison, so the servo position can be changed while it runs.

Edge cases that fall out of the comparison:

| Setting | Output |
|---------|--------|
| `DUTY = 0` | never high |
| `DUTY >= PERIOD` | always high |
| `ENABLE = 0` | always low |

## Stage 4: Checking each access

As in the GPIO, one signal, `ok`, decides whether an access is allowed:

```systemverilog
assign ok         = mmio_valid && mmio_size == 2'b10 && sel != 2'd3;
assign mmio_error = mmio_valid && !ok;
```

It's true only for a full-word access (`lw`/`sw`) to a register that exists. All three registers are read/write, so unlike the GPIO there's no read-only check. An allowed write updates the register, an allowed read returns it, and anything else (byte or half access, offset `0xC`) raises `mmio_error`, returns 0, and changes nothing.

## Stage 5: Testbench

`tests/tb/pwm/pwm_tb.cpp` (run with `bash tests/tb/pwm/run_pwm_tb.sh`) drives the MMIO port like the CPU. Most tests use a small period (10 cycles, duty 3) so the waveform can be checked cycle by cycle.

| Test | Checks |
|------|--------|
| `ResetDefaults` | PERIOD = 250000, DUTY = 18750, ENABLE = 0, output low |
| `WriteReadBack` | All three registers write and read back, writes give no error |
| `WaveformShape` | After enabling, the output is high for cycles 0–2 and low for 3–9 |
| `SeveralPeriods` | 3 periods of 10 cycles at duty 3 give 9 high cycles |
| `DutyZeroNeverHigh` | DUTY = 0 never drives the output high |
| `DutyEqualPeriodAlwaysHigh` | DUTY = PERIOD keeps the output high |
| `DutyAbovePeriodAlwaysHigh` | DUTY > PERIOD keeps the output high |
| `DisableHoldsLow` | ENABLE = 0 holds the output low |
| `ShrinkPeriodWraps` | Shrinking PERIOD below the counter wraps at once (`>=`, not `==`) |
| `EnableBit0Only` | Only bit 0 of an ENABLE write is kept |
| `ReadyWithValid` | `mmio_ready` is high with `mmio_valid` and low when idle |
| `BadAccesses` | Byte/half accesses and offset `0xC` raise an error and change nothing |
| `ResetAgain` | Reset restores the defaults and stops the output |

![run_pwm_tb.sh: all 13 tests passed](images/verify_pwm_pass.png)

## Stage 6: Wiring into the CPU and the board

**Address decoder (`rtl/top.sv`).** PWM gets the next 4 KB peripheral slot after the watchdog:

```systemverilog
assign IsPwm_M = (DataPA_M[31:12] == 20'h10005);
```

`IsPwm_M` is added to `IsMmio_M` so the access bypasses the cache, and `PwmRData_M` is added to the `ReadData_M` mux. The port is connected like the GPIO: `mmio_valid = IsPwm_M && MmioAccess_M`, `mmio_we = MemWrite_M`, `mmio_size = funct3_M[1:0]`, `mmio_addr = DataPA_M`, `mmio_wdata = WriteData_M`. `mmio_ready` and `mmio_error` aren't used yet (same as the GPIO and CLINT).

**Board top (`fpga/de10_top.sv`).** `top` gets a new output `pwm_out`, which `de10_top` brings out as the pin `PWM_OUT`.

**Pin (`fpga/pins_board.qsf`).** `PWM_OUT` goes to Arduino header **IO2**, FPGA pin **`PIN_AB7`**, 3.3-V LVTTL (pin names from the DE10-Lite User Manual, see [References](#references)):

![DE10-Lite User Manual, Table 3-8: Arduino Uno header pins (Arduino_IO2 = PIN_AB7)](../images/io_header_pin_assignments_datasheet.png)

```tcl
set_location_assignment PIN_AB7 -to PWM_OUT
set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to PWM_OUT
```

Servo connections: orange (signal) to Arduino IO2, red to a ~5 V supply, brown to ground. The servo ground must be shared with the board ground so the 3.3 V signal has a common reference.

## Stage 7: FPGA demo (servo sweep)

`fpga/programs/pwm_sweep.s` is built and loaded with `fpga/build.sh`:

```bash
cd fpga
./build.sh programs/pwm_sweep.s --program
```

What the program does:

1. Writes PERIOD = 250000 (20 ms) and DUTY = 18750 (1.5 ms), then sets ENABLE = 1.
2. Holds the servo at the centre for about 1 s (40 delay steps).
3. Sweeps DUTY from 12500 (1.0 ms) up to 25000 (2.0 ms) and back down, forever, in steps of 250 cycles (20 µs). That's 50 steps each way, with a delay of about 25 ms per step, a little over one PWM period, so the servo gets at least one pulse at every width.
4. Writes the current DUTY to the 7-segment display (`0x10003000`) at every step, so the board shows it in hex:

| Display | DUTY | Pulse |
|---------|------|-------|
| `30D4` | 12500 | 1.0 ms |
| `493E` | 18750 | 1.5 ms |
| `61A8` | 25000 | 2.0 ms |

Result: the servo centres, then sweeps smoothly from one end to the other and back, with the display counting up and down along with it.

<video src="../demo/servo_sweep_test_microcontroller_cpu.mp4" controls width="480"></video>

If the video doesn't play inline: [servo_sweep_test_microcontroller_cpu.mp4](../demo/servo_sweep_test_microcontroller_cpu.mp4)

---

## References

- SG90 servo datasheet (pulse timing and wire colours, Stage 1): <https://www.alldatasheet.com/html-pdf/1572383/ETC/SG90/59/1/SG90.html>
- DE10-Lite User Manual (Table 3-8 Arduino Uno header pin assignments, Stage 6): <https://www.mouser.com/datasheet/2/598/DE10_Lite_User_Manual-1100361.pdf>
