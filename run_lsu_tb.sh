#!/bin/bash
cd "$(dirname "$0")"
export SDKROOT=$(xcrun --show-sdk-path)
verilator -Wall --cc --exe --build -j 0 \
    -MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++" \
    $PWD/rtl/Cache/directmap/lsu.sv $PWD/tb/Cache_LSU/lsu_tb.cpp \
    --top-module lsu -Mdir obj_dir/lsu -o Vlsu && ./obj_dir/lsu/Vlsu