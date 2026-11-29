#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module divsqrt_top \
  -y ../../../../rtl/fpu/divsqrt -y ../../../../rtl/fpu/common \
  ../../../../rtl/fpu/common/fpu_pkg.sv  ../../../../rtl/fpu/divsqrt/divsqrt_top.sv \
  divsqrt_top_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vdivsqrt_top