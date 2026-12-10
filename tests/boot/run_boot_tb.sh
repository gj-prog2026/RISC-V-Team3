#!/bin/bash
# Builds the boot rom, fake opensbi/kernel and the dtb, packs them into flash.mem
# and runs the CPU until a0 = 0xB007, with and without the data cache.
#
# Needs verilator, GoogleTest, the RISC-V binutils and dtc
# Usage:
#   ./tests/boot/run_boot_tb.sh        both versions
#   ./tests/boot/run_boot_tb.sh 1      cache only
cd "$(dirname "$(realpath "$0")")/../.."      # repo root

PREFIX=${RISCV_PREFIX:-riscv64-unknown-elf-}
B=tests/boot/build
mkdir -p $B
AS="${PREFIX}as -march=rv32i_zifencei -mabi=ilp32 -I tests/boot"
LD="${PREFIX}ld -m elf32lriscv"

build() {   # build <name> <link address>
    $AS -o $B/$1.o tests/boot/$1.S &&
    $LD -Ttext=$2 -e main -o $B/$1.elf $B/$1.o &&
    ${PREFIX}objcopy -O binary -j .text $B/$1.elf $B/$1.bin
}

set -e
build bootrom     0xBFC00000
build fake_sbi    0x80000000
build fake_kernel 0x80400000
dtc -I dts -O dtb -o $B/board.dtb linux/dts/board.dts
python3 tests/boot/mkflash.py $B/fake_sbi.bin $B/fake_kernel.bin $B/board.dtb $B/flash.mem 0x01000000   # FLASH_BASE 0x81000000, as the sim memory sees it

rom_size=$(wc -c < $B/bootrom.bin)
echo "boot ROM: $rom_size bytes (instr_mem holds 512)"
[[ $rom_size -le 512 ]] || { echo "boot ROM too big"; exit 1; }
od -An -tx1 -v $B/bootrom.bin | tr -s ' ' '\n' | sed '/^$/d' > program.hex; : > data.hex
set +e

R=rtl
SRCS="$R/fpu/common/fpu_pkg.sv $R/mdu/common/mdu_pkg.sv $R/top.sv $R/ifu.sv $R/pc_counter.sv
      $R/Gshare_predictor/gshare_unit.sv $R/Gshare_predictor/gshare_logic.sv $R/Gshare_predictor/branch_target_buffer.sv $R/instr_mem.sv
      $R/pipe_FD.sv $R/pipe_DE.sv $R/pipe_EM.sv $R/pipe_MW.sv
      $R/control_unit.sv $R/regfile.sv $R/sign_extend.sv
      $R/fwdmux.sv $R/srcAmux.sv $R/srcBmux.sv $R/alu.sv $R/branch_logic.sv
      $R/resultmux.sv $R/hazard_unit.sv $R/data_mem.sv
      $R/Cache/twoway4/tw4_cache_top.sv $R/Cache/twoway4/tw4_lsu.sv
      $R/Cache/twoway4/tw4_data_cache.sv $R/Cache/twoway4/tw4_main_memory.sv
      $R/Cache/directmap/data_cache.sv $R/Cache/icache/icache.sv $R/Cache/icache/icache_lines.sv $R/Memory/burst_adapter.sv $R/Memory/mem_arbiter.sv $R/uart/uart_top.sv $R/uart/uart_reg.sv $R/uart/uart_baud.sv $R/uart/uart_tx.sv $R/uart/uart_rx.sv $R/uart/uart_status.sv $R/privilege_mode/privilege_unit.sv $R/privilege_mode/csr_file.sv $R/privilege_mode/csr_access_check.sv $R/privilege_mode/csr_alu.sv $R/privilege_mode/exception_unit.sv $R/privilege_mode/interrupt_unit.sv $R/privilege_mode/trap_controller_unit.sv $R/privilege_mode/wfi_unit.sv $R/privilege_mode/system_decoder.sv $R/privilege_mode/instruction_check.sv $R/privilege_mode/pmp_access_check.sv $R/privilege_mode/clint.sv $R/privilege_mode/plic.sv $R/mmu/mmu_top.sv $R/mmu/mmu_translate_en.sv $R/mmu/mmu_tlb.sv $R/mmu/mmu_walk_arb.sv $R/mmu/mmu_perm_check.sv $R/mmu/mmu_pa_form.sv $R/mmu/mmu_fault.sv $R/mmu/ptw_top.sv $R/mmu/ptw_fsm.sv $R/mmu/ptw_addr.sv $R/mmu/ptw_regs.sv $R/mmu/pte_decode.sv
      $R/extensiona/amo_alu.sv $R/extensiona/amo_fsm.sv $R/extensiona/amo_mux.sv $R/extensiona/lrsc.sv
      $R/mdu_execute.sv $R/mdu/mdu_top.sv $R/mdu/common/mdu_decode.sv
      $(ls $R/mdu/div/*.sv $R/mdu/mul/*.sv)
      $R/fp_decode.sv $R/pipe_fp_DE.sv $R/pipe_fp_bit.sv $R/fp_hazard.sv $R/fp_regfile.sv
      $R/fpu_execute.sv $R/fpu/fpu_top.sv
      $(ls $R/fpu/common/*.sv | grep -v fpu_pkg) $(ls $R/fpu/fma/*.sv $R/fpu/divsqrt/*.sv $R/fpu/noncomp/*.sv $R/fpu/conv/*.sv)"

if [[ $# -eq 0 ]]; then VERSIONS=(0 1); else VERSIONS=("$@"); fi
fails=0
for dc in "${VERSIONS[@]}"; do
    obj=obj_dir/boot_cache$dc
    rm -rf $obj && mkdir -p $obj
    verilator +define+FLASH_PRELOAD -Wall -Wno-fatal --trace --cc $SRCS --top-module top -GDATA_CACHE=$dc \
        --exe "$PWD/tests/tb/top_tb.cpp" --Mdir $obj \
        -CFLAGS "-std=c++17" -LDFLAGS "-lgtest -lpthread" \
        --build -j 4 > $B/verilator_cache$dc.log 2>&1 || { echo "build failed, see $B/verilator_cache$dc.log"; exit 1; }
    if ./$obj/Vtop B007 200000 100 +flash=$B/flash.mem > $B/boot_cache$dc.log 2>&1; then
        echo "DATA_CACHE=$dc: PASS ($(grep -o 'after [0-9]* cycles' $B/boot_cache$dc.log | head -1))"
    else
        echo "DATA_CACHE=$dc: FAIL ($(grep -o 'a0 = 0x[0-9A-F]*' $B/boot_cache$dc.log | head -1)), see $B/boot_cache$dc.log"
        ((fails++))
    fi
    for v in top_*.vcd; do [[ -f $v ]] && mv "$v" "$B/cache${dc}_${v#top_}"; done
done
exit $fails
