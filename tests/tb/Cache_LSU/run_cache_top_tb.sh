#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."

RTL="$PWD/rtl/Cache/directmap"
TB="$PWD/tests/tb/Cache_LSU/directmap"

EXTRA=()
if [ "$(uname)" == "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    EXTRA=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi

mkdir -p obj_dir
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-UNUSEDPARAM --cc --exe --build -j 0 \
    "$RTL/lsu.sv" "$RTL/data_cache.sv" "$RTL/main_memory.sv" "$RTL/cache_top.sv" \
    "$TB/cache_top_tb.cpp" \
    --top-module cache_top -Mdir "$PWD/obj_dir/cache_top" -o Vcache_top \
    "${EXTRA[@]}" > /dev/null

./obj_dir/cache_top/Vcache_top
