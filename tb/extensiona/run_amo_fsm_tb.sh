#!/bin/bash
# run from repo root: ./tb/extensiona/run_amo_fsm_tb.sh
set -e
export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall --cc --trace --exe --build -j 0 \
    -MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++" \
    rtl/extensiona/amo_fsm.sv tb/extensiona/amo_fsm_tb.cpp \
    --top-module amo_fsm -o Vamo_fsm
./obj_dir/Vamo_fsm
