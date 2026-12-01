#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_top \
  -y ../../../../rtl/fpu/fma -y ../../../../rtl/fpu/common \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_top.sv \
  fma_top_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vfma_top