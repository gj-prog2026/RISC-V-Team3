#!/bin/bash
set -e

RTL=../../../rtl/fpu

verilator -Wall --cc --exe --build -Wno-UNUSED -Wno-PINCONNECTEMPTY --assert \
  --top-module fpu_top \
  $(find $RTL -type d -printf '-y %p ') \
  $RTL/common/fpu_pkg.sv $RTL/fpu_top.sv \
  fpu_top_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vfpu_top