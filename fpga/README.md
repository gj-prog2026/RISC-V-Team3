# DE10-Lite FPGA build

Builds the CPU (this branch's rtl/) for the Terasic DE10-Lite (MAX 10 10M50DAF484C7G).
The CPU runs at 12.5 MHz from a PLL (Fmax is about 15 MHz), UART on Arduino header
D0 (RX, PIN_AB5) / D1 (TX, PIN_AB6), 115200 8N1 through a 3.3 V USB-TTL adapter
(the board actually runs 111600 baud, see below; 3% off is within UART tolerance).

    ./build.sh                     # f1_board.s: F1 lights on LEDR / HEX
    ./build.sh monitor.s --program # UART command monitor, talk to it from PuTTY

build.sh assembles the program at 0xBFC00000, generates the boot rom (instr_mem_fpga.sv,
because Quartus ignores $readmemh on rtl/instr_mem.sv), regenerates the Quartus file list
from tests/run_top_tb.sh (make_qsf.sh), compiles, and with --program loads the board.

Needs riscv64-unknown-elf binutils and python3 in WSL, and Quartus Prime Lite on Windows
(set QUARTUS_BIN if quartus_sh.exe isn't found).

SDRAM: the one-cycle shift between simulation and the board is fixed (`dq_in_q` capture
register in rtl/Memory/sdram_ctrl.sv). sdram_test.s passes over all 64 MB on the board. It only
writes everything and then reads it back, so it does not test mixed reads and writes, or
instruction fetch and data competing in mem_arbiter.

UART baud: the divisor is set by software. The RTL reset value (DLL = 27 in rtl/uart/uart_reg.sv)
only gives 115200 at 50 MHz; at 12.5 MHz it is about 29 kbaud. uart_loader.s, OpenSBI and Linux
all use divisor 7 = 12.5 MHz / (16 x 7) = 111600 baud (Linux and OpenSBI work it out from the
UART clock-frequency in the device tree).

## UART boot loader

    ./build.sh uart_loader.s --program
    python fpga/tools/uart_load.py COM5 --sbi linux/images/fw_jump.bin --kernel linux/images/Image --dtb linux/images/board.dtb --console

uart_loader.s (boot rom) takes CRC-checked records over the UART and writes them to SDRAM,
answering K / N for each, then jumps to 0x80000000 with a0 = hartid, a1 = 0x83F00000 (the DTB).
uart_load.py (pyserial, Windows Python with a COM port) sends OpenSBI to 0x80000000, the kernel
to 0x80400000 and the DTB to 0x83F00000, resends bad records and shows progress. --dtb takes a
.dtb, or a .dts and runs dtc on it (board.dtb is not in git).

Speed: the loader starts at 111600 baud (divisor 7). By default uart_load.py switches both ends
to divisor 2 = 390625 baud, about 15 minutes for the 25.9 MB kernel. --divisor 1 = 781250 baud
if the adapter can do it. --divisor 7 stays at 111600 (PC side 115200), about 45 minutes; use it
if the adapter can't do 390625 (an FTDI can, a CP2102 may not).

After the jump OpenSBI moves the DTB to 0x82200000. Memory map: tests/boot/memmap.inc (the SDRAM
only decodes address bits 25:0, so 0x80000000 - 0x83FFFFFF is all 64 MB, without the CLINT in it).

| Address | What |
| --- | --- |
| 0x80000000 | OpenSBI fw_jump.bin (263 KB) |
| 0x80400000 - 0x81CFC8A0 | kernel Image (25.9 MB file, 26.2 MB in memory) |
| 0x82200000 | DTB after OpenSBI moves it |
| 0x83F00000 | DTB as loaded |
| 0x83FF0000 | loader record buffer (top 64 KB) |

Simulation: tests/boot/run_uart_loader_tb.sh.

## Linux boot status (7 Dec 2026)

The transfer works (every record is CRC-checked), OpenSBI boots and Linux starts, then stops after
`riscv: providing IPIs using SBI IPI extension`, about 100 lines into the kernel log.

The same OpenSBI and kernel reach `buildroot login:` in QEMU and in the Verilator sim (linux/sim),
but neither uses the board device tree: the sim uses linux/sim/board_sim.dts (no PLIC, no UART
interrupt) and QEMU uses its own. linux/dts/board.dts (PLIC at 0x0C000000, UART on PLIC irq 1)
has only ever run on the board.

Next test: same bitstream and images, only the device tree swapped for the old one without the PLIC:

    (board_noplic.dts is committed in linux/dts/)
    python uart_load.py COM5 --sbi fw_jump.bin --kernel Image --dtb linux/dts/board_noplic.dts --console

- Gets past the IPI line: look at the PLIC / UART interrupt path (S-mode access through the MMU).
- Same hang: look at the CPU/cache-to-SDRAM path.
- Also boot twice and check whether it always stops at the same line.

Not on this branch yet (bring in after Linux boots): PMP checks enabled (feature/pmp-enable) and
the UART1 / board_B wrapper (feature/board-b-uart1).
