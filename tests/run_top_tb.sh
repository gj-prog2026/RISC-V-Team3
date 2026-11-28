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
)

PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
GREEN=$(tput setaf 2 2>/dev/null); RED=$(tput setaf 1 2>/dev/null); RESET=$(tput sgr0 2>/dev/null)

if ! command -v ${PREFIX}as >/dev/null; then
    echo "${RED}${PREFIX}as not found. Install with: sudo apt install binutils-riscv64-unknown-elf${RESET}"
    exit 1
fi

R=rtl
SRCS="$R/top.sv $R/ifu.sv $R/pc_counter.sv $R/pc_mux.sv $R/instr_mem.sv
      $R/pipe_FD.sv $R/pipe_DE.sv $R/pipe_EM.sv $R/pipe_MW.sv
      $R/control_unit.sv $R/regfile.sv $R/sign_extend.sv
      $R/fwdmux.sv $R/srcAmux.sv $R/srcBmux.sv $R/alu.sv $R/branch_logic.sv
      $R/resultmux.sv $R/hazard_unit.sv $R/data_mem.sv
      $R/Cache/twoway4/tw4_cache_top.sv $R/Cache/twoway4/tw4_lsu.sv
      $R/Cache/twoway4/tw4_data_cache.sv $R/Cache/twoway4/tw4_main_memory.sv
      $R/Cache/icache/icache_stub.sv"

if [[ $# -eq 0 ]]; then VERSIONS=(0 1); else VERSIONS=("$@"); fi

mkdir -p tests/build tests/waves
total_pass=0; total_fail=0

for dc in "${VERSIONS[@]}"; do
    [[ $dc == 0 ]] && label="no cache" || label="with cache"
    echo
    echo "=== Pipelined CPU, $label (DATA_CACHE = $dc) ==="

    # 1. build the CPU for this version
    obj=obj_dir/top_cache$dc
    rm -rf $obj && mkdir -p $obj
    if ! verilator -Wall -Wno-fatal --trace --cc $SRCS --top-module top -GDATA_CACHE=$dc \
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
        { cat tests/asm/$name.s; echo; } | ${PREFIX}as -march=rv32i_zifencei -mabi=ilp32 -o $b.o &&
        ${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $b.elf $b.o &&
        ${PREFIX}objcopy -O binary -j .text $b.elf $b.bin || {
            echo "${RED}$name: assembly failed${RESET}"; ((total_fail++)); continue; }
        od -An -tx1 -v $b.bin | tr -s ' ' '\n' | sed '/^$/d' > tests/test_instr_bytes.mem

        # 3. run it from the repo root, then move its waveforms into tests/waves/
        log=tests/build/${name}_cache$dc.log
        ./$obj/Vtop "$expected" "$cycles" > $log 2>&1
        ok=$?
        for v in top_*.vcd; do [[ -f $v ]] && mv "$v" "tests/waves/${name}_cache${dc}_${v#top_}"; done
        if [[ $ok -eq 0 ]]; then
            cycles=$(grep -oP 'after \K[0-9]+' $log | head -1)
            printf "%-16s 0x%-8s ${GREEN}%-8s${RESET} %s\n" "$name" "$expected" "PASS" "$cycles"
            ((total_pass++))
        else
            got=$(grep -oP 'a0 = \K0x[0-9A-F]+' $log | head -1)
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
