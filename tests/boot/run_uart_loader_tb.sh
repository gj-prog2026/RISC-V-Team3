#!/bin/bash
# Runs fpga/programs/uart_loader.s in the boot rom (with the data cache, as on the board) and
# tests/tb/uart_loader_tb.cpp plays the PC on the uart: ping, bad crc, baud change,
# several records, then 'G' to tests/boot/loader_target.S, which checks what was loaded.
#
# Needs verilator, the RISC-V binutils and dtc
# Usage: ./tests/boot/run_uart_loader_tb.sh [fast divisor, default 2]
cd "$(dirname "$(realpath "$0")")/../.."      # repo root
set -e
PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
B=tests/boot/build
mkdir -p $B
AS="${PREFIX}as -march=rv32ima_zicsr_zifencei -mabi=ilp32 -I tests/boot"

build() {   # build <source> <name> <link address>
    $AS -o $B/$2.o $1
    ${PREFIX}ld -m elf32lriscv -Ttext=$3 -e main -o $B/$2.elf $B/$2.o
    ${PREFIX}objcopy -O binary -j .text $B/$2.elf $B/$2.bin
}
build fpga/programs/uart_loader.s         uart_loader   0xBFC00000
build tests/boot/loader_target.S loader_target 0x80400000
dtc -I dts -O dtb -o $B/board.dtb linux/dts/board.dts

rom_size=$(wc -c < $B/uart_loader.bin)
echo "uart loader: $rom_size bytes (the boot rom holds 512)"
[[ $rom_size -le 512 ]] || { echo "loader too big"; exit 1; }
od -An -tx1 -v $B/uart_loader.bin | tr -s ' ' '\n' | sed '/^$/d' > program.hex; : > data.hex

# same file list as tests/run_top_tb.sh
R=rtl
SRCS=$(awk '/^R=rtl$/{p=1;next} p&&/^SRCS="/{q=1} q{print} q&&/"$/{exit}' tests/run_top_tb.sh | sed 's/^SRCS="//; s/"$//')
eval "SRCS=\"$SRCS\""

obj=obj_dir/uart_loader
rm -rf $obj && mkdir -p $obj
verilator -Wall -Wno-fatal --cc $SRCS --top-module top -GDATA_CACHE=1 \
    --exe "$PWD/tests/tb/uart_loader_tb.cpp" --Mdir $obj -CFLAGS "-std=c++17 -O1" \
    --build -j 4 > $B/verilator_uart_loader.log 2>&1 || { echo "build failed, see $B/verilator_uart_loader.log"; exit 1; }
./$obj/Vtop $B/loader_target.bin $B/board.dtb ${1:-2}
