#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module div_special_case \
  -y ../../../../rtl/mdu/common \
  ../../../../rtl/mdu/common/mdu_pkg.sv  ../../../../rtl/mdu/div/div_special_case.sv \
  div_special_case_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vdiv_special_case