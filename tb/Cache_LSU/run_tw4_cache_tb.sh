#!/bin/bash
# Stage 1: tw4 cache + main memory, no LSU
# can be run from anywhere, e.g.  ./run_tw4_cache_tb.sh
set -e
cd "$(dirname "$0")/../.."             # this script lives in the repo root
MK=()
if [ "$(uname)" = "Darwin" ]; then  # Mac: use Apple clang
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/Cache/twoway4
T=$PWD/tb/Cache_LSU/twoway4
rm -rf obj_dir/tw4_cache && mkdir -p obj_dir/tw4_cache   # always a clean build
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --trace --exe --build -j 0 "${MK[@]}" \
    $R/tw4_data_cache.sv $R/tw4_main_memory.sv \
    $T/tw4_cache_tb_top.sv $T/tw4_cache_tb.cpp \
    --top-module tw4_cache_tb_top -Mdir $PWD/obj_dir/tw4_cache -o Vtw4_cache_tb_top > /dev/null
./obj_dir/tw4_cache/Vtw4_cache_tb_top
