# Team Contributions (RISC-V Team 3)

A pipelined RV32I CPU with caches, extensions (M, F, A, Zifencei, privilege modes, MMU, PMP), memory and peripherals for the DE10-Lite FPGA, aimed at booting Linux.

**Team:** Ginger Jiang, Bertha Sheung, Honglin Zheng, Nicky Wang

---

## 1. Job allocation

### 1.1 Core CPU (both boards)

| # | Feature | Ginger | Bertha | Honglin | Nicky |
|---|---------|:------:|:------:|:-------:|:-----:|
| 1 | ALU and input muxes |  |  |  | X |
| 2 | Control unit and sign extension | X |  |  |  |
| 3 | Fetch |  |  | X |  |
| 4 | PC mux and result mux |  | X | * |  |
| 5 | Register file and pipeline registers |  |  |  | X |
| 6 | Hazard unit |  |  | X |  |
| 7 | Top level and integration | * | * | * | X |
| 8 | Data cache and LSU |  | X |  |  |
| 9 | Instruction cache |  | X |  |  |
| 10 | M extension: MDU | X |  |  |  |
| 11 | M extension: integration |  |  |  | X |
| 12 | A extension |  | X |  |  |
| 13 | Zifencei | * | X |  |  |
| 14 | Gshare predictor |  |  | X | * |
| 15 | Branch target buffer |  |  | X |  |
| 16 | FPGA build | * |  |  | X |
| 17 | Core tests and Vbuddy | X |  |  | X |
| - | READMEs and dev logs | X | X | * | * |

`X` - Main contributor, `*` - Partial contributor

### 1.2 Board B extensions (Linux)

| # | Feature | Ginger | Bertha | Honglin | Nicky |
|---|---------|:------:|:------:|:-------:|:-----:|
| B1 | Privilege unit |  |  | X | * |
| B2 | Trap controller |  |  | X |  |
| B3 | CLINT |  |  | X |  |
| B4 | PLIC |  |  | X |  |
| B5 | Supervisor mode | X |  |  |  |
| B6 | Sv32 MMU | X |  |  | * |
| B7 | PMP | * | * | X |  |
| B8 | SDRAM and arbiter | * | X |  | * |
| B9 | Boot ROM |  | X |  |  |
| B10 | UART | X |  |  | * |
| B11 | UART loader |  | X |  |  |
| B12 | Board B to C link |  |  | X |  |
| B13 | Linux in simulation | X |  |  | X |
| B14 | FPGA Linux boot | X | | | * |

`X` - Main contributor, `*` - Partial contributor

### 1.3 Board C extensions (flight controller)

| # | Feature | Ginger | Bertha | Honglin | Nicky |
|---|---------|:------:|:------:|:-------:|:-----:|
| C1 | F extension: FPU | X |  |  |  |
| C2 | F extension: integration |  |  |  | X |
| C3 | GPIO, 7-segment, SPI |  | X |  |  |
| C4 | watchdog| * | | X | |
| C5 | PWM | X |  |  |  |
| C6 | Integration and FPGA testing| X | | | |

`X` - Main contributor, `*` - Partial contributor

---

## 2. Feature descriptions

### 2.1 Core CPU

| # | Feature | What it does | Main modules |
|---|---------|--------------|--------------|
| 1 | ALU and input muxes | Computes results and Z/N/C/V branch flags; muxes pick the ALU inputs. | `alu.sv`, `srcAmux.sv`, `srcBmux.sv`, `fwdmux.sv` |
| 2 | Control unit and sign extension | Decodes instructions into control signals and extends immediates. | `control_unit.sv`, `sign_extend.sv` |
| 3 | Fetch | PC, instruction fetch and branch decision. | `pc_counter.sv`, `ifu.sv`, `branch_logic.sv`, `instr_mem.sv` |
| 4 | PC mux and result mux | Choose the next PC and the value written back. | `pc_mux.sv`, `resultmux.sv` |
| 5 | Register file and pipeline registers | 32 registers and the registers between the 5 stages. | `regfile.sv`, `pipe_*.sv` |
| 6 | Hazard unit | Forwarding, load-use and cache-miss stalls, and flushes on taken branches. | `hazard_unit.sv` |
| 7 | Top level and integration | Connects the stages and every extension. | `top.sv` |
| 8 | Data cache and LSU | Write-through caches: direct-mapped, 2-way, and 2-way with 4-word blocks. The LSU handles byte and halfword access. | `rtl/Cache/*`, `lsu.sv` |
| 9 | Instruction cache | Read-only direct-mapped cache in front of instruction memory. | `rtl/Cache/icache` |
| 10 | M extension: MDU | Multiplier and divider for the 8 RV32M instructions. | `rtl/mdu/*` |
| 11 | M extension: integration | Connects the MDU to the pipeline. | `mdu_execute.sv` |
| 12 | A extension | `lr.w`/`sc.w` and the AMO read-modify-write instructions. | `rtl/extensiona/*` |
| 13 | Zifencei | `fence.i` clears the instruction cache so newly written code can run. | `rtl/Cache/icache`, `hazard_unit.sv` |
| 14 | Gshare predictor | Predictor architecture and top-level predictor design, using global history. | `rtl/Gshare_predictor/*` |
| 15 | Branch target buffer | PC-based lookup and tag matching for predicted targets. | `branch_target_buffer.sv` |
| 16 | FPGA build | DE10-Lite Quartus project, pin assignments and build script. | `fpga/build.sh`, `de10_top.sv` |
| 17 | Core tests and Vbuddy | Assembly programs run on the whole CPU, plus F1 lights and PDF on Vbuddy. | `tests/asm/*`, `run_top_tb.sh` |
| - | READMEs and dev logs | Project README and each feature's dev log. | `README.md`, `dev_log/*` |

### 2.2 Board B extensions

| # | Feature | What it does | Main modules |
|---|---------|--------------|--------------|
| B1 | Privilege unit | Top-level coordination of CSR, exception, interrupt and trap logic, and pipeline integration. | `privilege_unit.sv`, `csr_*.sv` |
| B2 | Trap controller | Exception unit, interrupt unit and `wfi`. | `trap_controller_unit.sv`, `wfi_unit.sv` |
| B3 | CLINT | Local timer and software interrupts. | `clint.sv` |
| B4 | PLIC | Claim/complete handling and external interrupts to the CPU. | `plic.sv` |
| B5 | Supervisor mode | S-mode CSR views, trap delegation, `sret` and `sfence.vma`. | `rtl/smode/*` |
| B6 | MMU | Sv32 virtual memory: 16-entry TLB and page-table walker. | `rtl/mmu/*` |
| B7 | PMP | Blocks memory accesses outside the allowed regions. | `pmp_access_check.sv`, `rtl/pmp/*` |
| B8 | SDRAM and arbiter | Controller for the 64 MB SDRAM, shared by both caches and the page-table walker. | `rtl/Memory/*` |
| B9 | Boot ROM | Copies OpenSBI, the kernel and the device tree into RAM, then jumps to OpenSBI. | `tests/boot/*` |
| B10 | UART | Serial console for Linux. | `rtl/uart/*` |
| B11 | UART loader | Sends programs to the board over UART. | `fpga/uart_loader.s`, `uart_load.py` |
| B12 | Board B to C link | A second UART that connects board B to board C. | `rtl/board_B/*` |
| B13 | Linux in simulation | Verilator simulation that boots OpenSBI and Linux, used to find boot bugs. | `fpga/linux*` |

### 2.3 Board C extensions

| # | Feature | What it does | Main modules |
|---|---------|--------------|--------------|
| C1 | F extension: FPU | Single-precision FMA, divide/sqrt, compare and conversions, with its own register file. | `rtl/fpu/*`, `fp_regfile.sv` |
| C2 | F extension: integration | Connects the FPU to the pipeline, with FP hazards and `fcsr`. | `fpu_execute.sv`, `fp_*.sv` |
| C3 | GPIO, 7-segment, SPI | Board I/O, the display, and SPI for the accelerometer. | `rtl/gpio`, `rtl/seg7`, `rtl/spi` |
| C4 | PWM and watchdog | PWM for the servo, and a watchdog that resets the CPU if software hangs. | `rtl/pwm`, `rtl/watchdog` |

---

## 3. Dev logs

### 3.1 Core CPU

| # | Feature | Dev log |
|---|---------|---------|
| 1-7 | Pipeline | [Design stage](dev_log/CPU_core/pipelined_cpu/pipelined_cpu_design_stage.md), [Pipelined CPU](dev_log/CPU_core/pipelined_cpu/pipelined_cpu.md), [Pipelined CPU with cache](dev_log/CPU_core/pipelined_cpu_with_cache/pipelined_cpu_with_cache.md) |
| 4 | PC mux and result mux | [PC mux](dev_log/CPU_core/pc_mux.md), [Result mux](dev_log/CPU_core/result_mux.md) |
| 6 | Hazard unit | [Hazard unit](dev_log/Hazard_unit/Hazard_Unit_Log.md) |
| 8 | Data cache and LSU | [Cache and LSU](dev_log/Cache_LSU/README.md) |
| 9 | Instruction cache | [I-cache](dev_log/ICache/icache.md) |
| 10 | M extension: MDU | [Divider](dev_log/MDU/stage1_divider/stage1_divider.md), [Multiplier](dev_log/MDU/stage2_multiplier/stage2_multiplier.md), [MDU top](dev_log/MDU/stage3_top/stage3_top.md) |
| 11 | M extension: integration | [MDU integration](dev_log/CPU_core/mdu_integration/mdu_integration.md) |
| 12 | A extension | [Extension A](dev_log/Extensiona/extensiona.md) |
| 13 | Zifencei | [Zifencei](dev_log/Fencei/Fencei.md) |
| 14-15 | Gshare predictor and BTB | [Gshare predictor](dev_log/Gshare_predictor/gshare_predictor_%20dev_log.md) |

### 3.2 Board B extensions

| # | Feature | Dev log |
|---|---------|---------|
| B1-B4 | Privilege unit, traps, CLINT, PLIC | [Privilege top](dev_log/privilege_mode/privilege_mode_top_dev_log.md), [CSR unit](dev_log/privilege_mode/csr_unit_dev_log.md), [Traps and interrupts](dev_log/privilege_mode/trap_and_interrupt_dev_log.md) |
| B6 | MMU | [Page-table walker](dev_log/MMU/stage1_ptw/stage1_ptw.md), [TLB and translation](dev_log/MMU/stage2_TLB+translate/stage2_TLB+translate.md) |
| B7 | PMP | [PMP checker](dev_log/PMP/pmp.md), [PMP enable](dev_log/PMP/pmp_enable.md) |
| B8 | SDRAM and arbiter | [SDRAM](dev_log/SDRAM/sdram.md) |
| B9 | Boot ROM | [Boot ROM](dev_log/Bootrom/Bootrom.md) |
| B10 | UART | [UART](dev_log/UART/uart.md) |
| B11 | UART loader | [UART loader](dev_log/UART_loader/uart_loader.md) |

### 3.3 Board C extensions

| # | Feature | Dev log |
|---|---------|---------|
| C1 | F extension: FPU | [Planning](dev_log/FPU/stage1_planning/stage1.md), [FMA](dev_log/FPU/stage2_fma/stage2_fma.md), [Div/sqrt](dev_log/FPU/stage3_divsqrt/stage3_divsqrt.md), [Non-computational](dev_log/FPU/stage4_noncomp/stage4_noncomp.md), [Conversions](dev_log/FPU/stage5_conv/stage5_conv.md), [Arbiter and top](dev_log/FPU/stage6_arbiter+top/stage6_arbiter+top.md), [Quartus analysis](dev_log/FPU/stage7_quartus_analysis/stage7_quartus_analysis.md) |
| C2 | F extension: integration | [FPU integration](dev_log/CPU_core/fpu_integration/fpu_integration.md) |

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

