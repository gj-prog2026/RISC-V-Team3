verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_align_shifter \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_align_shifter.sv \
  align_shifter_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfma_align_shifter