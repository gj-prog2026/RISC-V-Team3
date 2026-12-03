#!/bin/bash
# Step 2: sdram_ctrl + SDRAM model, at 50 MHz and at 100 MHz
# run from the repo root:  bash tests/tb/memory/run_sdram_tb.sh
set -e
cd "$(dirname "$0")/../../.."
MK=()
if [ "$(uname)" = "Darwin" ]; then     # Mac: use Apple clang
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/Memory
T=$PWD/tests/tb/memory
for CLK in 20 10; do
    echo "=== clock period $CLK ns ==="
    rm -rf obj_dir/sdram_$CLK && mkdir -p obj_dir/sdram_$CLK
    verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --exe --build -j 0 "${MK[@]}" \
        -GCLK_NS=$CLK \
        $R/sdram_ctrl.sv $T/sdram_model.sv $T/sdram_tb_top.sv $T/sdram_tb.cpp \
        --top-module sdram_tb_top -Mdir $PWD/obj_dir/sdram_$CLK -o Vsdram_tb_top > /dev/null
    ./obj_dir/sdram_$CLK/Vsdram_tb_top
done
