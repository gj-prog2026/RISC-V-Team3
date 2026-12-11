verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module fma_sign_logic \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/fma/fma_sign_logic.sv \
  sign_logic_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfma_sign_logic