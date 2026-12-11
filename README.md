# RISC-V Team 3: Linux core

A 5-stage pipelined RV32IMAF CPU with caches, privilege modes, Sv32 virtual memory and PMP,
built for the Terasic DE10-Lite FPGA. It boots OpenSBI and Linux 6.12, in a Verilator
simulation and on the board.

## The CPU structure

| Part | Details |
|---|---|
| Pipeline | 5 stages with forwarding, load-use stalls, Gshare branch predictor and branch target buffer |
| ISA | RV32I, M (multiply/divide unit), A (atomics), F (single-precision FPU), Zicsr, Zifencei |
| Privilege | M, S and U modes, traps and interrupts, CLINT timer, PLIC |
| Memory | Sv32 MMU (TLB and hardware page-table walker), PMP (16 entries), i-cache with 4-word lines filled by SDRAM bursts, 2-way d-cache, 64 MB SDRAM controller |
| Peripherals | 16550-compatible UART0 (console) and UART1 at `0x10001000` (link to Board C), 4 KB boot ROM |
| Clock | 12.5 MHz on the DE10-Lite |

Linux runs soft-float (built for `rv32ima`): Linux only uses an FPU when the D extension is
present, which this CPU doesn't have. The FPU is in the hardware and is tested on its own and
through the core tests.

## Quick start on how to run the tests

All commands run from the repo root in WSL or Linux. Tested with Verilator 4.226 on Ubuntu 22.04.
The other tools:

```bash
sudo apt install build-essential python3 libgtest-dev binutils-riscv64-unknown-elf device-tree-compiler
```

```bash
./tb/doit.sh                  # official IAC testbench (5 programs)
./tests/run_top_tb.sh         # all 20 CPU programs in tests/asm/, with and without the d-cache (40 runs)
./tests/run_all_tests.sh      # every testbench in this repo (48 scripts), logs saved to tests/results/
cd linux/sim && ./run_sim.sh opensbi   # OpenSBI on the CPU in simulation, about a minute
```

`run_all_tests.sh` includes `run_top_tb.sh` and `tests/tb/uart/run_uart_tb.sh` (the `uart`, `plic`
and `uart1` programs with the UARTs looped back), and writes a summary to `tests/results/summary.md`.

To boot Linux in simulation or on the board, and to run the PMP and two-board demos, see [`linux/README.md`](linux/README.md).

## Results

| What | Result | Evidence |
|---|---|---|
| Official testbench (`tb/`) | 5/5 pass | `tests/results/tb_doit.log` |
| All testbenches (`tests/`) | 48/48 pass, including 20 core programs with and without the d-cache | [`tests/results/summary.md`](tests/results/summary.md) |
| OpenSBI + Linux in simulation | OpenSBI starts, the kernel boots in S-mode with Sv32 | `dev_log/Boot_Linux/sim_logs/` |
| Linux on the DE10-Lite | boots to `buildroot login:` in about 27 min (with PMP enabled) | `dev_log/Boot_Linux/boot_log/2026-12-10_board_pmp_run1.log` |
| PMP on the board | Linux reading OpenSBI's memory or the CLINT is blocked (load access fault, cause 5) | `dev_log/Boot_Linux/boot_log/putty_two_fpga_sys_with_pmp_run3.log` |
| Board B and C link | accelerometer readings from Board C shown live in Linux on Board B (`/dev/ttyS1`) | `dev_log/Boot_Linux/boot_log/putty_two_fpga_sys_with_pmp_run3.log` |

## Repository layout

| Folder | What it holds |
|---|---|
| `rtl/` | The CPU (SystemVerilog) |
| `tb/` | Official IAC testbench (unchanged layout, needs `rtl/` beside it) |
| `tests/` | Our testbenches: unit tests per module, whole-CPU programs (`tests/asm/`), boot ROM tests, `run_all_tests.sh` |
| `linux/` | Everything to boot Linux: prebuilt images, device trees, kernel config, two Verilator sims |
| `fpga/` | DE10-Lite build: Quartus project, board programs, UART loader |
| `dev_log/` | Design notes and debugging logs for each part |