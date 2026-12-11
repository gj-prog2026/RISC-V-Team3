#!/bin/bash
# Stage 2: LSU + 2-way cache + main memory through tw_cache_top. Run from the repo root.
set -e
cd "$(dirname "$0")/../../.."
# on a Mac, use Apple clang (same fix as run_cache_top_tb_mac.sh)
MK=()
if [ "$(uname)" = "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++ AR=/usr/bin/ar")
fi
R=$PWD/rtl/Cache/twoway
T=$PWD/tests/tb/Cache_LSU/twoway
mkdir -p obj_dir/tw_cache_top
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --exe --build -j 0 "${MK[@]}" \
    $R/tw_lsu.sv $R/tw_data_cache.sv $R/tw_main_memory.sv $R/tw_cache_top.sv \
    $T/tw_cache_top_tb.cpp \
    --top-module tw_cache_top -Mdir $PWD/obj_dir/tw_cache_top -o Vtw_cache_top > /dev/null
./obj_dir/tw_cache_top/Vtw_cache_top
