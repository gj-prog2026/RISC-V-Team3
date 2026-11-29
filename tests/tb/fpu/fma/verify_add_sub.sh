verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module add_sub \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/add_sub.sv \
  add_sub_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vadd_sub