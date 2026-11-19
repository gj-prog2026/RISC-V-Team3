#!/bin/bash
set -e
cd "$(dirname "$0")"
export SDKROOT=$(xcrun --show-sdk-path)
RTL=rtl/Cache/directmap
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --cc --trace --exe --build -j 0 \
    -MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++" \
    $RTL/data_cache.sv $RTL/main_memory.sv tb/cache/dm_cache_tb_top.sv tb/cache/dm_cache_tb.cpp \
    --top-module dm_cache_tb_top -Mdir obj_dir -o Vdm_cache_tb_top
./obj_dir/Vdm_cache_tb_top
