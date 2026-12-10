#!/bin/bash
# Boots the real OpenSBI firmware, and optionally Linux, on a Verilator simulation of this
# branch's CPU (rtl/). The UART output is printed to the terminal and saved to a log.
#
#   ./run_sim.sh opensbi           OpenSBI banner only, 60 million cycles (about a minute)
#   ./run_sim.sh linux             OpenSBI + Linux 6.12 + BusyBox up to "buildroot login:"
#                                  (about 4.5 billion cycles, 1-2 hours; Ctrl+C at the prompt)
#   ./run_sim.sh <mode> <cycles>   change the cycle limit
#
# The images come from Buildroot (see README.md), by default ../images (prebuilt, committed):
#   IMAGES=/path/to/images ./run_sim.sh linux
#
# The RTL is copied into work/ and two simulation-only changes are made to the copy, around
# the CPU (the CPU logic is unchanged, and rtl/ itself is never touched):
#   rtl/Cache/twoway4/tw4_main_memory.sv  128 MB instead of 32 MB
#   rtl/uart/uart_reg.sv                  prints each character written to the transmit register
#
# Needs: verilator, g++, make, python3, and dtc (only if board_sim.dts is changed)
set -e
cd "$(dirname "$(realpath "$0")")"

MODE=${1:-opensbi}
case "$MODE" in
    opensbi) CYCLES=${2:-60000000} ;;
    linux)   CYCLES=${2:-15000000000} ;;
    *)       echo "usage: $0 opensbi|linux [cycles]"; exit 1 ;;
esac
IMAGES=${IMAGES:-$(realpath ../images)}
[ -f "$IMAGES/fw_jump.bin" ] || { echo "no $IMAGES/fw_jump.bin (build Buildroot first, or set IMAGES)"; exit 1; }
[ "$MODE" = opensbi ] || [ -f "$IMAGES/Image" ] || { echo "no $IMAGES/Image"; exit 1; }

W=work
rm -rf $W && mkdir -p $W/tests
echo "== 1. copying rtl/ into $W/"
cp -r ../../rtl $W/
cp ../../tests/run_top_tb.sh $W/tests/

mkdir -p $W/tb
cp ../../tests/tb/memory/sdram_model.sv ../../tests/tb/sdram/top_sdram.sv $W/tb/

echo "== 2. simulation-only changes to the copy (128 MB memory, uart print)"
python3 - <<'PY'
p = 'work/rtl/Cache/twoway4/tw4_main_memory.sv'
s = open(p).read()
s = s.replace("logic [WIDTH-1:0] ram [0:8388607];", "logic [WIDTH-1:0] ram [0:(1<<25)-1];   //sim: 128 MB")
s = s.replace("ram[IAddr[24:2]]", "ram[IAddr[26:2]]").replace("ram[MemAddr[24:2]]", "ram[MemAddr[26:2]]")
open(p, 'w').write(s)
p = 'work/rtl/uart/uart_reg.sv'
s = open(p).read()
s = s.replace("assign thr_we_o = we_thr;",
              "assign thr_we_o = we_thr;\n"
              "always @(posedge clk) if (we_thr) begin $write(\"%c\", wdata_i); $fflush(); end   //sim: print tx")
open(p, 'w').write(s)
PY
grep -q "1<<25" $W/rtl/Cache/twoway4/tw4_main_memory.sv || { echo "tw4_main_memory.sv changed, update run_sim.sh"; exit 1; }
grep -q "sim: print tx" $W/rtl/uart/uart_reg.sv          || { echo "uart_reg.sv changed, update run_sim.sh"; exit 1; }

echo "== 3. device tree and memory image"
if [ board_sim.dts -nt board_sim.dtb ] || [ ! -f board_sim.dtb ]; then
    DTC=$(command -v dtc || echo "$HOME/buildroot/output/host/bin/dtc")
    "$DTC" -I dts -O dtb -o board_sim.dtb board_sim.dts
fi
MODE=$MODE IMAGES=$IMAGES python3 - <<'PY'
import os, struct
def wr(f, off, path):
    b = open(path, 'rb').read()
    b += b'\0' * (-len(b) % 4)
    f.write('@%08x\n' % (off >> 2))
    f.write('\n'.join('%08x' % w for (w,) in struct.iter_unpack('<I', b)) + '\n')
    print(f"   0x{0x80000000 + off:08x}  {os.path.basename(path)} ({len(b)} bytes)")
img = os.environ['IMAGES']
with open('work/mem.hex', 'w') as f:
    wr(f, 0x00000000, img + '/fw_jump.bin')            # OpenSBI
    if os.environ['MODE'] == 'linux':
        wr(f, 0x00400000, img + '/Image')              # kernel + BusyBox initramfs
        wr(f, 0x03800000, os.path.expanduser('~/pipetest/pipetest.cpio'))   # test initramfs
    wr(f, 0x03F00000, 'board_sim.dtb')                 # device tree (run within 64MB)
PY
cp rom.mem $W/program.hex                              # boot ROM (stub.S)
: > $W/data.hex                                        # empty: the memories load data.hex, Linux images come from +flash

echo "== 4. building with verilator (a few minutes)"
cd $W
eval "$(awk '/^R=rtl$/{p=1} p{print} p&&/"$/{exit}' tests/run_top_tb.sh)"
verilator +define+FLASH_PRELOAD +define+FLASH_PRELOAD --trace -Wno-fatal -Wno-lint -Wno-style --cc $SRCS rtl/Memory/sdram_ctrl.sv tb/sdram_model.sv tb/top_sdram.sv --top-module top_sdram --prefix Vtop \
    --exe "$PWD/../sim_tb.cpp" --Mdir obj_dir -CFLAGS "-std=c++17 -O1" \
    --build -j "$(nproc)" > verilator.log 2>&1 \
    || { echo "build failed, see $(pwd)/verilator.log"; tail -20 verilator.log; exit 1; }

echo "== 5. running $MODE for up to $CYCLES cycles, uart output below (also in ${MODE}_output.txt)"
echo
./obj_dir/Vtop "$CYCLES" +flash=mem.hex 2>&1 | tee ../${MODE}_output.txt
