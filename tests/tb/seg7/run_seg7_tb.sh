#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."

RTL="$PWD/rtl/seg7"
TB="$PWD/tests/tb/seg7"

EXTRA=()
if [ "$(uname)" == "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    EXTRA=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi

mkdir -p obj_dir
verilator -Wall -Wno-UNUSED --cc --exe --build -j "$(nproc)" \
    "$RTL/seg7.sv" \
    "$TB/seg7_tb.cpp" \
    --top-module seg7 -Mdir "$PWD/obj_dir/seg7" -o Vseg7 \
    "${EXTRA[@]}" > /dev/null

./obj_dir/seg7/Vseg7
