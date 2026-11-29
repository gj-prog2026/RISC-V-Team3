verilator -Wall --cc --exe --build  \
  --top-module unpack \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/unpack.sv \
  unpack_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vunpack