#!/bin/bash
# run from repo root: ./tests/extensiona/run_amo_mux_tb.sh
set -e
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
[[ "$(uname)" == Darwin ]] && export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall -Wno-UNUSED --cc --trace --exe --build -j "$(nproc)" \
    rtl/extensiona/amo_mux.sv tests/extensiona/amo_mux_tb.cpp \
    --top-module amo_mux -o Vamo_mux
./obj_dir/Vamo_mux