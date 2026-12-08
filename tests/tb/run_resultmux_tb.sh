#!/bin/bash
# run from repo root: bash tests/tb/run_resultmux_tb.sh
set -e
MAKEFLAGS_MAC=()
if [[ "$(uname)" == "Darwin" ]]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MAKEFLAGS_MAC=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
rm -rf obj_dir/resultmux && mkdir -p obj_dir/resultmux
verilator -Wall --cc --exe --build -j 0 "${MAKEFLAGS_MAC[@]}" \
    rtl/resultmux.sv $PWD/tests/tb/resultmux_tb.cpp \
    --top-module resultmux -o Vresultmux --Mdir obj_dir/resultmux
./obj_dir/resultmux/Vresultmux
