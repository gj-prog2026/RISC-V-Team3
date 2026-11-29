verilator -Wall --cc --exe --build -Wno-UNUSED \
  --top-module normaliser \
  ../../../rtl/fpu/common/fpu_pkg.sv ../../../rtl/fpu/fma/normaliser.sv \
  normaliser_tb.cpp \
  -LDFLAGS "-lgtest -lpthread"

./obj_dir/Vnormaliser