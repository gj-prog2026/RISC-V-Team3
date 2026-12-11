# Booting Linux

This log covers how I got OpenSBI and Linux 6.12 to boot on our CPU on the DE10-Lite, every hang I hit on the way and how I fixed it, the final boot with PMP enabled, and an extension that links two FPGAs over a UART.

Commands to reproduce everything are in [`linux/README.md` on the `cpu/rv32imaf-linux` branch](https://github.com/gj-prog2026/RISC-V-Team3/blob/cpu/rv32imaf-linux/linux/README.md). Board logs are in [`boot_log/`](boot_log/), simulation outputs in [`sim_logs/`](sim_logs/) and [`pipetest/`](pipetest/), and the demo videos in [`demo/`](demo/).

## What the boot requires

| Part | What it is |
|---|---|
| OpenSBI (`fw_jump.bin`) | Firmware that runs in M-mode at `0x80000000`. It sets up the machine (PMP, trap delegation, timer), provides services to Linux through the SBI (timer, early console, IPIs) and starts the kernel in S-mode at `0x80400000` |
| Linux kernel (`Image`) | Linux 6.12.27 with a BusyBox root filesystem built in (initramfs), loaded at `0x80400000` |
| Device tree (`board.dtb`) | Describes the hardware to OpenSBI and Linux, loaded at `0x83F00000` |
| UART loader | `uart_loader.s` on the board and `uart_load.py` on the laptop, to get the images into SDRAM (below) |
| FPGA build | the CPU plus a wrapper (`fpga/de10_top.sv`) for the PLL, the SDRAM and the pin assignments |

### Loading Linux into the FPGA

The DE10-Lite has no way of storing the images (about 26 MB in total): there is no SD card, the FPGA's on-chip memory is only about 200 KB, and the 64 MB SDRAM is large enough but volatile, so it is empty every time the board is powered up. The images therefore have to be sent to the board on every boot:

| Program | Runs on | Job |
|---|---|---|
| `fpga/programs/uart_loader.s` (assembly) | the FPGA, from the 4 KB boot ROM at reset | receives CRC-checked records over UART0, writes them into SDRAM, answers `K`/`N` for each, then jumps to OpenSBI at `0x80000000` |
| `fpga/tools/uart_load.py` (Python) | my laptop | sends `fw_jump.bin`, `Image` and `board.dtb`, resends any record the board rejects, switches both ends to 390625 baud, then shows the console |

The transfer takes about 16.5 minutes. The laptop talks to the board through an FTDI TTL-234X-3V3 cable on the Arduino header: cable TX → D0 (UART0 RX, `PIN_AB5`), cable RX → D1 (UART0 TX, `PIN_AB6`), GND → GND. I took the pinouts from the cable's and the DE10-Lite's datasheets.

<img src="images/01a_hang1_loader_first_run.png" alt="uart_load.py sending OpenSBI to the board" width="480"><br><sub><i>uart_load.py sending OpenSBI to the board</i></sub>

### Device tree (`board.dts`)

The device tree is how OpenSBI and Linux find out what hardware exists and where: memory size, the address of each device, which driver to use and which interrupt it raises.

The `chosen` node gives the kernel its boot arguments and says which UART is the console:
```
chosen {
        bootargs = "console=ttyS0,115200 earlycon=sbi";
        stdout-path = "/soc/serial@10000000:115200n8";
    };
```

The UART node tells Linux that a 16550-compatible UART sits at `0x10000000`, with registers 4 bytes apart, a 12.5 MHz clock and PLIC interrupt 1:
```
serial@10000000 {
            compatible = "ns16550";
            reg = <0x10000000 0x20>;
            reg-shift = <2>;
            reg-io-width = <4>;
            clock-frequency = <12500000>;   /* divisor 7 -> 111600 baud */
            current-speed = <115200>;
            interrupt-parent = <&plic>;
            interrupts = <1>;
        };
```
`compatible = "ns16550"` selects the plain 16550 model. The variant `ns16550a` means a 16550A with a working FIFO, which my UART does not have (see Run 4).

## Debugging

### 1st hang: stuck at the IPI line

**Problem:** the simulation's boot works, but on the board the boot gets stuck at the line `riscv: providing IPIs using SBI IPI extension`.

<img src="images/01c_hang1_board_stops_at_ipi.png" alt="board boot stops after the IPI line" width="480"><br><sub><i>board boot stops after the IPI line</i></sub>

<img src="images/01d_hang1_sim_passes_ipi.png" alt="the simulation passes the same point" width="480"><br><sub><i>the simulation passes the same point</i></sub>

**What I observed on the board:**
1. Even with a smaller image, the boot did not get further.
2. Giving it more time did not help either, so the CPU was not simply too slow.
3. Quartus timing analysis showed positive setup and hold slack at every corner, so the clock frequency was not the cause.

<img src="images/01b_hang1_timing_met_not_the_cause.png" alt="Quartus timing summary: setup and hold slack positive, so timing is not the cause" width="480"><br><sub><i>Quartus timing summary: setup and hold slack positive, so timing is not the cause</i></sub>

From these observations I deduced the problem was in the hardware, not the software.

**Reproducing it in simulation.** The simulation I started from (passed down by Nicky) was an ideal model, not suitable for modelling the FPGA build, so I changed it step by step to match the board:
1. I changed the memory to 64 MB, the same as the board's SDRAM. It still booted.

<img src="images/01e_hang1_sim_64mb_still_boots.png" alt="simulation with 64 MB still boots" width="480"><br><sub><i>simulation with 64 MB still boots</i></sub>

2. I changed how memory is loaded: on the board, the images are placed in SDRAM by `uart_load.py`, so I preloaded `sdram_model.sv` the same way and used the real SDRAM controller. Now the simulation also got stuck, before even reaching the IPI line, which matched the board.

<img src="images/01f_hang1_sim_preloaded_like_hw.png" alt="simulation with memory preloaded like the hardware" width="480"><br><sub><i>simulation with memory preloaded like the hardware</i></sub>

I ruled out a faulty preload with a testbench:

<img src="images/01g_hang1_sdram_model_preload_tb_pass.png" alt="sdram_model preload testbench passes" width="480"><br><sub><i>sdram_model preload testbench passes</i></sub>

3. To check it was not just slower, I measured one instruction fetch in Surfer: 8 cycles from `IMemReq` to `IMemReady`. But the ideal simulation prints the OpenSBI banner within 10M cycles, and the SDRAM simulation never got there even after 100M cycles, so cycle count was not the issue.

<img src="images/01h_hang1_one_fetch_round_trip.png" alt="one instruction fetch round trip through the SDRAM path" width="480"><br><sub><i>one instruction fetch round trip through the SDRAM path</i></sub>

<img src="images/01i_hang1_sdram_sim_100m_segment.png" alt="SDRAM simulation, 100M-cycle segment" width="480"><br><sub><i>SDRAM simulation, 100M-cycle segment</i></sub>

4. In the waveform of the SDRAM simulation, no memory requests were made at all after a certain point:

<img src="images/01j_hang1_sdram_sim_no_mem_requests.png" alt="no memory requests after the stall" width="480"><br><sub><i>no memory requests after the stall</i></sub>

**Cause.** The pipeline was stuck at a `fence.i`. A `fence.i` in the Execute stage flushes the i-cache, and the flush reset the i-cache's whole state machine, including an instruction fetch that was still waiting for SDRAM. The i-cache therefore dropped `MemReq`, but `mem_arbiter` was still locked to the i-cache, waiting for a `MemReady` that never came. Nothing else could use memory, so the CPU deadlocked.

<img src="images/01k_hang1_instr_stuck_at.png" alt="the instruction the pipeline is stuck at (fence.i)" width="480"><br><sub><i>the instruction the pipeline is stuck at (fence.i)</i></sub>

<img src="images/01l_hang1_deadlock_confirmed.png" alt="waveform confirming the deadlock" width="480"><br><sub><i>waveform confirming the deadlock</i></sub>

**Fix.** The flush now only resets the i-cache's state when no memory request is in flight: the inner reset is `rst || (Flush && !MemReq)`, so a fill that has started is allowed to finish first. I added a testbench that reproduces the bug: it fails on the old i-cache and passes after the fix.

<img src="images/01m_hang1_icache_tb_catches_old_bug.png" alt="i-cache testbench catches the bug on the old i-cache" width="480"><br><sub><i>i-cache testbench catches the bug on the old i-cache</i></sub>

<img src="images/01n_hang1_icache_tb_pass_after_fix.png" alt="i-cache testbench passes after the fix" width="480"><br><sub><i>i-cache testbench passes after the fix</i></sub>

### 2nd hang: stuck after `Mountpoint-cache`

After the first fix, the boot got further on the board and stopped at the same line in the SDRAM simulation, which confirmed the simulation now models the hardware correctly.

<img src="images/02a_hang2_board.png" alt="second hang on the board" width="480"><br><sub><i>second hang on the board</i></sub>

<img src="images/02b_hang2_sim_same_line.png" alt="second hang in the SDRAM simulation, same line" width="480"><br><sub><i>second hang in the SDRAM simulation, same line</i></sub>

1. I analysed the trace: there was no obvious deadlock this time; the CPU kept running.
2. I suspected the RCU ticks were too expensive, but ruled it out, as the ticks do not occur near where it fails.
3. I used a Python script (AI generated) to print the name of every instruction in the trace.

<img src="images/02c_hang2_python_trace_analysis.png" alt="trace analysis with the Python script" width="480"><br><sub><i>trace analysis with the Python script</i></sub>

4. From the output, my hypothesis was that the work done in each timer tick took more cycles than the tick period allows.
5. The cycles spent per tick period were about 107k, roughly double the period I had assumed (50k). This means the CPU misses ticks it is too late for, and the next timer interrupt arrives having "borrowed" cycles from the following period, so the kernel spends almost all of its time handling ticks.

<img src="images/02d_hang2_tick_cycles.png" alt="cycles spent per tick period" width="480"><br><sub><i>cycles spent per tick period</i></sub>

**Fix:** I changed the kernel configuration to reduce the work per second. The final settings are HZ=100 (a tick every 125,000 cycles at 12.5 MHz), preemption off, and the jitter-entropy random number generator off, as its self-test at boot is far too slow at 12.5 MHz. The full config is `linux/config/linux-6.12.27-board.config`.

### Run 3: page-table walker deadlock

With the new kernel, the boot got stuck earlier than before. In the waveform in Surfer, the page-table walker was stuck.

<img src="images/03a_run3_ptw_stall.png" alt="run 3: new stall in the page-table walker" width="480"><br><sub><i>run 3: new stall in the page-table walker</i></sub>

**Cause:** when a flush arrives while the walker is in the REQ state, the walker went straight back to IDLE and dropped its memory request, but the request was already granted by the arbiter, which stayed locked waiting for it. This is the same kind of bug as the 1st hang: a master dropping its request while the arbiter's grant is locked to it.

**Fix:** I added a state, ABORT_REQ, to `ptw_fsm.sv`. On a flush in REQ with memory not yet ready, the walker keeps its request up until memory answers, then goes to DRAIN, the state that waits for the memory output, and discards it. It does not walk the page table any further, and the arbiter is released properly.

<img src="images/03b_run3_mmu_tb_pass.png" alt="MMU testbench passes" width="480"><br><sub><i>MMU testbench passes</i></sub>

<img src="images/03c_run3_ptw_tb_pass_after_fix.png" alt="page-table walker testbench passes with ABORT_REQ" width="480"><br><sub><i>page-table walker testbench passes with ABORT_REQ</i></sub>

### Run 4: garbled output once userspace starts

With the fixes from the 2nd hang and Run 3, the SDRAM simulation ran cleanly for 400M cycles, so I booted on the board again. This time the kernel booted fully, but the output became garbled once userspace started.

<img src="images/04a_run4_garbled_userspace.png" alt="run 4: garbled output once userspace starts" width="480"><br><sub><i>run 4: garbled output once userspace starts</i></sub>

I suspected the software side, and going through the files handed to me by Nicky, I found the device tree said `compatible = "ns16550a"`. That tells Linux the UART has a FIFO, so Linux sends several bytes at once, but my UART only has a single-byte transmit register (I left the FIFO out, as I did not expect the workload to need it and wanted to get Linux booting before thinking about performance). I changed it to `compatible = "ns16550"`.

<img src="images/04b_run4_dts_uart_fifo_hint.png" alt="boot log: ns16550a means a UART with FIFO" width="480"><br><sub><i>boot log: ns16550a means a UART with FIFO</i></sub>

### Run 5: output fixed, but userspace never reaches the login prompt

After the Run 4 fix, the output was no longer garbled (see the end of `2026-12-08_hz100_ptwfix_run1.txt`), and more of userspace ran, but it never finished the 5 init scripts that lead to the login prompt.

<img src="images/05_run5_garble_fixed.png" alt="run 5: output no longer garbled" width="480"><br><sub><i>run 5: output no longer garbled</i></sub>

There was no way to tell from the output whether userspace was broken or just very slow, so I decided to skip the init scripts by changing the boot arguments in `chosen` to `rdinit=/bin/sh` (start a shell straight after the kernel).

### Run 6

This run was invalid: I pressed Ctrl+C by accident while copying the output of the load, so I had to run it again.

### Run 7: the shell works

With the init scripts skipped, the shell started right after the kernel booted (log: `boot_log/run7_putty.log`), which confirmed userspace itself works. The problem was the init scripts: the boot was stuck at `sysctl`.

<img src="images/07_run7_shell_works.png" alt="run 7: the shell works with rdinit=/bin/sh" width="480"><br><sub><i>run 7: the shell works with rdinit=/bin/sh</i></sub>

When there is no config file, `sysctl` should simply skip its work, and there is no config file, yet the boot stayed there for nearly 2 hours. I deduced something was wrong in the pipeline, and my hypothesis was that it kept taking the same page fault over and over until something flushed the TLB.

### Run 8: the CPU is fully occupied

I tried running a long pipeline (`echo hi | cat | cat | cat &`) in the background, but the shell had no job control without a proper init. Running it in the foreground instead, typing became very slow: about 20 s for each character to appear in PuTTY. My hypothesis was that something was occupying the CPU almost completely.

### Run 9: finding where the time goes

I ran the board and the simulation overnight with the long pipeline:
- on the board, the PuTTY log shows it took 2 hours to finish;
- in the simulation (`pipetest/`, set up to behave like the board without an init), nothing from the test program was printed even after 8,500M cycles.

Profiling the simulation showed where the time goes: **U-mode 0%, S-mode 91.9%, M-mode 8.1%**. The timer interrupt handler took about 70,000 of the 125,000 cycles in each tick, and in one 200,000-cycle window the CPU never returned from a trap. With 1-word i-cache lines, every miss costs a full SDRAM access, so the CPU averaged about **10 cycles per instruction**. The kernel spent nearly all its time handling ticks and scheduling, leaving almost nothing for user programs: a tick livelock, the same root cause as the 2nd hang.

<img src="images/09_run9_tick_livelock_profile.png" alt="run 9: profile of the timer interrupt in the simulation" width="480"><br><sub><i>run 9: profile of the timer interrupt in the simulation</i></sub>

**Fix: a faster instruction fetch.** Bertha changed the i-cache to 4-word lines, and I added burst reads to the SDRAM controller so a whole line is fetched in one access: about 12 cycles per 4-word line instead of about 24.

### Run 10: login prompt reached

Typing is much more responsive, and the boot reaches `buildroot login:` for the first time.

<img src="images/10a_run10_sdram_burst_tb.png" alt="SDRAM testbench: a 4-word burst takes 12 cycles instead of about 24" width="480"><br><sub><i>SDRAM testbench: a 4-word burst takes 12 cycles instead of about 24</i></sub>

<img src="images/10b_run10_icache_tb_pass.png" alt="4-word i-cache testbench passes" width="480"><br><sub><i>4-word i-cache testbench passes</i></sub>

Same kernel, images, device tree and clock; only the i-cache line size and SDRAM bursts changed. The kernel timestamps count `mtime` at exactly 12.5 MHz, so they are real cycle counts:

| Boot milestone | 1-word lines | 4-word lines with bursts | Speed-up |
|---|---|---|---|
| `Mountpoint-cache` | 0.299 s | 0.225 s | 1.33× |
| `kvm [1]: hypervisor extension not available` | 14.90 s | 9.74 s | 1.53× |
| `Run /init as init process` | 633.2 s | 231.8 s | **2.73×** |
| `buildroot login:` | not reached | reached | |

<img src="images/10c_run10_boot_speedup.png" alt="boot timestamps before and after the burst change" width="480"><br><sub><i>boot timestamps before and after the burst change</i></sub>

### Run 11: timing the whole boot

From starting the command to seeing the login prompt took about 26–27 minutes:

| Stage | Time |
|---|---|
| UART transfer of the images | about 16.5 min |
| OpenSBI and kernel boot, to `Run /init` | about 4 min |
| init scripts, to `buildroot login:` | about 6 min |

Several things could make it faster. A receive FIFO in the UART (16 bytes, as in a real 16550A) would let Linux take several bytes per interrupt; it would also make copy and paste and the arrow keys (multi-byte sequences) work in the console. A faster loader (for example a JTAG-to-Avalon bridge, or a compressed kernel) would cut the transfer, and removing the network start-up script (the board has no Ethernet) would save part of the init time.

### Final run: Linux with PMP enabled

The last step was booting with PMP (physical memory protection) enforced, which the earlier boards did not have: the PMP checker existed but was not connected to the CPU's loads, stores and fetches. I connected it (the PMP changes from `feature/pmp-enable`), checked the CPU programs still pass in simulation, and checked the Linux simulation boots in S-mode under OpenSBI's PMP regions.

<img src="images/12_pmp_run_top_tb_pass.png" alt="run_top_tb passes with PMP enabled" width="480"><br><sub><i>run_top_tb passes with PMP enabled</i></sub>

The board build (with the FPU as well) met timing with +11.15 ns setup slack at 85 °C and uses 72% of the logic elements. It booted to the login prompt (`boot_log/2026-12-10_board_pmp_run1.log`). OpenSBI found the 16 PMP entries and programmed these regions:

```
Domain0 Region00 : 0x10000000-0x10000fff M: (I,R,W) S/U: (R,W)     UART0
Domain0 Region01 : 0x02000000-0x0200ffff M: (I,R,W) S/U: ()        CLINT
Domain0 Region02 : 0x80040000-0x8005ffff M: (R,W)   S/U: ()        OpenSBI data
Domain0 Region03 : 0x80000000-0x8003ffff M: (R,X)   S/U: ()        OpenSBI code
Domain0 Region04 : 0x0c000000-0x0fffffff M: (I,R,W) S/U: (R,W)     PLIC
Domain0 Region05 : 0x00000000-0xffffffff M: ()      S/U: (R,W,X)   everything else
Boot HART PMP Count : 16
```

From Linux (S-mode), I then tried to read these addresses with BusyBox `devmem` (log: `boot_log/putty_two_fpga_sys_with_pmp_run3.log`):

| Address | What | Result |
|---|---|---|
| `0x10000014` | UART0 line status register | allowed, reads `0x00000060` |
| `0x0200BFF8` | CLINT `mtime` | **blocked**: load access fault (cause 5), `devmem` killed (exit code 139) |
| `0x80000000` | OpenSBI code | **blocked** |
| `0x80040000` | OpenSBI data | **blocked** |

So even as root, Linux cannot read the firmware's memory, and Linux kept running after each fault.

Video: [PMP test on the board](demo/boot_linux_pmp_test_pass.mp4)

**A weakness found by the test:** `0x08000000` returned `0x00050433`, the first instruction of OpenSBI. The SDRAM controller only decodes address bits 25:0, so the same memory also appears at other addresses, and those are covered by Region05 (allowed). PMP checks the address as it is sent, so the protected memory can be read through an alias. A full address decode (only `0x80000000`–`0x83FFFFFF` reaches the SDRAM, anything else faults) or extra PMP regions for the aliases would close this.

## Linking two FPGAs

This extension came out of my own curiosity. It started from the idea of splitting our design over several boards in case it used up the logic elements, and grew into connecting two devices that need to communicate: Board B (this CPU, running Linux) and Board C (our flight-controller CPU, which reads the DE10-Lite's accelerometer).

<img src="images/two_fpga_setup.jpeg" alt="Board B and Board C wired together" width="480"><br><sub><i>Board B and Board C wired together</i></sub>

**Hardware added to Board B:**
- a second UART, UART1, at `0x10001000`; address bit 12 selects UART0 or UART1;
- both UARTs' interrupts are ORed into PLIC source 1, and Linux's 8250 driver checks both ports on each interrupt;
- UART1 is on Arduino pins D2 (RX, `PIN_AB7`) and D3 (TX, `PIN_AB8`), with a pull-up on RX;
- a `serial@10001000` node in the device tree, so Linux creates `/dev/ttyS1`.

A loopback test (`tests/asm/uart1.s`) sends bytes through UART1 and checks they come back, then checks UART0's registers were not changed, which proves the two UARTs are decoded separately. The existing tests still pass.

<img src="images/13a_link_uart1_did_not_break_board_b.png" alt="existing tests still pass after adding UART1" width="480"><br><sub><i>existing tests still pass after adding UART1</i></sub>

<img src="images/13b_link_uart1_loopback_test_pass.png" alt="UART1 loopback test (uart1.s) passes" width="480"><br><sub><i>UART1 loopback test (uart1.s) passes</i></sub>

**Board C** runs `accel_uart.s` (branch `feature/board-c-link`), which sends a line like `X=+0002 Y=+0005 Z=+0231` about twice a second. I put it in the MAX 10's internal flash (configuration mode "single image with ERAM", so the boot ROM contents are included), so Board C starts on its own from any 5 V supply, such as a power bank. The link is one wire plus ground: Board C D1 (TX) → Board B D2 (UART1 RX).

**Runs:**
1. With a 1 ms gap after each byte, characters went missing (mostly the `Y=` part of each line). UART1 holds only one received byte, and while Linux is busy, the next byte overwrites it before it is read. Linux was busy for longer than 1 ms because it echoes every received byte to the console through UART0 (also a one-byte transmit register, so one interrupt per byte), and because each timer tick takes about 5–6 ms. I increased the gap to about 10 ms:
```
    li      t3, 41600           # 41600 iterations x ~3 cycles = ~125,000 cycles = ~10 ms at 12.5 MHz
2:  addi    t3, t3, -1
    bne     t3, zero, 2b        # 2b = the nearest label 2: going backwards
    ret
```
   I calibrated the count from the main loop's delay (1,000,000 iterations ≈ 0.25 s, so about 3 cycles per iteration) and multiplied the 1 ms value (4160) by 10.
2. With the 10 ms gap, the readings arrive in Linux on Board B and follow the tilt of Board C (PMP not enabled yet).
3. The same output with PMP enabled on Board B.

Video: [Board C's readings arriving in Linux on Board B](../Connect_FPGAs/two_fpga_uart_accel_run.mp4)

The odd character can still be dropped. The proper fix is the same as for the console: a receive FIFO in the UART.