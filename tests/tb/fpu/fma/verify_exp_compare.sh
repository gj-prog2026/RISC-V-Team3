verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_exp_compare \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_exp_compare.sv \
  exp_compare_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfma_exp_compare