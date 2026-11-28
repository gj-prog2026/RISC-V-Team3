#!/bin/bash
set -e

verilator -Wall --cc --exe --build \
  --top-module mul_top \
  -y ../../../../rtl/mdu/mul -y ../../../../rtl/mdu/common \
  ../../../../rtl/mdu/common/mdu_pkg.sv ../../../../rtl/mdu/mul/mul_top.sv \
  mul_top_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vmul_top