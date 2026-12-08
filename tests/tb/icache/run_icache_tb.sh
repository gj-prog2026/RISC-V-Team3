#!/bin/bash
# i-cache (icache.sv + the direct-mapped data_cache) on its own
set -e
cd "$(dirname "$0")/../../.."

EXTRA=()
if [ "$(uname)" == "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    EXTRA=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi

mkdir -p obj_dir
verilator -Wall -Wno-UNUSEDSIGNAL -Wno-PINCONNECTEMPTY -Wno-fatal --cc --exe --build -j 0 \
    "$PWD/rtl/Cache/directmap/data_cache.sv" "$PWD/rtl/Cache/icache/icache.sv" \
    "$PWD/tests/tb/icache/icache_tb.cpp" \
    --top-module icache -Mdir "$PWD/obj_dir/icache" -o Vicache \
    "${EXTRA[@]}" > /dev/null

./obj_dir/icache/Vicache
