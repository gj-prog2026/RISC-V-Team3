#!/bin/bash
set -e
cd "$(dirname "$0")/../../.."

RTL="$PWD/rtl/pwm"
TB="$PWD/tests/tb/pwm"

mkdir -p obj_dir
verilator -Wall -Wno-UNUSED --cc --exe --build -j $(nproc) \
    "$RTL/pwm.sv" \
    "$TB/pwm_tb.cpp" \
    --top-module pwm -Mdir "$PWD/obj_dir/pwm" -o Vpwm \
    -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" > /dev/null

./obj_dir/pwm/Vpwm