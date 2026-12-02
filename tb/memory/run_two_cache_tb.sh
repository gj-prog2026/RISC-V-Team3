#!/bin/bash
# Step 4: D-cache + I-cache -> mem_arbiter -> sdram_ctrl -> SDRAM model
set -e
cd "$(dirname "$0")"
[ -d rtl/Memory ] || cd ../..
MK=()
if [ "$(uname)" = "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/Memory
T=$PWD/tb/memory
rm -rf obj_dir/two_cache && mkdir -p obj_dir/two_cache
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --exe --build -j 0 "${MK[@]}" \
    $T/tw4_data_cache_copy.sv $R/mem_arbiter.sv $R/sdram_ctrl.sv $T/sdram_model.sv $T/two_cache_tb_top.sv $T/two_cache_tb.cpp \
    --top-module two_cache_tb_top -Mdir $PWD/obj_dir/two_cache -o Vtwo_cache_tb_top > /dev/null
./obj_dir/two_cache/Vtwo_cache_tb_top
