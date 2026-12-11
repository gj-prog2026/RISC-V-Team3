#!/bin/bash
# Builds the pipelined CPU (rtl/top.sv) and runs every program in PROGRAMS on it,
# with and without the data cache, using tests/tb/top_tb.cpp (GoogleTest).
#
# Usage:
#   ./tests/run_top_tb.sh        both versions
#   ./tests/run_top_tb.sh 0      no cache only   (DATA_CACHE = 0, data_mem)
#   ./tests/run_top_tb.sh 1      cache only      (DATA_CACHE = 1, tw4_cache_top)
#
# Needs verilator, GoogleTest and the RISC-V binutils
#   sudo apt install binutils-riscv64-unknown-elf
# For a different toolchain prefix:  RISCV_PREFIX=riscv32-unknown-elf- ./tests/run_top_tb.sh

cd "$(dirname "$(realpath "$0")")/.."      # repo root (instr_mem loads tests/test_instr_bytes.mem from here)

# program name : expected a0 in hex [: max cycles, default 100000]
PROGRAMS=(
    "core_selfcheck:600D"
    "addi_bne:FE"
    "li_add:3E8"
    "lbu_sub:12C"
    "jal_ret:35"
    "pdf:3C03:1000000"
    "fencei:F1"
    "atomics:A7"
    "mdu:600D"
    "fpu_arith:600D"
    "fpu_cvt:600D"
    "fpu_csr_mem:600D"
    "fpu_nonblock:600D"
    "fpu_older_write:600D"
    "fpu_pid:600D"
    "branch_pred:600D"
    "priv_csr:600D"
    "priv_trap:600D"
    "priv_irq:600D:200000"
    "mmu:600D"
    "pmp:600D"
)

PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
GREEN=$(tput setaf 2 2>/dev/null); RED=$(tput setaf 1 2>/dev/null); RESET=$(tput sgr0 2>/dev/null)

if ! command -v ${PREFIX}as >/dev/null; then
    echo "${RED}${PREFIX}as not found. Install with: sudo apt install binutils-riscv64-unknown-elf${RESET}"
    exit 1
fi

R=rtl
SRCS="$R/fpu/common/fpu_pkg.sv $R/mdu/common/mdu_pkg.sv $R/top.sv $R/ifu.sv $R/pc_counter.sv
      $R/Gshare_predictor/gshare_unit.sv $R/Gshare_predictor/gshare_logic.sv $R/Gshare_predictor/branch_target_buffer.sv $R/instr_mem.sv
      $R/pipe_FD.sv $R/pipe_DE.sv $R/pipe_EM.sv $R/pipe_MW.sv
      $R/control_unit.sv $R/regfile.sv $R/sign_extend.sv
      $R/fwdmux.sv $R/srcAmux.sv $R/srcBmux.sv $R/alu.sv $R/branch_logic.sv
      $R/resultmux.sv $R/hazard_unit.sv $R/data_mem.sv
      $R/Cache/twoway4/tw4_cache_top.sv $R/Cache/twoway4/tw4_lsu.sv
      $R/Cache/twoway4/tw4_data_cache.sv $R/Cache/twoway4/tw4_main_memory.sv
      $R/Cache/directmap/data_cache.sv $R/Cache/icache/icache.sv $R/Memory/mem_arbiter.sv $R/uart/uart_top.sv $R/uart/uart_reg.sv $R/uart/uart_baud.sv $R/uart/uart_tx.sv $R/uart/uart_rx.sv $R/uart/uart_status.sv $R/privilege_mode/privilege_unit.sv $R/privilege_mode/csr_file.sv $R/privilege_mode/csr_access_check.sv $R/privilege_mode/csr_alu.sv $R/privilege_mode/exception_unit.sv $R/privilege_mode/interrupt_unit.sv $R/privilege_mode/trap_controller_unit.sv $R/privilege_mode/wfi_unit.sv $R/privilege_mode/system_decoder.sv $R/privilege_mode/instruction_check.sv $R/privilege_mode/pmp_access_check.sv $R/privilege_mode/clint.sv $R/privilege_mode/plic.sv $R/mmu/mmu_top.sv $R/mmu/mmu_translate_en.sv $R/mmu/mmu_tlb.sv $R/mmu/mmu_walk_arb.sv $R/mmu/mmu_perm_check.sv $R/mmu/mmu_pa_form.sv $R/mmu/mmu_fault.sv $R/mmu/ptw_top.sv $R/mmu/ptw_fsm.sv $R/mmu/ptw_addr.sv $R/mmu/ptw_regs.sv $R/mmu/pte_decode.sv
      $R/extensiona/amo_alu.sv $R/extensiona/amo_fsm.sv $R/extensiona/amo_mux.sv $R/extensiona/lrsc.sv
      $R/mdu_execute.sv $R/mdu/mdu_top.sv $R/mdu/common/mdu_decode.sv
      $R/gpio/gpio.sv $R/seg7/seg7.sv $R/spi/spi_master.sv $R/watchdog/watchdog.sv $R/pwm/pwm.sv
      $(ls $R/mdu/div/*.sv $R/mdu/mul/*.sv)
      $R/fp_decode.sv $R/pipe_fp_DE.sv $R/pipe_fp_bit.sv $R/fp_hazard.sv $R/fp_regfile.sv
      $R/fpu_execute.sv $R/fpu/fpu_top.sv
      $(ls $R/fpu/common/*.sv | grep -v fpu_pkg) $(ls $R/fpu/fma/*.sv $R/fpu/divsqrt/*.sv $R/fpu/noncomp/*.sv $R/fpu/conv/*.sv)"

if [[ $# -eq 0 ]]; then VERSIONS=(0 1); else VERSIONS=("$@"); fi

mkdir -p tests/build tests/waves

# pdf.s reads its samples at 0x10000: bytes -> little-endian words, loaded at word 0x4000
tr -s ' \n' '\n' < tests/reference/gaussian.mem | sed '/^$/d' |
    awk 'function pad(x){return length(x)<2?"0"x:x} BEGIN{print "@4000"} {b[n++]=$1}
         END{for(i=0;i<n;i+=4) printf "%s%s%s%s\n", pad(b[i+3]),pad(b[i+2]),pad(b[i+1]),pad(b[i])}' \
    > tests/build/pdf_data.mem

total_pass=0; total_fail=0

for dc in "${VERSIONS[@]}"; do
    [[ $dc == 0 ]] && label="no cache" || label="with cache"
    echo
    echo "=== Pipelined CPU, $label (DATA_CACHE = $dc) ==="

    # 1. build the CPU for this version
    obj=obj_dir/top_cache$dc
    rm -rf $obj && mkdir -p $obj
    if ! verilator +define+FLASH_PRELOAD -Wall -Wno-fatal --trace --cc $SRCS --top-module top -GDATA_CACHE=$dc \
            --exe "$PWD/tests/tb/top_tb.cpp" --Mdir $obj \
            -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" \
            --build -j 4 > tests/build/verilator_cache$dc.log 2>&1; then
        echo "${RED}Build failed (see tests/build/verilator_cache$dc.log)${RESET}"
        tail -20 tests/build/verilator_cache$dc.log
        exit 1
    fi

    printf "%-16s %-10s %-8s %s\n" "Program" "Expected" "Result" "Cycles"
    for entry in "${PROGRAMS[@]}"; do
        IFS=: read -r name expected cycles <<< "$entry"; cycles=${cycles:-100000}
        b=tests/build/$name

        # 2. assemble, link at the reset PC, and write one byte per line for instr_mem
        { cat tests/asm/$name.s; echo; } | ${PREFIX}as -march=rv32imaf_zicsr_zifencei -mabi=ilp32 -o $b.o &&
        ${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $b.elf $b.o &&
        ${PREFIX}objcopy -O binary -j .text $b.elf $b.bin || {
            echo "${RED}$name: assembly failed${RESET}"; ((total_fail++)); continue; }
        od -An -tx1 -v $b.bin | tr -s ' ' '\n' | sed '/^$/d' > program.hex; : > data.hex

        # 3. run it from the repo root, then move its waveforms into tests/waves/
        log=tests/build/${name}_cache$dc.log
        extra=""
        [[ $name == pdf ]] && extra="100 +flash=tests/build/pdf_data.mem"   # 100 = hold cycles, then the preload
        ./$obj/Vtop "$expected" "$cycles" $extra > $log 2>&1
        ok=$?
        for v in top_*.vcd; do [[ -f $v ]] && mv "$v" "tests/waves/${name}_cache${dc}_${v#top_}"; done
        if [[ $ok -eq 0 ]]; then
            cycles=$(sed -n 's/.*after \([0-9]*\).*/\1/p' $log | head -1)        # sed, not grep -P, so it also works on macOS
            printf "%-16s 0x%-8s ${GREEN}%-8s${RESET} %s\n" "$name" "$expected" "PASS" "$cycles"
            ((total_pass++))
        else
            got=$(sed -n 's/.*a0 = \(0x[0-9A-F]*\).*/\1/p' $log | head -1)
            printf "%-16s 0x%-8s ${RED}%-8s${RESET} a0 = %s (see %s)\n" "$name" "$expected" "FAIL" "$got" "$log"
            ((total_fail++))
        fi
    done
done

echo
if [[ $total_fail -eq 0 ]]; then
    echo "${GREEN}All $total_pass runs passed.${RESET}"
else
    echo "${RED}$total_pass passed, $total_fail failed.${RESET}"; exit 1
fi
