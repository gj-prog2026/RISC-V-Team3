verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_normaliser \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_normaliser.sv \
  normaliser_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfma_normaliser