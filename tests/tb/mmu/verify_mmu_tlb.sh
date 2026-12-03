#!/bin/bash
set -e

RTL=../../../rtl/mmu 
rm -rf obj_dir
verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY --assert \
    --top-module mmu_tlb \
    "$RTL/mmu_tlb.sv" mmu_tlb_tb.cpp \
    -CFLAGS "-std=c++17" \
    -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vmmu_tlb