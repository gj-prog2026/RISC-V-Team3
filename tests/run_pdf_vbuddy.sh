#!/bin/bash
# Runs the reference program tests/reference/pdf.s (from the Project_Brief repo, unchanged) on the
# pipelined CPU and plots the pdf on Vbuddy (tests/vbuddy/pdf_tb.cpp).
#
# Usage (from anywhere):
#   ./tests/run_pdf_vbuddy.sh [gaussian|noisy|triangle] [cache 0|1]
#   e.g.  ./tests/run_pdf_vbuddy.sh noisy
#
# Needs tests/vbuddy.cpp and vbuddy.cfg in the repo root. Press q to quit.

cd "$(dirname "$(realpath "$0")")/.."      # repo root

data=${1:-gaussian}; dc=${2:-1}
PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
[[ -f tests/reference/$data.mem ]] || { echo "tests/reference/$data.mem not found"; exit 1; }
[[ -f tests/vbuddy.cpp ]] || { echo "tests/vbuddy.cpp not found"; exit 1; }
[[ -f vbuddy.cfg ]]       || { echo "vbuddy.cfg not found in the repo root"; exit 1; }

eval "$(awk '/^R=rtl$/{p=1} p{print} p&&/"$/{exit}' tests/run_top_vbuddy.sh)"   #same SRCS as run_top_vbuddy.sh

# assemble, same commands as "make reference" in the Project_Brief repo (tb/reference/Makefile)
mkdir -p tests/build
cd tests/build
${PREFIX}as -R -march=rv32im -mabi=ilp32 -o pdf.out ../reference/pdf.s || exit 1
${PREFIX}ld -melf32lriscv -e 0xBFC00000 -Ttext 0xBFC00000 -o pdf.out.reloc pdf.out
${PREFIX}objcopy -O binary -j .text pdf.out.reloc pdf.bin
od -v -An -t x1 pdf.bin | tr -s '\n' | awk '{$1=$1};1' > ../test_instr_bytes.mem
rm pdf.out pdf.out.reloc pdf.bin
cd ../..

# samples: bytes -> little-endian words, loaded at word 0x4000 (byte 0x10000), same as run_top_tb.sh
tr -s ' \n' '\n' < tests/reference/$data.mem | sed '/^$/d' |
    awk 'function pad(x){return length(x)<2?"0"x:x} BEGIN{print "@4000"} {b[n++]=$1}
         END{for(i=0;i<n;i+=4) printf "%s%s%s%s\n", pad(b[i+3]),pad(b[i+2]),pad(b[i+1]),pad(b[i])}' \
    > tests/build/pdf_$data.mem

obj=obj_dir/pdf_cache$dc
rm -rf $obj && mkdir -p $obj
verilator -Wall -Wno-fatal --cc $SRCS --top-module top -GDATA_CACHE=$dc -O3 --public-flat-rw \
    --exe "$PWD/tests/vbuddy/pdf_tb.cpp" --Mdir $obj --build -j 4 > tests/build/verilator_pdf.log 2>&1 \
    || { echo "Build failed (see tests/build/verilator_pdf.log)"; tail -20 tests/build/verilator_pdf.log; exit 1; }

echo "Plotting $data. Press q here to quit."
./$obj/Vtop "$data" +flash=tests/build/pdf_$data.mem
