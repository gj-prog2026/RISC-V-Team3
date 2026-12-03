#!/bin/bash
# Step 3: mem_arbiter + sdram_ctrl + SDRAM model, three fake masters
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
rm -rf obj_dir/mem_arbiter && mkdir -p obj_dir/mem_arbiter
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --exe --build -j 0 "${MK[@]}" \
    $R/mem_arbiter.sv $R/sdram_ctrl.sv $T/sdram_model.sv $T/mem_system_tb_top.sv $T/mem_arbiter_tb.cpp \
    --top-module mem_system_tb_top -Mdir $PWD/obj_dir/mem_arbiter -o Vmem_system_tb_top > /dev/null
./obj_dir/mem_arbiter/Vmem_system_tb_top
