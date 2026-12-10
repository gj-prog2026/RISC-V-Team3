verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fpu_lzc \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/common/fpu_lzc.sv \
  lzc_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfpu_lzc