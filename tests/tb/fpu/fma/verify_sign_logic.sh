verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module sign_logic \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/sign_logic.sv \
  sign_logic_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vsign_logic