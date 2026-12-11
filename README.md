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
| B1 | Privilege modes |  |  | X | * |
| B2 | Supervisor mode | X |  |  |  |
| B3 | Sv32 MMU | X |  |  | * |
| B4 | PMP | * | X | X |  |
| B5 | SDRAM and arbiter | * | X |  | * |
| B6 | Boot ROM |  | X |  |  |
| B7 | UART | X |  |  | * |
| B8 | UART loader |  | X |  |  |
| B9 | Board B to C link |  |  | X |  |
| B10 | Linux in simulation | X |  |  | X |
| B11 | FPGA Linux boot | X | | | * |

`X` - Main contributor, `*` - Partial contributor

### 1.3 Board C extensions (microcontroller)

| # | Feature | Ginger | Bertha | Honglin | Nicky |
|---|---------|:------:|:------:|:-------:|:-----:|
| C1 | F extension: FPU | X |  |  |  |
| C2 | F extension: integration |  |  |  | X |
| C3 | GPIO, 7-segment, SPI |  | X |  |  |
| C4 | Watchdog| * | | X | |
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
| B1 | Privilege modes | CSRs, traps, interrupts, CLINT timer and PLIC. | `rtl/privilege_mode/*` |
| B2 | Supervisor mode | S-mode CSR views, trap delegation, `sret` and `sfence.vma`. | `rtl/smode/*` |
| B3 | MMU | Sv32 virtual memory: 16-entry TLB and page-table walker. | `rtl/mmu/*` |
| B4 | PMP | Blocks memory accesses outside the allowed regions. | `pmp_access_check.sv`, `rtl/pmp/*` |
| B5 | SDRAM and arbiter | Controller for the 64 MB SDRAM, shared by both caches and the page-table walker. | `rtl/Memory/*` |
| B6 | Boot ROM | Copies OpenSBI, the kernel and the device tree into RAM, then jumps to OpenSBI. | `tests/boot/*` |
| B7 | UART | Serial console for Linux. | `rtl/uart/*` |
| B8 | UART loader | Sends programs to the board over UART. | `fpga/uart_loader.s`, `uart_load.py` |
| B9 | Board B to C link | A second UART that connects board B to board C. | `rtl/board_B/*` |
| B10 | Linux in simulation | Verilator simulation that boots OpenSBI and Linux, used to find boot bugs. | `fpga/linux*` |
| B11 | FPGA Linux boot | Booting OpenSBI and Linux on the DE10-Lite board. | `fpga/linux*` |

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
| B1 | Privilege modes | [Privilege top](dev_log/privilege_mode/privilege_mode_top_dev_log.md), [CSR unit](dev_log/privilege_mode/csr_unit_dev_log.md), [Traps and interrupts](dev_log/privilege_mode/trap_and_interrupt_dev_log.md) |
| B3 | MMU | [MMU overview](dev_log/MMU/README.md), [Page-table walker](dev_log/MMU/stage1_ptw/README.md), [TLB and translation](dev_log/MMU/stage2_TLB+translate/README.md) |
| B4 | PMP | [PMP checker](dev_log/PMP/pmp.md), [PMP enable](dev_log/PMP/pmp_enable.md) |
| B5 | SDRAM and arbiter | [SDRAM](dev_log/SDRAM/sdram.md) |
| B6 | Boot ROM | [Boot ROM](dev_log/Bootrom/Bootrom.md) |
| B7 | UART | [UART](dev_log/Peripherals/UART/uart.md) |
| B8 | UART loader | [UART loader](dev_log/UART_loader/uart_loader.md) |
| B9 | Board B to C link | [Connecting the FPGAs](dev_log/Connect_FPGAs/debug_log.md) |
| B10-B11 | Linux boot (simulation and FPGA) | [Booting Linux](dev_log/Boot_Linux/README.md) |

### 3.3 Board C extensions

| # | Feature | Dev log |
|---|---------|---------|
| C1 | F extension: FPU | [FPU log index](dev_log/FPU/README.md): [Planning](dev_log/FPU/stage1_planning/README.md), [FMA](dev_log/FPU/stage2_fma/README.md), [Div/sqrt](dev_log/FPU/stage3_divsqrt/README.md), [Non-computational](dev_log/FPU/stage4_noncomp/README.md), [Conversions](dev_log/FPU/stage5_conv/README.md), [Arbiter and top](dev_log/FPU/stage6_arbiter+top/README.md), [Quartus analysis](dev_log/FPU/stage7_quartus_analysis/README.md), [Demo](dev_log/FPU/stage8_demo/stage8_demo.md) |
| C2 | F extension: integration | [FPU integration](dev_log/CPU_core/fpu_integration/fpu_integration.md) |
| C3-C5 | Peripherals: GPIO, 7-segment, SPI, PWM, UART | [Peripherals overview](dev_log/Peripherals/peripherals.md), [GPIO](dev_log/Peripherals/GPIO/README.md), [7-segment](dev_log/Peripherals/SEG7/README.md), [SPI](dev_log/Peripherals/SPI/README.md), [PWM](dev_log/Peripherals/PWM/pwm.md), [UART](dev_log/Peripherals/UART/uart.md) |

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

The project's work is held on the branches below.
> Note: for the rtl used in the demo, please refer to `cpu/rv32imaf-linux` and `cpu/rv32imaf-mcu`. The main branch is mainly used for documentation.

| Branch | What it holds |
|--------|---------------|
| `main` | Core CPU, cache, FPU, MDU, branch prediction, privilege unit, PLIC |
| `cpu/rv32imaf-linux` | Board B (Linux): RV32IMAF core that boots OpenSBI and Linux in simulation and on the DE10-Lite. Adds M/S/U privilege modes, Sv32 MMU, PMP, 64 MB SDRAM with burst-filled i-cache, UART0 console, UART1 link to Board C, 4 KB boot ROM, UART loader and the `linux/` build and simulation files |
| `cpu/rv32imaf-mcu` | Board C (flight controller): RV32IMAF core with the FPU plus GPIO, 7-segment, SPI, PWM and watchdog peripherals, UART, and FPGA test programs (F1 lights, accelerometer over UART, PWM sweep, FPU PID loop) |
| `Lab4` | Earlier Lab 4 single-cycle CPU (kept, but not counted in the tables above) |
