# DE10-Lite FPGA build

Builds this branch's CPU (`rtl/`) for the Terasic DE10-Lite (MAX 10 `10M50DAF484C7G`) and
programs the board. To boot Linux, follow [`linux/README.md`](../linux/README.md); this page
explains the build itself.

The CPU runs at 12.5 MHz from a PLL (Fmax is about 15 MHz). UART0 (console) is on the Arduino
header D0 (RX, `PIN_AB5`) / D1 (TX, `PIN_AB6`), through a 3.3 V USB-to-serial adapter.
UART1 (link to Board C, `0x10001000`) is on D2 (RX, `PIN_AB7`) / D3 (TX, `PIN_AB8`).

## Build

```bash
./build.sh                                  # programs/uart_loader.s (the Linux boot loader)
./build.sh programs/f1_board.s --program    # any program: build, then program over USB-Blaster
./build.sh programs/uart_loader.s --no-compile   # only regenerate the ROM and the file list
```

`build.sh` assembles the program at the reset address `0xBFC00000` (4 KB boot ROM), turns it into
`instr_mem_fpga.sv` (`make_rom.py`; Quartus ignores `$readmemh` on `rtl/instr_mem.sv`), rebuilds
`de10_lite_sdram.qsf` from the RTL file list in `tests/run_top_tb.sh` (`make_qsf.sh`), compiles
with Quartus and, with `--program`, loads the `.sof` over JTAG.

Needs `riscv64-unknown-elf` binutils and python3 in WSL, and Quartus Prime Lite on Windows (set
`QUARTUS_BIN` to Quartus's `bin64` folder if `quartus_sh.exe` is not found).

## Boot Linux in two commands

Full instructions, wiring and expected output are in [`linux/README.md`](../linux/README.md#2-de10-lite-board).
With the USB-to-serial adapter on D0/D1 and only this board's USB-Blaster plugged in, from WSL in the
repo root (change `COM6` to the adapter's port, and close PuTTY first):

```bash
# 1. build the CPU with the UART boot loader in its boot ROM and program the board (about 15 min)
cd fpga && ./build.sh programs/uart_loader.s --program && cd ..

# 2. send OpenSBI, the kernel and the device tree, then show the console (about 27 min to the login prompt)
python.exe -u fpga/tools/uart_load.py COM6 --sbi linux/images/fw_jump.bin --kernel linux/images/Image --dtb linux/images/board.dtb --console
```

Log in as `root` (no password). Step 1 only programs the FPGA; step 2 is what loads and boots Linux.

## Files

| File | What it is |
|---|---|
| `build.sh` | One-command build (above) |
| `make_rom.py`, `make_qsf.sh` | Generate `instr_mem_fpga.sv` and `de10_lite_sdram.qsf` (both committed, so the project also opens directly in Quartus; see *Which .qsf to edit* below) |
| `de10_top.sv` | Board top level: PLL, pins, CPU, SDRAM, UARTs |
| `de10_lite_sdram.qpf` / `.sdc` | Quartus project and timing constraints |
| `pins_board.qsf` | **Written by hand.** Pin assignments for the board I/O: clock, keys, switches, LEDs, HEX displays, UART0 (D0/D1) and UART1 (D2/D3). Edit this file to change a pin |
| `pins_sdram.qsf` | **Written by hand** (from the DE10-Lite manual). Pin assignments for the 64 MB SDRAM chip |
| `programs/uart_loader.s` | Boot ROM program that receives OpenSBI, the kernel and the DTB over the UART |
| `programs/f1_board.s` | F1 lights on LEDR / HEX, a quick "does the board work" test |
| `programs/sdram_test.s` | Writes and reads back all 64 MB of SDRAM, prints the result over the UART |
| `programs/debug/` | Bring-up tools: UART memory monitor, SDRAM timing diagnostics |
| `tools/uart_load.py` | PC side of the loader (Windows Python + pyserial) |

## Which .qsf to edit

There are three `.qsf` (Quartus settings) files. Only the two pin files are written by hand:

| File | Written by | Contents | Edit it? |
|---|---|---|---|
| `pins_board.qsf` | hand | board pin assignments (`set_location_assignment PIN_… -to …`, I/O standard, pull-ups) | **yes**, to change or add a pin |
| `pins_sdram.qsf` | hand | SDRAM pin assignments | **yes**, but only if the SDRAM wiring changes |
| `de10_lite_sdram.qsf` | `make_qsf.sh`, on every `./build.sh` | device, top-level module, timing file, the RTL file list from `tests/run_top_tb.sh`, then a copy of the two pin files appended at the end | **no**: it is rewritten on the next build, so edits here are lost |

Quartus only reads `de10_lite_sdram.qsf`. To change a project setting (for example the device or the
flash configuration mode), edit the `echo` lines in `make_qsf.sh`; to change a pin, edit `pins_board.qsf`.

## UART boot loader

`uart_loader.s` takes CRC-checked records over the UART, writes them to SDRAM and answers `K`/`N`
for each, then jumps to `0x80000000` with `a0` = hart ID and `a1` = `0x83F00000` (the DTB).
`uart_load.py` sends OpenSBI, the kernel and the DTB, resends bad records and shows progress.

UART speed: the divisor is set by software. The loader starts at divisor 7 (12.5 MHz / (16 × 7) =
111600 baud; the PC side uses 115200, 3% off is within UART tolerance). By default `uart_load.py`
switches both ends to divisor 2 = 390625 baud (about 15 minutes for the 25.9 MB kernel);
`--divisor 7` stays at 111600 baud (about 45 minutes) if the adapter can't do 390625.
OpenSBI and Linux work out the divisor from `clock-frequency` (12500000) in the device tree.

| Address | What |
|---|---|
| `0x80000000` | OpenSBI `fw_jump.bin` |
| `0x80400000` | kernel `Image` |
| `0x82200000` | DTB after OpenSBI moves it |
| `0x83F00000` | DTB as loaded |
| `0x83FF0000` | loader record buffer (top 64 KB) |

The SDRAM decodes address bits 25:0, so `0x80000000`–`0x83FFFFFF` is all 64 MB. Full memory map:
`tests/boot/memmap.inc`. Loader simulation: `tests/boot/run_uart_loader_tb.sh`.

The history of getting Linux to boot on the board (SDRAM read timing, the fence.i and page-table
walker deadlocks, kernel configuration) is in [`dev_log/Boot_Linux/`](../dev_log/Boot_Linux/).