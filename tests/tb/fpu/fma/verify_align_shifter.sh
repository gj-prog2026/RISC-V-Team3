verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module align_shifter \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/align_shifter.sv \
  align_shifter_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Valign_shifter