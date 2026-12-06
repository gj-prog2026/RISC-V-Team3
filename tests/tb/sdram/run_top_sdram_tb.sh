#!/bin/bash
#runs the run_top_tb.sh programs on the cpu with the sdram (DATA_CACHE = 1, USE_SDRAM = 1)
#reuses top_tb.cpp, --prefix Vtop keeps the class name
cd "$(dirname "$0")/../../.."
PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
eval "$(awk '/^R=rtl$/{p=1} p{print} p&&/"$/{exit}' tests/run_top_tb.sh)"   #same SRCS as run_top_tb.sh
SRCS="$SRCS $R/Memory/sdram_ctrl.sv tests/tb/memory/sdram_model.sv tests/tb/sdram/top_sdram.sv"
obj=obj_dir/top_sdram
rm -rf $obj && mkdir -p $obj tests/build
verilator -Wall -Wno-fatal --trace --cc $SRCS --top-module top_sdram --prefix Vtop \
    --exe "$PWD/tests/tb/top_tb.cpp" --Mdir $obj -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" \
    --build -j 4 > tests/build/verilator_sdram.log 2>&1 || { echo "build failed, see tests/build/verilator_sdram.log"; tail -20 tests/build/verilator_sdram.log; exit 1; }
pass=0; fail=0
#no pdf, its samples get preloaded into tw4_main_memory and the sdram starts empty
for entry in core_selfcheck:600D addi_bne:FE li_add:3E8 lbu_sub:12C jal_ret:35 fencei:F1 atomics:A7 mdu:600D \
             fpu_arith:600D fpu_cvt:600D fpu_csr_mem:600D fpu_nonblock:600D fpu_older_write:600D branch_pred:600D; do
    IFS=: read -r name expected <<< "$entry"; b=tests/build/$name
    { cat tests/asm/$name.s; echo; } | ${PREFIX}as -march=rv32imaf_zicsr_zifencei -mabi=ilp32 -o $b.o &&
    ${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $b.elf $b.o &&
    ${PREFIX}objcopy -O binary -j .text $b.elf $b.bin
    od -An -tx1 -v $b.bin | tr -s ' ' '\n' | sed '/^$/d' > tests/test_instr_bytes.mem
    log=tests/build/${name}_sdram.log
    if ./$obj/Vtop "$expected" 200000 > $log 2>&1 && ! grep -q "SDRAM ERROR" $log; then
        echo "$name PASS ($(sed -n 's/.*after \([0-9]*\).*/\1/p' $log | head -1) cycles)"; ((pass++))
    else echo "$name FAIL, see $log"; ((fail++)); fi
    rm -f top_*.vcd
done
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
