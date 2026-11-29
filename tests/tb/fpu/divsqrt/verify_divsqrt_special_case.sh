#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module divsqrt_special_case \
  -y ../../../../rtl/fpu/common \
  ../../../../rtl/fpu/common/fpu_pkg.sv  ../../../../rtl/fpu/divsqrt/divsqrt_special_case.sv \
  divsqrt_special_case_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vdivsqrt_special_case