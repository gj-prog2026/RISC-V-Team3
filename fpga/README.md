# DE10-Lite FPGA build

Builds the CPU (this branch's rtl/) for the Terasic DE10-Lite (MAX 10 10M50DAF484C7G).
The CPU runs at 12.5 MHz from a PLL (Fmax is about 15 MHz), UART on Arduino header
D0 (RX, PIN_AB5) / D1 (TX, PIN_AB6), 115200 8N1 through a 3.3 V USB-TTL adapter.

    ./build.sh                     # f1_board.s: F1 lights on LEDR / HEX
    ./build.sh programs/debug/monitor.s --program # UART command monitor, talk to it from PuTTY

build.sh assembles the program at 0xBFC00000, generates the boot rom (instr_mem_fpga.sv,
because Quartus ignores $readmemh on rtl/instr_mem.sv), regenerates the Quartus file list
from tests/run_top_tb.sh (make_qsf.sh), compiles, and with --program loads the board.

Needs riscv64-unknown-elf binutils and python3 in WSL, and Quartus Prime Lite on Windows
(set QUARTUS_BIN if quartus_sh.exe isn't found).

Known issue: the external SDRAM reads and writes are shifted by one cycle on the board
(it passes in simulation), so programs run from the boot rom and on-chip memory only.
