#!/bin/bash
set -e

verilator -Wall --cc --exe --build \
  --top-module mdu_top \
  -y ../../../rtl/mdu -y ../../../rtl/mdu/div -y ../../../rtl/mdu/mul -y ../../../rtl/mdu/common \
  ../../../rtl/mdu/common/mdu_pkg.sv ../../../rtl/mdu/mdu_top.sv \
  mdu_top_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vmdu_top