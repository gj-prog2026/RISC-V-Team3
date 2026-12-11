#!/bin/bash
# run from repo root: bash tests/tb/run_resultmux_tb.sh
set -e
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
MAKEFLAGS_MAC=()
if [[ "$(uname)" == "Darwin" ]]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MAKEFLAGS_MAC=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
rm -rf obj_dir/resultmux && mkdir -p obj_dir/resultmux
verilator -Wall --cc --exe --build -j "$(nproc)" "${MAKEFLAGS_MAC[@]}" \
    rtl/resultmux.sv $PWD/tests/tb/resultmux_tb.cpp \
    --top-module resultmux -o Vresultmux --Mdir obj_dir/resultmux
./obj_dir/resultmux/Vresultmux
