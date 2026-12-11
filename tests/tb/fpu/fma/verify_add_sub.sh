verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_add_sub \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_add_sub.sv \
  add_sub_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfma_add_sub