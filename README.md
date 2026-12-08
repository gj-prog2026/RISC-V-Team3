# Team Contributions (RISC-V Team 3)

A pipelined RV32I CPU with caches, extensions (M, F, A, Zifencei, privilege modes, MMU, PMP), memory and peripherals for the DE10-Lite FPGA, aimed at booting Linux.

**Team:** Ginger Jiang, Bertha Sheung, Honglin Zheng, Nicky Wang

---

## 1. Core CPU and job allocation

| Part | Feature | Main modules | Ginger | Bertha | Honglin | Nicky |
|------|---------|--------------|:------:|:------:|:-------:|:-----:|
| 1 | ALU and ALU input muxes | `alu.sv`, `srcAmux.sv`, `srcBmux.sv`, `fwdmux.sv` |  |  |  | X |
| 2 | Control unit and sign extension | `control_unit.sv`, `sign_extend.sv` | X |  |  |  |
| 3 | Fetch: PC, IFU and branch logic | `pc_counter.sv`, `ifu.sv`, `branch_logic.sv`, `instr_mem.sv` |  |  | X |  |
| 4 | PC mux and result mux | `pc_mux.sv`, `resultmux.sv` |  | X | * |  |
| 5 | Register file and pipeline registers | `regfile.sv`, `pipe_FD.sv`, `pipe_DE.sv`, `pipe_EM.sv`, `pipe_MW.sv` |  |  |  | X |
| 6 | Hazard unit (forwarding, stalls, flushes) | `hazard_unit.sv` |  |  | X |  |
| 7 | Pipeline top level and integration | `top.sv` | * | * | * | X |
| 8 | Data cache and LSU (direct-mapped, 2-way, 2-way 4-word) | `rtl/Cache/directmap`, `twoway`, `twoway4`, `lsu.sv` |  | X |  |  |
| 9 | Instruction cache | `rtl/Cache/icache` |  | X |  |  |
| 10 | Core tests and Vbuddy programs (F1, PDF) | `tests/asm/*`, `tests/tb/top_tb.cpp`, `run_top_tb.sh`, `run_*_vbuddy.sh` | X |  |  | X |

`X` - Main contributor, `*` - Partial contributor

## 2. Extensions and job allocation

| # | Extension | Main modules | Ginger | Bertha | Honglin | Nicky |
|---|-----------|--------------|:------:|:------:|:-------:|:-----:|
| E1 | M extension: multiply/divide unit | `rtl/mdu/*` | X |  |  |  |
| E2 | M extension: connected to the pipeline | `mdu_execute.sv` |  |  |  | X |
| E3 | F extension: floating point unit (FMA, div/sqrt, conversions, FP register file) | `rtl/fpu/*`, `fp_regfile.sv` | X |  |  |  |
| E4 | F extension: connected to the pipeline | `fpu_execute.sv`, `fp_decode.sv`, `fp_hazard.sv`, `pipe_fp_*.sv`, `fp_csr.sv` |  |  |  | X |
| E5 | A extension (atomics) | `rtl/extensiona/*` |  | X |  |  |
| E6 | Zifencei (`fence.i`) | `hazard_unit.sv`, `control_unit.sv`, `rtl/Cache/icache` |  | X |  |  |
| E7 | Gshare branch prediction: predictor architecture, top-level predictor design | `rtl/Gshare_predictor/*`, `gshare_logic.sv` |  |  | X | * |
| E8 | Branch Target Buffer (BTB): PC-based lookup, tag matching | `branch_target_buffer.sv` |  |  | X |  |
| E9 | Privilege modes: top-level coordination of CSR, exception, interrupt and trap logic, and CPU pipeline integration | `rtl/privilege_mode/*`, `privilege_unit.sv`, `rtl/privilege_mode/*`, `csr_file.sv`, `csr_alu.sv`, `csr_access_check.sv` |  |  | X | * |
| E10 | Trap controller: Exception unit, Interrupt unit, WFI | `exception_unit.sv`, `interrupt_unit.sv`, `trap_controller_unit.sv`, `wfi_unit.sv` |  |  | X |  |
| E11 | CLINT: local timer and software interrupt design| `clint.sv` |  |  | X |  |
| E12 | PLIC: claim/complete handling and external interrupt notification to the CPU | `plic.sv` |  |  | X |  |
| E13 | Supervisor mode | `rtl/smode/*` | X |  |  |  |
| E14 | MMU (Sv32 TLB and page-table walker) | `rtl/mmu/*` | X |  |  | * |
| E15 | PMP | `pmp_access_check.sv`, `rtl/pmp/*` | * | * | X |  |
| E16 | SDRAM controller and memory arbiter | `rtl/Memory/sdram_ctrl.sv`, `mem_arbiter.sv`, `sdram_model.sv` |  | X |  | * |
| E17 | Boot ROM and boot flow | `tests/boot/*` |  | X |  |  |
| E18 | UART | `rtl/uart/*` | X |  |  | * |
| E19 | UART program loader | `fpga/uart_loader.s`, `fpga/uart_load.py` |  | X |  |  |
| E20 | Peripherals: GPIO, 7-segment, SPI | `rtl/gpio`, `rtl/seg7`, `rtl/spi` |  | X |  |  |
| E21 | Peripherals: PWM, watchdog, board C wiring | `rtl/pwm`, `rtl/watchdog`, `fpga/programs/*` | X |  | * |  |
| E22 | Board B (second UART link) | `rtl/board_B/*` |  |  | X |  |
| E23 | FPGA build (DE10-Lite Quartus project and pins) | `fpga/build.sh`, `de10_top.sv`, `*.qsf`, `monitor.s` | * |  |  | X |
| E24 | Linux boot in simulation (OpenSBI, device tree) and debugging | `fpga/linux`, `fpga/linux_sdram` | X |  |  | X |
| - | READMEs and dev logs | `README.md`, `dev_log/*` | X | X | * | * |

`X` - Main contributor, `*` - Partial contributor

---

## 3. Feature descriptions

### Core CPU

| Part | Feature | What it does |
|------|---------|--------------|
| 1-7 | 5-stage pipeline | Fetch, decode, execute, memory and writeback, with registers between stages. The hazard unit forwards results, stalls on load-use and cache misses, and flushes on taken branches. |
| 8 | Data cache and LSU | Three write-through caches: direct-mapped, 2-way, and 2-way with 4-word blocks. The LSU handles byte and halfword loads and stores. |
| 9 | Instruction cache | Read-only direct-mapped cache in front of instruction memory. |
| 10 | Tests | Assembly programs run on the whole CPU, plus F1 lights and PDF on Vbuddy. |

### Extensions

| # | Extension | What it does |
|---|-----------|--------------|
| E1-E2 | M (multiply/divide) | Multiplier and divider for the 8 RV32M instructions. |
| E3-E4 | F (floating point) | Single-precision FPU (FMA, divide/sqrt, compare, conversions) with its own register file and `fcsr`. |
| E5 | A (atomics) | `lr.w`/`sc.w` and the AMO read-modify-write instructions. |
| E6 | Zifencei | `fence.i` clears the instruction cache so newly written code can run. |
| E7 | Branch prediction | Gshare predictor with a branch target buffer. |
| E8-E9 | Privilege modes | Machine and supervisor modes: CSRs, traps, interrupts, timer (CLINT) and interrupt controller (PLIC). |
| E10 | MMU | Sv32 virtual memory: 16-entry TLB and hardware page-table walker. |
| E11 | PMP | Blocks memory accesses outside the allowed regions. |
| E12 | SDRAM and arbiter | Controller for the board's 64 MB SDRAM, shared by the two caches and the page-table walker. |
| E13 | Boot ROM | Copies OpenSBI, the kernel and the device tree into RAM at reset, then jumps to OpenSBI. |
| E14-E15 | UART and loader | Serial console for Linux, and a loader that sends programs to the board over UART. |
| E16-E18 | Peripherals | GPIO, 7-segment, SPI (accelerometer), PWM (servo), watchdog, and a second UART linking boards B and C. |
| E19-E20 | FPGA and Linux | DE10-Lite Quartus build, and a simulation that boots OpenSBI and Linux to find boot bugs. |

---

## 4. Git identities

| Teammate | GitHub account |
|----------|----------------|
| Ginger Jiang | `gj-prog2026` |
| Bertha Sheung | `berthacmsheung` |
| Honglin Zheng | `Honglin186` |
| Nicky Wang | `nicky7seven` |

---

## 5. Branches

The branches below together hold all of the project's work. Every other branch is either already contained in one of them (merged or branched off and never changed since) or only repeats their commits.

| Branch | What it holds |
|--------|---------------|
| `main` | Core CPU, cache, FPU, MDU, branch prediction, privilege unit, PLIC |
| `cpu/boot-linux-with-fpu` | Linux-boot CPU with the FPU, the base of `feature/fpga-build`, `cpu/flight-controller` and `feature/linux-boot-debug` |
| `cpu/boot-linux-without-fpu` | Linux-boot CPU without FPU: SDRAM, UART, MMU, privilege, PMP enable |
| `cpu/flight-controller` | Board C peripherals (GPIO, 7-seg, SPI, PWM, watchdog) and FPGA builds |
| `feature/linux-boot-debug` | Linux boot in simulation and debugging |
| `feature/fpga-build` | FPGA build, SDRAM fixes, UART loader |
| `feature/smode` | Supervisor mode |
| `Lab4` | Earlier Lab 4 single-cycle CPU (kept, but not counted in the tables above) |

