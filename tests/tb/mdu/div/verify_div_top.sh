#!/bin/bash
set -e

verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module div_top \
  -y ../../../../rtl/mdu/div -y ../../../../rtl/mdu/common \
  ../../../../rtl/mdu/common/mdu_pkg.sv ../../../../rtl/mdu/div/div_top.sv \
  div_top_tb.cpp \
  -CFLAGS "-ffp-contract=off -frounding-math" \
  -LDFLAGS "-lgtest -lpthread -lm"

./obj_dir/Vdiv_top