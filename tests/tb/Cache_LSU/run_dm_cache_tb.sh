#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."
MAKEFLAGS_OPT=()
if [[ "$(uname)" == "Darwin" ]]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MAKEFLAGS_OPT=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
RTL=$PWD/rtl/Cache/directmap
TB=$PWD/tests/tb/Cache_LSU/directmap
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --cc --trace --exe --build -j 0 \
    "${MAKEFLAGS_OPT[@]}" \
    $RTL/data_cache.sv $RTL/main_memory.sv $TB/dm_cache_tb_top.sv $TB/dm_cache_tb.cpp \
    --top-module dm_cache_tb_top -Mdir obj_dir -o Vdm_cache_tb_top
./obj_dir/Vdm_cache_tb_top