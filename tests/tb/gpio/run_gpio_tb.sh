#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."

RTL="$PWD/rtl/gpio"
TB="$PWD/tests/tb/gpio"

EXTRA=()
if [ "$(uname)" == "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    EXTRA=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi

mkdir -p obj_dir
verilator -Wall -Wno-UNUSEDSIGNAL --cc --exe --build -j 0 \
    "$RTL/gpio.sv" \
    "$TB/gpio_tb.cpp" \
    --top-module gpio -Mdir "$PWD/obj_dir/gpio" -o Vgpio \
    "${EXTRA[@]}" > /dev/null

./obj_dir/gpio/Vgpio
