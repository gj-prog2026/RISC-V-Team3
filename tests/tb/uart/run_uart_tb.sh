#!/bin/bash
#runs tests/asm/uart.s and plic.s on the cpu with uart_rx tied to uart_tx (top_uart_loop.sv), with and without the cache
#reuses top_tb.cpp, --prefix Vtop keeps the class name
cd "$(dirname "$0")/../../.."
PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
eval "$(awk '/^R=rtl$/{p=1} p{print} p&&/"$/{exit}' tests/run_top_tb.sh)"   #same SRCS as run_top_tb.sh
mkdir -p tests/build
pass=0; fail=0
for dc in 0 1; do
    obj=obj_dir/uart_cache$dc
    rm -rf $obj && mkdir -p $obj
    verilator -Wall -Wno-fatal --trace --cc $SRCS tests/tb/uart/top_uart_loop.sv --top-module top_uart_loop --prefix Vtop \
        -GDATA_CACHE=$dc --exe "$PWD/tests/tb/top_tb.cpp" --Mdir $obj -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" \
        --build -j 4 > tests/build/verilator_uart$dc.log 2>&1 || { echo "build failed, see tests/build/verilator_uart$dc.log"; tail -20 tests/build/verilator_uart$dc.log; exit 1; }
    for name in uart plic uart1; do
        b=tests/build/$name
        { cat tests/asm/$name.s; echo; } | ${PREFIX}as -march=rv32ima_zicsr_zifencei -mabi=ilp32 -o $b.o &&
        ${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $b.elf $b.o &&
        ${PREFIX}objcopy -O binary -j .text $b.elf $b.bin || exit 1
        od -An -tx1 -v $b.bin | tr -s ' ' '\n' | sed '/^$/d' > tests/test_instr_bytes.mem
        log=tests/build/${name}_cache$dc.log
        if ./$obj/Vtop 600D 40000 > $log 2>&1; then
            echo "$name DATA_CACHE=$dc: PASS ($(sed -n 's/.*after \([0-9]*\).*/\1/p' $log | head -1) cycles)"; ((pass++))
        else echo "$name DATA_CACHE=$dc: FAIL, see $log"; ((fail++)); fi
        grep "^\[uart\]" $log | sed 's/^/    /'
    done
    rm -f top_*.vcd
done
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
