verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module exp_compare \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/exp_compare.sv \
  exp_compare_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vexp_compare