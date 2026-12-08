#!/bin/bash
# GoogleTest unit tests for the i-cache (rtl/Cache/icache/icache.sv + directmap/data_cache.sv)
#   ./tests/tb/icache/run_icache_tb.sh
# test another version of icache.sv, e.g. the one before the fence.i fix:
#   git show fbb4c88:rtl/Cache/icache/icache.sv > /tmp/icache_old.sv
#   ICACHE=/tmp/icache_old.sv ./tests/tb/icache/run_icache_tb.sh
cd "$(dirname "$(realpath "$0")")/../../.."
ICACHE=${ICACHE:-rtl/Cache/icache/icache.sv}
obj=obj_dir/icache_tb
rm -rf $obj && mkdir -p $obj
verilator -Wall -Wno-fatal --cc --exe --build -j 4 \
    "$ICACHE" rtl/Cache/directmap/data_cache.sv \
    --top-module icache --Mdir $obj -o Vicache \
    "$PWD/tests/tb/icache/icache_tb.cpp" \
    -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" > $obj.log 2>&1 \
    || { echo "build failed, see $obj.log"; tail -20 $obj.log; exit 1; }
./$obj/Vicache
