verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fpu_rounder \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/common/fpu_rounder.sv \
  rounder_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfpu_rounder