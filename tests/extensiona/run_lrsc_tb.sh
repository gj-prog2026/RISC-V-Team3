#!/bin/bash
set -e
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
[[ "$(uname)" == Darwin ]] && export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall -Wno-UNUSED --cc --trace --exe --build -j "$(nproc)" \
    rtl/extensiona/lrsc.sv tests/extensiona/lrsc_tb.cpp \
    --top-module lrsc -o Vlrsc
./obj_dir/Vlrsc