#!/bin/bash
set -e

RTL=../../../rtl/fpu

verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY \
  --top-module fpu_arbiter \
  -y $RTL/common \
  $RTL/common/fpu_pkg.sv $RTL/common/fpu_arbiter.sv \
  fpu_arbiter_tb.cpp \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vfpu_arbiter