# DE10-Lite FPGA build

Builds the CPU (this branch's rtl/) for the Terasic DE10-Lite (MAX 10 10M50DAF484C7G).
The CPU runs at 12.5 MHz from a PLL (Fmax is about 15 MHz), UART on Arduino header
D0 (RX, PIN_AB5) / D1 (TX, PIN_AB6), 115200 8N1 through a 3.3 V USB-TTL adapter.

    ./build.sh                     # f1_board.s: F1 lights on LEDR / HEX
    ./build.sh monitor.s --program # UART command monitor, talk to it from PuTTY

build.sh assembles the program at 0xBFC00000, generates the boot rom (instr_mem_fpga.sv,
because Quartus ignores $readmemh on rtl/instr_mem.sv), regenerates the Quartus file list
from tests/run_top_tb.sh (make_qsf.sh), compiles, and with --program loads the board.

Needs riscv64-unknown-elf binutils and python3 in WSL, and Quartus Prime Lite on Windows
(set QUARTUS_BIN if quartus_sh.exe isn't found).

Known issue: the external SDRAM reads and writes are shifted by one cycle on the board
(it passes in simulation), so programs run from the boot rom and on-chip memory only.

## UART boot loader

    ./build.sh uart_loader.s --program
    python uart_load.py COM5 --sbi fw_jump.bin --kernel Image --dtb ../tests/boot/board.dtb --console

uart_loader.s (boot rom) takes CRC-checked records over the UART and writes them to SDRAM,
answering K / N for each, then jumps to 0x80000000 with a0 = hartid, a1 = 0x83F00000 (the DTB).
uart_load.py (pyserial, Windows Python with a COM port) sends OpenSBI to 0x80000000, the kernel
to 0x80400000 and the DTB to 0x83F00000, resends bad records and shows progress. It switches the
link to 390625 baud for the transfer (--divisor 7 stays at 115200, --divisor 1 = 781250).
Simulation: tests/boot/run_uart_loader_tb.sh. Memory map: tests/boot/memmap.inc (the SDRAM only
decodes address bits 25:0, so 0x80000000 - 0x83FFFFFF is all 64 MB, without the CLINT in it).
