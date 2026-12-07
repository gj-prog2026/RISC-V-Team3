#!/bin/bash
# Builds and runs the fence.i unit testbench (tests/tb/fencei/fencei_tb.cpp):
# control_unit decode, hazard_unit stalls/flushes, icache_stub flush handshake.
#
# Usage:
#   ./tests/tb/fencei/run_fencei_tb.sh
# Waveforms go to tests/waves/fencei.vcd

cd "$(dirname "$(realpath "$0")")/../../.."      # repo root
R=rtl
obj=obj_dir/fencei_tb
rm -rf $obj
mkdir -p tests/waves

if ! verilator -Wall -Wno-fatal --trace --cc tests/tb/fencei/fencei_tb_top.sv \
        $R/control_unit.sv $R/hazard_unit.sv $R/Cache/icache/icache_stub.sv \
        --top-module fencei_tb_top \
        --exe "$PWD/tests/tb/fencei/fencei_tb.cpp" --Mdir $obj \
        -CFLAGS "-std=c++17" --build -j 4 > $obj.log 2>&1; then
    echo "Build failed (see $obj.log)"
    tail -20 $obj.log
    exit 1
fi

./$obj/Vfencei_tb_top
