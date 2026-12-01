#!/bin/bash
set -e

RTL=../../../../rtl/fpu

verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY \
  --top-module noncomp_top \
  -y $RTL/noncomp -y $RTL/common \
  $RTL/common/fpu_pkg.sv $RTL/noncomp/noncomp_top.sv \
  noncomp_top_tb.cpp \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vnoncomp_top