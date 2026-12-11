#!/bin/bash
# run from repo root: ./tests/extensiona/run_amo_fsm_tb.sh
set -e
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
[[ "$(uname)" == Darwin ]] && export SDKROOT=$(xcrun --show-sdk-path)
rm -rf obj_dir
verilator -Wall --cc --trace --exe --build -j "$(nproc)" \
    rtl/extensiona/amo_fsm.sv tests/extensiona/amo_fsm_tb.cpp \
    --top-module amo_fsm -o Vamo_fsm
./obj_dir/Vamo_fsm
