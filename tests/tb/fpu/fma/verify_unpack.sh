verilator -Wall -Wno-UNUSED --cc --exe --build  \
  --top-module fpu_unpack \
  ../../../../rtl/fpu/common/fpu_pkg.sv ../../../../rtl/fpu/common/fpu_unpack.sv \
  unpack_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vfpu_unpack