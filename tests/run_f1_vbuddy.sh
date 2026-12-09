#!/bin/bash
# Runs the F1 starting lights program (tests/asm/f1.s) on the pipelined CPU with Vbuddy
# (tests/vbuddy/f1_tb.cpp). The lights are a0[7:0] on the LED bar.
#
# Usage (from anywhere):
#   ./tests/run_f1_vbuddy.sh [cache 0|1] [DELAY]
#   e.g.  ./tests/run_f1_vbuddy.sh            with cache, default speed
#         ./tests/run_f1_vbuddy.sh 0 150000   no cache, lights twice as fast
#
# DELAY is the number of delay-loop iterations between lights (default in f1.s).
# Needs tests/vbuddy.cpp (v1.4) and vbuddy.cfg in the repo root.

cd "$(dirname "$(realpath "$0")")/.."      # repo root

dc=${1:-1}
PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
[[ -n $2 ]] && DEFSYM="--defsym DELAY=$2"
[[ -f tests/vbuddy.cpp ]] || { echo "tests/vbuddy.cpp not found"; exit 1; }
[[ -f vbuddy.cfg ]]       || { echo "vbuddy.cfg not found in the repo root"; exit 1; }

R=rtl
SRCS="$R/fpu/common/fpu_pkg.sv $R/mdu/common/mdu_pkg.sv $R/top.sv $R/ifu.sv $R/pc_counter.sv
      $R/Gshare_predictor/gshare_unit.sv $R/Gshare_predictor/gshare_logic.sv $R/Gshare_predictor/branch_target_buffer.sv $R/instr_mem.sv
      $R/pipe_FD.sv $R/pipe_DE.sv $R/pipe_EM.sv $R/pipe_MW.sv
      $R/control_unit.sv $R/regfile.sv $R/sign_extend.sv
      $R/fwdmux.sv $R/srcAmux.sv $R/srcBmux.sv $R/alu.sv $R/branch_logic.sv
      $R/resultmux.sv $R/hazard_unit.sv $R/data_mem.sv
      $R/Cache/twoway4/tw4_cache_top.sv $R/Cache/twoway4/tw4_lsu.sv
      $R/Cache/twoway4/tw4_data_cache.sv $R/Cache/twoway4/tw4_main_memory.sv
      $R/Cache/directmap/data_cache.sv $R/Cache/icache/icache.sv $R/Cache/icache/icache_lines.sv $R/Memory/burst_adapter.sv $R/Memory/mem_arbiter.sv $R/uart/uart_top.sv $R/uart/uart_reg.sv $R/uart/uart_baud.sv $R/uart/uart_tx.sv $R/uart/uart_rx.sv $R/uart/uart_status.sv $R/privilege_mode/privilege_unit.sv $R/privilege_mode/csr_file.sv $R/privilege_mode/csr_access_check.sv $R/privilege_mode/csr_alu.sv $R/privilege_mode/exception_unit.sv $R/privilege_mode/interrupt_unit.sv $R/privilege_mode/trap_controller_unit.sv $R/privilege_mode/wfi_unit.sv $R/privilege_mode/system_decoder.sv $R/privilege_mode/instruction_check.sv $R/privilege_mode/pmp_access_check.sv $R/privilege_mode/clint.sv $R/privilege_mode/plic.sv $R/mmu/mmu_top.sv $R/mmu/mmu_translate_en.sv $R/mmu/mmu_tlb.sv $R/mmu/mmu_walk_arb.sv $R/mmu/mmu_perm_check.sv $R/mmu/mmu_pa_form.sv $R/mmu/mmu_fault.sv $R/mmu/ptw_top.sv $R/mmu/ptw_fsm.sv $R/mmu/ptw_addr.sv $R/mmu/ptw_regs.sv $R/mmu/pte_decode.sv
      $R/extensiona/amo_alu.sv $R/extensiona/amo_fsm.sv $R/extensiona/amo_mux.sv $R/extensiona/lrsc.sv
      $R/mdu_execute.sv $R/mdu/mdu_top.sv $R/mdu/common/mdu_decode.sv
      $(ls $R/mdu/div/*.sv $R/mdu/mul/*.sv)
      $R/fp_decode.sv $R/pipe_fp_DE.sv $R/pipe_fp_bit.sv $R/fp_hazard.sv $R/fp_regfile.sv
      $R/fpu_execute.sv $R/fpu/fpu_top.sv
      $(ls $R/fpu/common/*.sv | grep -v fpu_pkg) $(ls $R/fpu/fma/*.sv $R/fpu/divsqrt/*.sv $R/fpu/noncomp/*.sv $R/fpu/conv/*.sv)"

mkdir -p tests/build
b=tests/build/f1
{ cat tests/asm/f1.s; echo; } | ${PREFIX}as $DEFSYM -march=rv32imaf_zicsr_zifencei -mabi=ilp32 -o $b.o &&
${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $b.elf $b.o &&
${PREFIX}objcopy -O binary -j .text $b.elf $b.bin || exit 1
od -An -tx1 -v $b.bin | tr -s ' ' '\n' | sed '/^$/d' > tests/test_instr_bytes.mem

# no --trace: the program runs for millions of cycles, so a waveform would be huge and slow
obj=obj_dir/f1_cache$dc
rm -rf $obj && mkdir -p $obj
verilator -Wall -Wno-fatal --cc $SRCS --top-module top -GDATA_CACHE=$dc -O3 \
    --exe "$PWD/tests/vbuddy/f1_tb.cpp" --Mdir $obj --build -j 4 > tests/build/verilator_f1.log 2>&1 \
    || { echo "Build failed (see tests/build/verilator_f1.log)"; tail -20 tests/build/verilator_f1.log; exit 1; }

echo "When all the lights go out, press the Vbuddy button. Press q here to quit."
./$obj/Vtop
