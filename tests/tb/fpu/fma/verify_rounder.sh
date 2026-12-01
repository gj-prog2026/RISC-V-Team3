verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module rounder \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/rounder.sv \
  rounder_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vrounder