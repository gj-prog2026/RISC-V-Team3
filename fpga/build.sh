#!/bin/bash
# Builds the DE10-Lite bitstream for a RISC-V program, in one command (run in WSL).
#
#   ./build.sh                          programs/uart_loader.s (default: the Linux boot loader)
#   ./build.sh path/to/program.s        any program that fits in the 4 KB boot rom
#   ./build.sh program.s --no-compile   only regenerate the rom and the file list
#   ./build.sh program.s --program      compile, then program the board over USB-Blaster
#
# Steps:
#   1. assemble the program at the reset address 0xBFC00000 (same flags as tests/run_top_tb.sh)
#   2. write tests/test_instr_bytes.mem, then instr_mem_fpga.sv (make_rom.py). Quartus ignores
#      $readmemh on rtl/instr_mem.sv (asynchronous rom), so the board build uses this generated rom
#   3. rebuild de10_lite_sdram.qsf from the branch checked out in this repo (make_qsf.sh)
#   4. compile with Quartus from the command line, output in output_files/de10_lite_sdram.sof
#
# Needs: riscv64-unknown-elf binutils and python3 in WSL, and Quartus Prime Lite on Windows.
# If quartus_sh.exe isn't found, set QUARTUS_BIN to Quartus's bin64 folder, e.g.
#   QUARTUS_BIN=/mnt/c/altera_lite/25.1std/quartus/bin64 ./build.sh
set -e
cd "$(dirname "$(realpath "$0")")"

PROG=programs/uart_loader.s
COMPILE=1; PROGRAM=0
for a in "$@"; do
    case "$a" in
        --no-compile) COMPILE=0 ;;
        --program)    PROGRAM=1 ;;
        -*)           echo "unknown option $a"; exit 1 ;;
        *)            PROG="$a" ;;
    esac
done
[ -f "$PROG" ] || { echo "program not found: $PROG"; exit 1; }

PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
MARCH=$(grep -o -- '-march=[a-z0-9_]*' ../tests/run_top_tb.sh | head -1)
MARCH=${MARCH:--march=rv32ima_zicsr_zifencei}
B=output_files/rom
mkdir -p output_files tests

echo "== 1. assembling $PROG ($MARCH)"
{ cat "$PROG"; echo; } | ${PREFIX}as $MARCH -mabi=ilp32 -I ../tests/boot -o $B.o   # memmap.inc for uart_loader.s
${PREFIX}ld -m elf32lriscv -Ttext=0xBFC00000 -e main -o $B.elf $B.o
${PREFIX}objcopy -O binary -j .text $B.elf $B.bin
size=$(wc -c < $B.bin)
echo "   $size bytes (the boot rom holds 4096)"
[ "$size" -le 4096 ] || { echo "program too big for the boot rom"; exit 1; }

echo "== 2. boot rom"
od -An -tx1 -v $B.bin | tr -s ' ' '\n' | sed '/^$/d' > tests/test_instr_bytes.mem
python3 make_rom.py

echo "== 3. file list"
bash make_qsf.sh

[ $COMPILE -eq 1 ] || { echo "done (not compiled)"; exit 0; }

Q=""
for c in "${QUARTUS_BIN:+$QUARTUS_BIN/quartus_sh.exe}" quartus_sh.exe quartus_sh \
         /mnt/c/altera_lite/25.1std/quartus/bin64/quartus_sh.exe /mnt/c/intelFPGA_lite/25.1std/quartus/bin64/quartus_sh.exe; do
    [ -n "$c" ] && command -v "$c" >/dev/null 2>&1 && { Q="$c"; break; }
done
[ -n "$Q" ] || { echo "quartus_sh not found, set QUARTUS_BIN (see the top of this script)"; exit 1; }

echo "== 4. compiling with $Q (takes several minutes)"
"$Q" --flow compile de10_lite_sdram
echo "bitstream: output_files/de10_lite_sdram.sof"

if [ $PROGRAM -eq 1 ]; then
    echo "== 5. programming the board"
    "${Q%quartus_sh*}quartus_pgm${Q##*quartus_sh}" -m jtag -o "p;output_files/de10_lite_sdram.sof"
fi
