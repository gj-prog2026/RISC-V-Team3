#!/bin/bash
# Stage 1: 2-way cache + main memory, no LSU. Run from the repo root.
set -e
cd "$(dirname "$0")/../../.."
# on a Mac, use Apple clang (same fix as run_cache_top_tb_mac.sh)
MK=()
if [ "$(uname)" = "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/Cache/twoway
T=$PWD/tests/tb/Cache_LSU/twoway
mkdir -p obj_dir/tw_cache
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --trace --exe --build -j 0 "${MK[@]}" \
    $R/tw_data_cache.sv $R/tw_main_memory.sv \
    $T/tw_cache_tb_top.sv $T/tw_cache_tb.cpp \
    --top-module tw_cache_tb_top -Mdir $PWD/obj_dir/tw_cache -o Vtw_cache_tb_top > /dev/null
./obj_dir/tw_cache/Vtw_cache_tb_top
