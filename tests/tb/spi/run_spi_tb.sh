#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."

RTL="$PWD/rtl/spi"
TB="$PWD/tests/tb/spi"

EXTRA=()
if [ "$(uname)" == "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    EXTRA=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi

mkdir -p obj_dir
verilator -Wall -Wno-UNUSED --cc --exe --build -j "$(nproc)" \
    "$RTL/spi_master.sv" \
    "$TB/spi_tb.cpp" \
    --top-module spi_master -Mdir "$PWD/obj_dir/spi" -o Vspi_master \
    "${EXTRA[@]}" > /dev/null

./obj_dir/spi/Vspi_master
