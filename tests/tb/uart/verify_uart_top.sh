#!/bin/bash
set -e

RTL=../../../rtl/uart 

rm -rf obj_dir
verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY --assert \
    --top-module uart_top \
    -y "$RTL" \
    "$RTL/uart_top.sv" uart_top_tb.cpp \
    -CFLAGS "-std=c++17" \
    -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vuart_top