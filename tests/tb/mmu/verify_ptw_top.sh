#!/bin/bash
set -e

RTL=../../../rtl/mmu        # adjust to where your MMU .sv files live

rm -rf obj_dir
verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY --assert \
    --top-module ptw_top \
    -y "$RTL" \
    "$RTL/ptw_top.sv" ptw_top_tb.cpp \
    -CFLAGS "-std=c++17" \
    -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vptw_top