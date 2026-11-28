#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module divsqrt_post \
  -y ../../../../rtl/fpu/common \
  ../../../../rtl/fpu/common/fpu_pkg.sv  ../../../../rtl/fpu/divsqrt/divsqrt_post.sv \
  divsqrt_post_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vdivsqrt_post