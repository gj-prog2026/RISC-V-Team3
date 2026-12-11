#!/bin/bash
set -e

RTL=../../../rtl/mmu

rm -rf obj_dir
verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY --assert \
    --top-module mmu_top \
    -y "$RTL" \
    "$RTL/mmu_top.sv" mmu_top_tb.cpp \
    -CFLAGS "-std=c++17" \
    -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vmmu_top