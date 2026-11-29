#!/bin/bash
# run from repo root: ./tests/extensiona/run_amo_mux_tb.sh
set -e
export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall -Wno-UNUSEDSIGNAL --cc --trace --exe --build -j 0 \
    -MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++" \
    rtl/extensiona/amo_mux.sv tests/extensiona/amo_mux_tb.cpp \
    --top-module amo_mux -o Vamo_mux
./obj_dir/Vamo_mux