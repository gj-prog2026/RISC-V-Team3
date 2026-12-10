#!/bin/bash
# run from repo root: ./tests/extensiona/run_amo_alu_tb.sh
set -e
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
[[ "$(uname)" == Darwin ]] && export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall --cc --trace --exe --build -j "$(nproc)" \
    rtl/extensiona/amo_alu.sv tests/extensiona/amo_alu_tb.cpp \
    --top-module amo_alu -o Vamo_alu
./obj_dir/Vamo_alu