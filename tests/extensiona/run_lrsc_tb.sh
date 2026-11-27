#!/bin/bash
set -e
export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall -Wno-UNUSEDSIGNAL --cc --trace --exe --build -j 0 \
    -MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++" \
    rtl/extensiona/lrsc.sv tests/extensiona/lrsc_tb.cpp \
    --top-module lrsc -o Vlrsc
./obj_dir/Vlrsc