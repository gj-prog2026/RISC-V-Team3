# AI Usage Declaration

## Team summary

All four team members used AI: Ginger, Bertha and Nicky used Claude (Anthropic), and Honglin used
ChatGPT (OpenAI). Most of the AI use was on verification and support code: unit testbenches and run
scripts, assembly test programs, Board C firmware, build scripts, and some integration wiring. Team
members also used AI to explain concepts, find reference material, review code for logic errors, and
give hints when debugging.

The architecture, the split of work, and most of the core RTL (FPU, MDU, MMU, privilege mode,
branch predictor, caches, pipeline) were designed and written by team members. All AI-written code
was reviewed, run against our RTL, and fixed where needed by the person listed, except where a row
says otherwise.

**Key:** *Whole* = the file was written by AI. *Partial* = AI-written lines inside a file the team
member wrote.

---

## Ginger

I wrote the RTL for the FPU, MDU, Sv32 MMU, S-mode support, UART and PWM, and the SDRAM burst logic,
`mem_arbiter.sv` and `ptw_fsm.sv`. I used Claude for explanations, design discussion and debugging hints.

| File(s) | Whole / Partial | What AI did | What I did |
|---|---|---|---|
| `tests/tb/fpu/`, `tests/tb/mdu/`, `tests/tb/mmu/`, `tests/tb/uart/`, `tests/tb/pwm/`, `tests/tb/privilege_mode/` – testbenches and run/verify scripts | Whole | Wrote the testbenches, the FPU reference-vector generator and the scripts | Wrote the RTL under test; ran the tests and debugged failures in the RTL and the testbenches |
| `tests/tb/icache/icache_tb.cpp`, `run_icache_tb.sh` | Whole | Wrote the original version | Ran it; later extended by Bertha |
| `tests/asm/pmp.s` | Whole | Wrote the PMP test program | Enabled PMP in the core and ran the test |
| `fpga/programs/` – `board_c_io.s`, `ram_test.s`, `pwm_sweep.s`, `uart_hello.s`, `accel_uart.s` | Whole | Wrote the Board C firmware (team decision so we could focus on hardware) | Ran it on the DE10-Lite (`uart_hello.s` not run); reviewed `accel_uart.s` in depth |
| `rtl/Memory/burst_adapter.sv`; `fpga/linux_sdram/pc_profile.py`, `add_timeline.py`; `pipetest.cpio` script | Whole | Wrote the burst adapter and the Linux-boot profiling/test scripts | Integrated the adapter with my SDRAM burst logic; used the scripts to debug the boot |
| `rtl/top.sv`, `fpga/de10_top.sv`, `fpga/pins_board.qsf`, `build.sh`, `make_rom.py`, `make_qsf.sh` | Partial | Wiring edits (PMP enable, Board C peripherals, burst adapter, G-sensor pins) and small build-script fixes | Placed the edits and checked them in simulation and Quartus |
| `tests/tb/memory/sdram_tb.cpp`, `sdram_model.sv`, `sdram_tb_top.sv`; `run_sdram_tb.sh`, `run_mem_arbiter_tb.sh`, `run_two_cache_tb.sh` | Partial | Burst tests and model checks; Verilator flag fixes | Wrote the burst RTL these test; ran and debugged |
| `tests/asm/priv_trap.s`, `priv_irq.s`, `mmu.s`, `plic.s`; `board_sim.dts`, `run_sim.sh`, `sim_tb.cpp` | Partial | Allow-all PMP entry lines; Linux simulation edits | Applied them so the tests pass with PMP enabled; ran the simulations |

---

## Bertha

| File(s) | Whole / Partial | What AI did | What I did |
|---|---|---|---|
| `tests/tb/Cache_LSU/directmap/dm_cache_tb.cpp`, `cache_top_tb.cpp`<br>`tests/tb/Cache_LSU/twoway/tw_cache_tb.cpp`, `tw_cache_top_tb.cpp`<br>`tests/tb/Cache_LSU/twoway4/tw4_cache_tb.cpp`, `tw4_cache_top_tb.cpp`<br>`tests/tb/Cache_LSU/run_*.sh` | Whole | Wrote the cache/LSU testbenches and run scripts | Wrote the cache RTL; ran and debugged |
| `tests/tb/resultmux_tb.cpp`, `run_resultmux_tb.sh` | Whole | Wrote the testbench and script | Ran it |
| `tests/boot/bootrom.S`, `memmap.inc`, `board.dts`, `fake_sbi.S`, `fake_kernel.S`, `mkflash.py`, `run_boot_tb.sh` | Whole | Wrote the boot-ROM test setup | Ran the boot tests |
| `tests/asm/fencei.s`, `tests/tb/fencei/fencei_tb.cpp`, `fencei_tb_top.sv`, `run_fencei_tb.sh` | Whole | Wrote the fence.i test and testbench | Ran them |
| `rtl/Memory/sdram_ctrl.sv`, `rtl/Memory/mem_arbiter.sv` | _Bertha to fill in_ | _Bertha to fill in_ | _Bertha to fill in_ (burst logic by Ginger – see her section) |
| `tests/tb/memory/sdram_model.sv`, `sdram_tb_top.sv`, `mem_system_tb_top.sv`, `two_cache_tb_top.sv`, `sdram_tb.cpp`, `mem_arbiter_tb.cpp`, `two_cache_tb.cpp`, `run_*.sh` | Whole | Wrote the SDRAM model, wrappers, testbenches and scripts | Ran and debugged (burst tests added by Ginger – see her section) |
| `rtl/Cache/icache/icache_lines.sv`, `tests/tb/icache/icache_tb.cpp`, `run_icache_tb.sh` | _Bertha to fill in_ | _Bertha to fill in_ | Extended the icache testbench (original by Ginger with Claude – see her section) |
| `tests/tb/uart_loader_tb.cpp`, `tests/boot/run_uart_loader_tb.sh`, `loader_target.S`, `fpga/uart_loader.s`, `uart_load.py`, `build.sh`, `sdram_diag.s` | Whole | Wrote the UART loader, its testbench and the FPGA scripts | Ran them on the board |

---

## Honglin

I used ChatGPT to check the connections between modules in privilege mode and the Gshare predictor,
find less obvious logic errors, find reference material, and generate testbenches.

| File(s) | Whole / Partial | What AI did | What I did |
|---|---|---|---|
| `tests/tb/privilege_mode/clint/clint_tb.cpp`<br>`tests/tb/privilege_mode/csr/csr_access_check/csr_access_check_tb.cpp`<br>`tests/tb/privilege_mode/csr/csr_alu/csr_alu_tb.cpp`<br>`tests/tb/privilege_mode/csr/csr_file/csr_file_tb.cpp`<br>`tests/tb/privilege_mode/csr/pmp_access_check/pmp_access_check_tb.cpp`<br>`tests/tb/privilege_mode/csr/system_decoder/system_decoder_tb.cpp`<br>`tests/tb/privilege_mode/hazard_unit/hazard_unit_tb.cpp`<br>`tests/tb/privilege_mode/plic/plic_tb.cpp`<br>`tests/tb/privilege_mode/privilege_unit/privilege_unit_tb.cpp`<br>`tests/tb/privilege_mode/trap_and_interrupt/exception_unit/exception_unit_tb.cpp`<br>`tests/tb/privilege_mode/trap_and_interrupt/interrupt_unit/interrupt_unit_tb.cpp`<br>`tests/tb/privilege_mode/trap_and_interrupt/trap_controller_unit/trap_controller_unit_tb.cpp`<br>`tests/tb/privilege_mode/trap_and_interrupt/wfi_unit/wfi_unit_tb.cpp` | Whole | Wrote the testbenches | Wrote the privilege-mode RTL; ran and debugged |
| `tests/tb/Gshare_predictor/branch_target_buffer/branch_target_buffer_tb.cpp`<br>`tests/tb/Gshare_predictor/gshare_logic/gshare_logic_tb.cpp`<br>`tests/tb/Gshare_predictor/gshare_unit/gshare_unit_tb.cpp`<br>`tests/tb/Gshare_predictor/hazard_unit/hazard_unit_tb.cpp`<br>`tests/tb/Gshare_predictor/ifu/ifu_tb.cpp` | Whole | Wrote the testbenches | Wrote the Gshare predictor RTL; ran and debugged |
| `rtl/watchdog/watchdog.sv` | Whole | Wrote the watchdog timer | Integrated and tested it |
| Privilege-mode and Gshare RTL | Review only | Checked connections between modules and pointed out possible logic errors | Wrote the RTL and decided which suggested fixes to apply |

---

## Nicky

| File(s) | Whole / Partial | What AI did | What I did |
|---|---|---|---|
| `rtl/fp_csr.sv`, `rtl/fp_decode.sv`, `rtl/fp_hazard.sv`, `rtl/fp_regfile.sv`, `rtl/fpu_execute.sv`, `rtl/mdu_execute.sv` | Whole | Wrote the FPU/MDU integration RTL | Integrated it into the core; ran the system tests |
| `tests/asm/branch_pred.s`, `fpu_arith.s`, `fpu_csr_mem.s`, `fpu_cvt.s`, `fpu_nonblock.s`, `mdu.s` | Whole | Wrote the test programs | Ran them on the full core |
| `rtl/top.sv` | Partial | Helped with parts of the wiring | Did the rest of the integration and checked it |
| `tests/run_top_tb.sh`, `run_top_vbuddy.sh`, `run_f1_vbuddy.sh`, `run_pdf_vbuddy.sh`; `rtl/instr_mem.sv`, `rtl/data_mem.sv`, `rtl/Cache/twoway4/tw4_main_memory.sv`; `tb/doit.sh` | Partial | Changed the memories and run scripts to use `program.hex`/`data.hex` so the project brief testbench runs | Applied the changes on a branch, verified the tests before merging |
