#!/bin/bash
# pmp csrs + three checkers, 20 directed checks
set -e
cd "$(dirname "$0")/../../.."
MK=()
if [ "$(uname)" = "Darwin" ]; then
    export SDKROOT=$(xcrun --show-sdk-path)
    MK=(-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++")
fi
R=$PWD/rtl/pmp
T=$PWD/tests/tb/pmp
rm -rf obj_dir/pmp && mkdir -p obj_dir/pmp
verilator -Wall --cc --exe --build -j 0 "${MK[@]}" \
    $R/pmp_checker.sv $R/pmp_regs.sv $R/pmp.sv $T/pmp_tb.cpp \
    --top-module pmp -Mdir $PWD/obj_dir/pmp -o Vpmp > /dev/null
./obj_dir/pmp/Vpmp
