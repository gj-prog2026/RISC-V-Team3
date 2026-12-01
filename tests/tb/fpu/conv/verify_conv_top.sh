#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module conv_top \
  -y ../../../../rtl/fpu/conv -y ../../../../rtl/fpu/common \
  ../../../../rtl/fpu/common/fpu_pkg.sv  ../../../../rtl/fpu/conv/conv_top.sv \
  conv_top_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vconv_top