#!/bin/bash
cd "$(dirname "$0")/../../.."
MAKEFLAGS_OPT=()
if [[ "$(uname)" == "Darwin" ]]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MAKEFLAGS_OPT=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
mkdir -p obj_dir
verilator -Wall --cc --exe --build -j "$(nproc)" \
    "${MAKEFLAGS_OPT[@]}" \
    $PWD/rtl/Cache/directmap/lsu.sv $PWD/tests/tb/Cache_LSU/lsu_tb.cpp \
    --top-module lsu -Mdir obj_dir/lsu -o Vlsu && ./obj_dir/lsu/Vlsu