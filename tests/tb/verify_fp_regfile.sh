#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fp_regfile \
  -y ../../rtl \
  ../../rtl/fp_regfile.sv \
  fp_regfile_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vfp_regfile