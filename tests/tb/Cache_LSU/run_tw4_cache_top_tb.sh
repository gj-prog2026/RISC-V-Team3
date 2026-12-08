#!/bin/bash
# Stage 2: LSU + tw4 cache + main memory (tw4_cache_top)
# can be run from anywhere, e.g.  ./run_tw4_cache_top_tb.sh
set -e
cd "$(dirname "$0")/../../.."
MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++ AR=/usr/bin/ar RANLIB=/usr/bin/ranlib")
if [ "$(uname)" = "Darwin" ]; then  # Mac: use Apple clang
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/Cache/twoway4
T=$PWD/tests/tb/Cache_LSU/twoway4
rm -rf obj_dir/tw4_cache_top && mkdir -p obj_dir/tw4_cache_top   # always a clean build
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM -Wno-DECLFILENAME --cc --exe --build -j 0 "${MK[@]}" \
    $R/tw4_lsu.sv $R/tw4_data_cache.sv $R/tw4_main_memory.sv $R/tw4_cache_top.sv \
    $T/tw4_cache_top_tb_top.sv $T/tw4_cache_top_tb.cpp \
    --top-module tw4_cache_top_tb_top --prefix Vtw4_cache_top -Mdir $PWD/obj_dir/tw4_cache_top -o Vtw4_cache_top > /dev/null
./obj_dir/tw4_cache_top/Vtw4_cache_top
