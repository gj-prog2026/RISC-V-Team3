verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module lzc \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/lzc.sv \
  lzc_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vlzc